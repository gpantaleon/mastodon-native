"""
Puente entre Python y QML vía PyOtherSide.

QML importa este módulo con:
    import io.thp.pyotherside 1.5
    Python { ... importModule('main') ... }

y llama a las funciones expuestas aquí. Las llamadas de red se ejecutan en
hilos para no bloquear la interfaz; los resultados se devuelven a QML mediante
señales (pyotherside.send) que QML escucha en setHandler().

Persistencia: el access_token y la instancia se guardan en el directorio de
configuración de la app (XDG_DATA_HOME o ~/.local/share/<appname>) para que la
sesión sobreviva al cierre de la app (resuelve de paso el viejo bug de "no se
mantiene la sesión").
"""

import json
import os
import shutil
import traceback
import urllib.parse
import uuid

import pyotherside

import mastodon_api as api
import offline_store as store


# --- Ubicación del archivo de sesión -----------------------------------------

def _config_dir():
    """
    Directorio de datos de la app en Ubuntu Touch.
    Bajo confinamiento, XDG_DATA_HOME apunta a
    ~/.local/share/<appname>/ automáticamente.
    """
    base = os.environ.get(
        "XDG_DATA_HOME",
        os.path.join(os.path.expanduser("~"), ".local", "share"),
    )
    # APP_ID lo expone Ubuntu Touch; si no está, caemos al nombre del paquete.
    app_pkg = os.environ.get("APP_ID", "io.github.gpantaleon.mastodon").split("_")[0]
    path = os.path.join(base, app_pkg)
    try:
        os.makedirs(path, exist_ok=True)
    except OSError:
        pass
    return path


_SESSION_FILE = os.path.join(_config_dir(), "session.json")


# --- Estado en memoria -------------------------------------------------------

_state = {
    "instance": None,
    "client_id": None,
    "client_secret": None,
    "access_token": None,
    "account_id": None,
    # Datos de la cuenta (para mostrar el perfil sin conexión)
    "account_data": None,
}


def _save_session():
    try:
        with open(_SESSION_FILE, "w") as f:
            json.dump(_state, f)
    except OSError as e:
        pyotherside.send("log", "No se pudo guardar la sesión: %s" % e)


def _load_session():
    """
    Carga la sesión guardada. Si el archivo está corrupto o tiene un formato
    inesperado, lo ignoramos (mejor pedir login que no arrancar).
    """
    try:
        with open(_SESSION_FILE, "r") as f:
            data = json.load(f)
            if not isinstance(data, dict):
                return False
            _state.update(data)
            return True
    except (OSError, json.JSONDecodeError, ValueError, TypeError):
        return False


# --- Helper para correr en hilo y reportar excepciones -----------------------

# Toots por página. 40 es el máximo que acepta la API de Mastodon para los
# timelines; con menos, el scroll pide páginas nuevas el doble de seguido.
PAGE_SIZE = 40


def _run_async(fn):
    """
    Ejecuta fn() capturando cualquier excepción.

    IMPORTANTE: NO creamos hilos aquí. PyOtherSide ya ejecuta las llamadas
    desde QML en su propio hilo de Python, separado del hilo gráfico, así que
    las peticiones de red no bloquean la interfaz.

    Crear hilos adicionales provocaba que 'pyotherside.send' se emitiera desde
    hilos que PyOtherSide no gestiona; al reaccionar QML tocando un Timer, Qt
    intentaba arrancarlo desde el hilo equivocado y la app moría con SEGV
    ("Timers cannot be started from another thread").
    """
    try:
        fn()
    except Exception:  # noqa: BLE001
        # La traza completa va al log (clickable logs); al usuario solo le
        # mostramos un mensaje entendible.
        traceback.print_exc()
        pyotherside.send("log", "Error interno:\n%s" % traceback.format_exc())
        pyotherside.send("error", "Ocurrió un error inesperado. Inténtalo de nuevo.")


# --- Funciones expuestas a QML -----------------------------------------------

def check_saved_session():
    """
    Al arrancar la app, QML llama esto.

    NO hacemos ninguna petición de red aquí. Si hay una sesión guardada, la
    restauramos al instante desde disco. Esto evita que el arranque se quede
    bloqueado esperando a la red (sin conexión, esa llamada podía dejar el
    proceso colgado e impedir que la app volviera a abrirse).

    La validez del token se comprueba sola al cargar el timeline: si el
    servidor responde 401, ahí cerramos la sesión y pedimos login.
    """
    def task():
        pyotherside.send("log", "check_saved_session: inicio")
        if not _load_session() or not _state.get("access_token"):
            pyotherside.send("log", "check_saved_session: sin sesión -> login")
            pyotherside.send("need_login")
            return

        saved = _state.get("account_data")
        if not isinstance(saved, dict) or not saved:
            # Sesión de una versión anterior que no guardaba estos datos.
            saved = {"id": _state.get("account_id") or "",
                     "username": "", "acct": "", "display_name": "",
                     "note": "", "avatar": "", "avatar_static": "",
                     "statuses_count": 0, "following_count": 0,
                     "followers_count": 0}
        pyotherside.send("log", "check_saved_session: sesión restaurada (sin red)")
        pyotherside.send("session_restored", saved)
        if _state.get("translation_enabled") is not None:
            pyotherside.send("translation_support", _state["translation_enabled"])
    _run_async(task)


def refresh_account():
    """
    Actualiza los datos de la cuenta desde el servidor. Se llama cuando ya
    sabemos que hay conexión (tras cargar el timeline con éxito), nunca en el
    arranque. Emite 'account_refreshed' o, si el token ya no vale, 'need_login'.
    """
    def task():
        account = api.verify_credentials(_state["instance"], _state["access_token"])
        if "error" in account:
            if _is_token_error(account["error"]):
                _state["access_token"] = None
                _save_session()
                pyotherside.send("need_login")
            return
        _state["account_id"] = account.get("id")
        _state["account_data"] = account
        _save_session()
        pyotherside.send("account_refreshed", account)
    _run_async(task)


def _is_token_error(message):
    """True si el error indica que el token ya no es válido."""
    msg = str(message).lower()
    return ("401" in msg
            or "token" in msg
            or "unauthorized" in msg
            or "invalid" in msg)


def start_login(instance):
    """
    Paso 1 del login: registra la app en la instancia y devuelve la URL de
    autorización para abrir en el WebView. Emite 'authorize_url' o 'error'.
    """
    def task():
        creds = api.register_app(instance)
        if "error" in creds:
            if _is_network_error(creds["error"]):
                pyotherside.send(
                    "error",
                    "Necesitas conexión a internet para iniciar sesión.")
                return
            pyotherside.send("error", creds["error"])
            return
        _state["instance"] = api._normalize_instance(instance)
        _state["client_id"] = creds["client_id"]
        _state["client_secret"] = creds["client_secret"]
        url = api.build_authorize_url(_state["instance"], _state["client_id"])
        pyotherside.send("authorize_url", url)
    _run_async(task)


def finish_login(code):
    """
    Paso 2 del login: recibe el código de autorización (interceptado del
    WebView) y lo intercambia por un access_token. Emite 'login_success'
    con la cuenta, o 'error'.
    """
    def task():
        token_resp = api.exchange_code_for_token(
            _state["instance"],
            _state["client_id"],
            _state["client_secret"],
            code,
        )
        if "error" in token_resp:
            pyotherside.send("error", token_resp["error"])
            return
        _state["access_token"] = token_resp["access_token"]
        _save_session()
        account = api.verify_credentials(_state["instance"], _state["access_token"])
        if "error" in account:
            pyotherside.send("error", account["error"])
            return
        _state["account_id"] = account.get("id")
        _state["account_data"] = account
        _save_session()
        pyotherside.send("login_success", account)
    _run_async(task)


def load_timeline(max_id=None):
    """
    Carga el timeline de inicio. Emite 'timeline_loaded' con la lista de toots,
    o 'error'. Si max_id se pasa, carga toots más antiguos (paginación).

    Modo offline: si la petición falla por red y NO es paginación, se usa el
    caché guardado y se avisa a la interfaz con 'offline_mode'.
    """
    def task():
        result = api.get_home_timeline(
            _state["instance"],
            _state["access_token"],
            limit=PAGE_SIZE,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            # ¿Es un fallo de red? Entonces intentamos el caché.
            if not max_id and _is_network_error(result["error"]):
                cached = store.load_timeline()
                pyotherside.send("log",
                                 "load_timeline: sin red, caché con %d toots"
                                 % len(cached))
                if cached:
                    # Sustituimos las URLs por las locales ya descargadas
                    cached = _localize_media(cached)
                    pyotherside.send("offline_mode", True)
                    pyotherside.send("timeline_loaded", cached, False)
                    return
            # ¿El token dejó de valer? Entonces toca volver a iniciar sesión.
            if _is_token_error(result["error"]):
                _state["access_token"] = None
                _save_session()
                pyotherside.send("need_login")
                return
            pyotherside.send("error", result["error"])
            return
        # Carga con éxito: estamos en línea
        pyotherside.send("offline_mode", False)
        # Guardamos solo la primera página (el timeline más reciente)
        if not max_id:
            store.save_timeline(result)
            # Encolamos las imágenes y videos para descargarlos en segundo
            # plano, así estarán disponibles la próxima vez que no haya red.
            del _media_queue[:]
            _media_queue.extend(_collect_media_urls(result))
            pyotherside.send("media_cache_progress", len(_media_queue))
            # Ya sabemos que hay red: aprovechamos para refrescar la cuenta
            if not _state.get("account_data"):
                refresh_account()
            if _state.get("translation_enabled") is None:
                check_translation_support()
        # Lo que ya está en el caché se muestra desde el disco: carga al
        # instante y no gasta datos volviendo a bajar lo mismo.
        result = _localize_media(result)
        pyotherside.send("timeline_loaded", result, bool(max_id))
    _run_async(task)


def _is_network_error(message):
    """Heurística para distinguir un fallo de red de un error de la API."""
    msg = str(message).lower()
    return ("error de red" in msg
            or "network" in msg
            or "urlopen" in msg
            or "temporary failure" in msg
            or "name or service not known" in msg
            or "timed out" in msg
            or "unreachable" in msg)


# --- Imágenes adjuntas al publicar --------------------------------------

_IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".gif", ".webp")


def _compose_dir():
    """
    Carpeta donde copiamos las imágenes elegidas para un toot.
    Content Hub las deja en una carpeta temporal (HubIncoming) que el sistema
    puede limpiar; las copiamos a nuestra caché para que sigan ahí al subir.
    """
    base = os.environ.get(
        "XDG_CACHE_HOME",
        os.path.join(os.path.expanduser("~"), ".cache"),
    )
    app_pkg = os.environ.get("APP_ID", "io.github.gpantaleon.mastodon").split("_")[0]
    path = os.path.join(base, app_pkg, "compose")
    try:
        os.makedirs(path, exist_ok=True)
    except OSError:
        pass
    return path


def _url_to_path(url):
    """Convierte 'file:///ruta/con%20espacios.jpg' en una ruta del sistema."""
    url = str(url)
    if url.startswith("file://"):
        url = url[len("file://"):]
    return urllib.parse.unquote(url)


def stage_images(urls):
    """
    Copia las imágenes elegidas en el selector a la caché de la app.
    Emite 'images_staged' con la lista de rutas listas para subir.
    """
    staged = []
    rechazadas = 0
    for u in urls or []:
        src = _url_to_path(u)
        ext = os.path.splitext(src)[1].lower()
        if ext not in _IMAGE_EXTS or not os.path.isfile(src):
            rechazadas += 1
            continue
        dst = os.path.join(_compose_dir(), uuid.uuid4().hex + ext)
        try:
            shutil.copyfile(src, dst)
            staged.append(dst)
        except OSError:
            rechazadas += 1
    if rechazadas:
        pyotherside.send("error",
                         "Algunos archivos no son imágenes compatibles "
                         "(JPG, PNG, GIF o WebP) y se omitieron.")
    pyotherside.send("images_staged", staged)


def discard_images(paths):
    """Borra de la caché imágenes que el usuario quitó o ya se publicaron."""
    for p in paths or []:
        if str(p).startswith(_compose_dir()):
            try:
                os.remove(p)
            except OSError:
                pass


def post_toot(text, visibility="public", in_reply_to_id=None, image_paths=None,
              options=None):
    """
    Publica un toot, opcionalmente con hasta 4 imágenes.

    options (diccionario, todo opcional):
      spoiler_text  advertencia de contenido (CW)
      quote_policy  public | followers | nobody — quién puede citarlo
      descriptions  lista de textos alternativos, uno por imagen
    Emite 'toot_posted' con el estado creado, o 'error'.

    Primero sube las imágenes (emitiendo 'upload_progress'); si no hay red
    para subirlas, avisa con un error: las imágenes no se guardan en la cola
    offline. Si las imágenes suben bien pero el toot falla por red, el toot se
    encola con los ids de las imágenes ya subidas.
    """
    def task():
        opts = options if isinstance(options, dict) else {}
        spoiler = (opts.get("spoiler_text") or "").strip()
        quote_policy = opts.get("quote_policy") or ""
        descriptions = list(opts.get("descriptions") or [])
        image_paths_ok = [p for p in (image_paths or []) if p][:4]
        if (not text or not text.strip()) and not image_paths_ok:
            pyotherside.send("error", "El toot no puede estar vacío.")
            return

        media_ids = []
        total = len(image_paths_ok)
        for i, path in enumerate(image_paths_ok):
            pyotherside.send("upload_progress", i + 1, total)
            desc = descriptions[i] if i < len(descriptions) else ""
            up = api.upload_media(_state["instance"], _state["access_token"],
                                  path, description=(desc or "").strip())
            if "error" in up:
                if _is_network_error(up["error"]):
                    pyotherside.send(
                        "error",
                        "Necesitas conexión a internet para subir imágenes.")
                else:
                    pyotherside.send("error", up["error"])
                return
            media_ids.append(up["id"])

        result = api.post_status(
            _state["instance"],
            _state["access_token"],
            text,
            visibility=visibility,
            in_reply_to_id=in_reply_to_id,
            media_ids=media_ids,
            spoiler_text=spoiler,
            quote_policy=quote_policy,
        )
        if "error" in result:
            if _is_network_error(result["error"]):
                store.enqueue("post", {
                    "text": text,
                    "visibility": visibility,
                    "in_reply_to_id": in_reply_to_id,
                    "media_ids": media_ids,
                    "spoiler_text": spoiler,
                    "quote_policy": quote_policy,
                })
                discard_images(image_paths_ok)
                pyotherside.send("queued", "post", store.queue_size())
                return
            pyotherside.send("error", result["error"])
            return
        discard_images(image_paths_ok)
        pyotherside.send("toot_posted", result)
    _run_async(task)


def toggle_favourite(status_id, currently_favourited):
    """
    Alterna el favorito de un toot. Emite 'status_updated' con el estado nuevo,
    o 'error'. currently_favourited indica el estado ACTUAL (para saber si
    favoritar o quitar).
    """
    def task():
        if currently_favourited:
            result = api.unfavourite_status(
                _state["instance"], _state["access_token"], status_id)
        else:
            result = api.favourite_status(
                _state["instance"], _state["access_token"], status_id)
        if "error" in result:
            if _is_network_error(result["error"]):
                store.enqueue(
                    "unfavourite" if currently_favourited else "favourite",
                    {"status_id": status_id})
                pyotherside.send("queued", "favourite", store.queue_size())
                return
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("status_updated", result)
    _run_async(task)


def toggle_reblog(status_id, currently_reblogged):
    """
    Alterna el boost de un toot. Emite 'status_updated' con el estado nuevo,
    o 'error'. Nota: al deshacer un reblog, la API devuelve el estado original
    envuelto; lo normalizamos en QML.
    """
    def task():
        if currently_reblogged:
            result = api.unreblog_status(
                _state["instance"], _state["access_token"], status_id)
        else:
            result = api.reblog_status(
                _state["instance"], _state["access_token"], status_id)
        if "error" in result:
            if _is_network_error(result["error"]):
                store.enqueue(
                    "unreblog" if currently_reblogged else "reblog",
                    {"status_id": status_id})
                pyotherside.send("queued", "reblog", store.queue_size())
                return
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("status_updated", result)
    _run_async(task)


# --- Menú de opciones de un toot ------------------------------------------
# Estas acciones no se guardan en la cola sin conexión: borrar o editar un
# toot horas después, al volver la red, sorprendería más que ayudaría.

_SIN_RED_MENU = "Necesitas conexión a internet para hacer esto."


def _menu_error(result):
    msg = result["error"]
    pyotherside.send("error", _SIN_RED_MENU if _is_network_error(msg) else msg)


def status_menu_action(status_id, action):
    """
    bookmark/unbookmark, pin/unpin, mute/unmute.
    Emite 'status_updated' con el toot actualizado, o 'error'.
    """
    def task():
        result = api.status_menu_action(
            _state["instance"], _state["access_token"], status_id, action)
        if "error" in result:
            _menu_error(result)
            return
        pyotherside.send("status_updated", result)
    _run_async(task)


def delete_toot(status_id):
    """Elimina un toot propio. Emite 'toot_deleted' con su id, o 'error'."""
    def task():
        result = api.delete_status(
            _state["instance"], _state["access_token"], status_id)
        if "error" in result:
            _menu_error(result)
            return
        pyotherside.send("toot_deleted", str(status_id))
    _run_async(task)


def load_toot_source(status_id):
    """Pide el texto original para editar. Emite 'toot_source' (id, texto)."""
    def task():
        result = api.get_status_source(
            _state["instance"], _state["access_token"], status_id)
        if "error" in result:
            _menu_error(result)
            return
        pyotherside.send("toot_source", str(status_id), result.get("text") or "",
                         result.get("spoiler_text") or "")
    _run_async(task)


def edit_toot(status_id, text, media_ids=None, spoiler_text=""):
    """Guarda la edición de un toot. Emite 'toot_edited' con el toot nuevo."""
    def task():
        if not (text or "").strip() and not media_ids:
            pyotherside.send("error", "El toot no puede estar vacío.")
            return
        result = api.edit_status(
            _state["instance"], _state["access_token"], status_id, text,
            media_ids=list(media_ids or []), spoiler_text=spoiler_text or "")
        if "error" in result:
            _menu_error(result)
            return
        pyotherside.send("toot_edited", result)
    _run_async(task)


def set_quote_policy(status_id, policy):
    """Cambia quién puede citar el toot. Emite 'status_updated'."""
    def task():
        result = api.set_quote_policy(
            _state["instance"], _state["access_token"], status_id, policy)
        if "error" in result:
            _menu_error(result)
            return
        pyotherside.send("status_updated", result)
    _run_async(task)


def load_notifications(max_id=None):
    """
    Carga las notificaciones. Emite 'notifications_loaded' con la lista,
    o 'error'.
    """
    def task():
        result = api.get_notifications(
            _state["instance"],
            _state["access_token"],
            limit=PAGE_SIZE,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("notifications_loaded", result, bool(max_id))
    _run_async(task)


def load_profile_statuses(max_id=None):
    """
    Carga los toots del usuario actual (para la pestaña Perfil). Emite
    'profile_statuses_loaded' con la lista, o 'error'.
    """
    def task():
        if not _state.get("account_id"):
            pyotherside.send("error", "No se conoce la cuenta del usuario.")
            return
        result = api.get_account_statuses(
            _state["instance"],
            _state["access_token"],
            _state["account_id"],
            limit=PAGE_SIZE,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("profile_statuses_loaded", result, bool(max_id))
    _run_async(task)


def autocomplete(query, kind):
    """
    Sugerencias mientras se escribe una mención (@) o un hashtag (#).
    kind: "accounts" | "hashtags". Emite 'autocomplete_results' con
    (consulta, tipo, lista). Si falla, devuelve una lista vacía en silencio:
    una sugerencia que no llega no merece un aviso de error.
    """
    def task():
        q = (query or "").lstrip("@#")
        if len(q) < 1 or kind not in ("accounts", "hashtags"):
            pyotherside.send("autocomplete_results", query, kind, [])
            return
        result = api.search(_state["instance"], _state["access_token"], q,
                            search_type=kind, limit=5, resolve=False)
        items = []
        if "error" not in result:
            if kind == "accounts":
                for a in result.get("accounts") or []:
                    items.append({
                        "value": "@" + (a.get("acct") or ""),
                        "title": a.get("display_name") or a.get("username") or "",
                        "subtitle": "@" + (a.get("acct") or ""),
                        "avatar": a.get("avatar_static") or a.get("avatar") or "",
                    })
            else:
                for h in result.get("hashtags") or []:
                    items.append({
                        "value": "#" + (h.get("name") or ""),
                        "title": "#" + (h.get("name") or ""),
                        "subtitle": "",
                        "avatar": "",
                    })
        pyotherside.send("autocomplete_results", query, kind, items)
    _run_async(task)


def do_search(query, search_type=""):
    """
    Ejecuta una búsqueda. Emite 'search_results' con accounts/hashtags/statuses,
    o 'error'.
    """
    def task():
        if not query or not query.strip():
            pyotherside.send("search_results", {"accounts": [], "hashtags": [], "statuses": []})
            return
        result = api.search(
            _state["instance"],
            _state["access_token"],
            query.strip(),
            search_type=(search_type or None),
        )
        if "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("search_results", result)
    _run_async(task)


def load_account_profile(account_id):
    """
    Carga los datos de una cuenta ajena (para ver su perfil). Emite
    'account_profile_loaded' con la cuenta, o 'error'.
    """
    def task():
        account = api.get_account(
            _state["instance"], _state["access_token"], account_id)
        if "error" in account:
            pyotherside.send("error", account["error"])
            return
        pyotherside.send("account_profile_loaded", account)
    _run_async(task)


def load_account_statuses(account_id, max_id=None):
    """
    Carga los toots de una cuenta ajena por su id. Emite
    'account_statuses_loaded' con la lista, o 'error'.
    """
    def task():
        result = api.get_account_statuses(
            _state["instance"],
            _state["access_token"],
            account_id,
            limit=PAGE_SIZE,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("account_statuses_loaded", result, bool(max_id))
    _run_async(task)


def load_hashtag(hashtag, max_id=None):
    """
    Carga los toots de un hashtag. Emite 'hashtag_loaded' con la lista,
    o 'error'.
    """
    def task():
        result = api.get_hashtag_timeline(
            _state["instance"],
            _state["access_token"],
            hashtag,
            limit=PAGE_SIZE,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("hashtag_loaded", result, bool(max_id))
    _run_async(task)


def load_relationship(account_id):
    """
    Consulta si sigues a una cuenta. Emite 'relationship_loaded' con la
    relación, o 'error'. Incluye is_self para saber si es tu propia cuenta.
    """
    def task():
        if str(account_id) == str(_state.get("account_id")):
            # Es tu propia cuenta: no hay que seguirte a ti mismo
            pyotherside.send("relationship_loaded",
                             {"id": account_id, "following": False,
                              "is_self": True})
            return
        rel = api.get_relationship(
            _state["instance"], _state["access_token"], account_id)
        if "error" in rel:
            pyotherside.send("error", rel["error"])
            return
        rel["is_self"] = False
        pyotherside.send("relationship_loaded", rel)
    _run_async(task)


def toggle_follow(account_id, currently_following):
    """
    Alterna seguir/dejar de seguir una cuenta. Emite 'relationship_loaded'
    con la relación actualizada, o 'error'.
    """
    def task():
        if currently_following:
            rel = api.unfollow_account(
                _state["instance"], _state["access_token"], account_id)
        else:
            rel = api.follow_account(
                _state["instance"], _state["access_token"], account_id)
        if "error" in rel:
            if _is_network_error(rel["error"]):
                store.enqueue(
                    "unfollow" if currently_following else "follow",
                    {"account_id": account_id})
                pyotherside.send("queued", "follow", store.queue_size())
                return
            pyotherside.send("error", rel["error"])
            return
        rel["is_self"] = False
        pyotherside.send("relationship_loaded", rel)
    _run_async(task)


def load_tag_info(hashtag):
    """
    Consulta si sigues un hashtag. Emite 'tag_info_loaded' con el tag,
    o 'error'.
    """
    def task():
        tag = api.get_tag(_state["instance"], _state["access_token"], hashtag)
        if "error" in tag:
            pyotherside.send("error", tag["error"])
            return
        pyotherside.send("tag_info_loaded", tag)
    _run_async(task)


def toggle_follow_tag(hashtag, currently_following):
    """
    Alterna seguir/dejar de seguir un hashtag. Emite 'tag_info_loaded' con el
    tag actualizado, o 'error'.
    """
    def task():
        if currently_following:
            tag = api.unfollow_tag(
                _state["instance"], _state["access_token"], hashtag)
        else:
            tag = api.follow_tag(
                _state["instance"], _state["access_token"], hashtag)
        if "error" in tag:
            pyotherside.send("error", tag["error"])
            return
        pyotherside.send("tag_info_loaded", tag)
    _run_async(task)


def get_pending_count():
    """
    Devuelve cuántas acciones hay pendientes de sincronizar.
    Emite 'pending_count' con el número.
    """
    pyotherside.send("pending_count", store.queue_size())


def sync_pending():
    """
    Intenta enviar todas las acciones pendientes de la cola.
    Las que se envían con éxito se eliminan; las que fallan por red se
    conservan para el siguiente intento. Emite 'sync_finished' con cuántas
    se enviaron y cuántas quedan.
    """
    # Guardia contra reentradas: sync_pending refresca el timeline al final,
    # lo que reemite 'offline_mode' y podría volver a disparar esta función.
    if _state.get("_syncing"):
        return

    def task():
        queue = store.get_queue()
        if not queue:
            pyotherside.send("sync_finished", 0, 0)
            return

        _state["_syncing"] = True
        try:
            remaining = []
            sent = 0
            for item in queue:
                action = item.get("action")
                p = item.get("params", {})
                result = _replay_action(action, p)

                if result is None:
                    # Acción desconocida: la descartamos para no bloquear la cola
                    continue
                if isinstance(result, dict) and "error" in result:
                    if _is_network_error(result["error"]):
                        # Sigue sin red: conservamos esta y el resto
                        remaining.append(item)
                        continue
                    # Error de la API (p.ej. toot ya borrado): descartamos
                    continue
                sent += 1

            store.replace_queue(remaining)
            pyotherside.send("sync_finished", sent, len(remaining))
        finally:
            _state["_syncing"] = False

        # Si se envió algo, refrescamos el timeline para reflejarlo
        if sent > 0:
            load_timeline()
    _run_async(task)


def _replay_action(action, p):
    """Reintenta una acción de la cola. Devuelve el resultado de la API."""
    inst = _state["instance"]
    tok = _state["access_token"]
    if action == "post":
        return api.post_status(inst, tok, p.get("text", ""),
                               media_ids=p.get("media_ids") or [],
                               visibility=p.get("visibility", "public"),
                               in_reply_to_id=p.get("in_reply_to_id"),
                               spoiler_text=p.get("spoiler_text", ""),
                               quote_policy=p.get("quote_policy", ""))
    if action == "favourite":
        return api.favourite_status(inst, tok, p.get("status_id"))
    if action == "unfavourite":
        return api.unfavourite_status(inst, tok, p.get("status_id"))
    if action == "reblog":
        return api.reblog_status(inst, tok, p.get("status_id"))
    if action == "unreblog":
        return api.unreblog_status(inst, tok, p.get("status_id"))
    if action == "follow":
        return api.follow_account(inst, tok, p.get("account_id"))
    if action == "unfollow":
        return api.unfollow_account(inst, tok, p.get("account_id"))
    return None


# Cola de URLs de medios pendientes de descargar al caché.
# Se llena cuando cargamos el timeline con conexión, y se vacía poco a poco
# en lotes pequeños para no bloquear el hilo de Python.
_media_queue = []


def _collect_media_urls(toots):
    """
    Extrae las URLs que conviene cachear de una lista de toots:
    avatares, imágenes y (si son pequeños) videos/GIFs.
    Devuelve lista de tuplas (url, es_video).
    """
    # Tres niveles de prioridad: avatares y miniaturas (pequeños, se ven
    # primero), luego imágenes completas, y al final los videos (grandes).
    small, large, videos = [], [], []
    seen = set()

    def add(u, is_video, tier=None):
        if u and u not in seen and not u.startswith("file://"):
            seen.add(u)
            (tier if tier is not None else small).append((u, is_video))

    for t in toots:
        status = t.get("reblog") or t
        account = status.get("account") or {}
        add(account.get("avatar_static") or account.get("avatar"), False)
        for m in status.get("media_attachments") or []:
            # En toots federados 'url' puede venir vacío (nuestra instancia aún
            # no copió el archivo); entonces vale la URL remota.
            add(m.get("preview_url") or m.get("preview_remote_url"), False)
            mtype = m.get("type")
            if mtype in ("video", "gifv"):
                add(m.get("url") or m.get("remote_url"), True, videos)
            elif mtype == "image":
                add(m.get("url") or m.get("remote_url"), False, large)
    return small + large + videos


def _localize_media(toots):
    """
    Sustituye las URLs remotas por las locales (file://) de los archivos que
    ya tenemos cacheados. Así el timeline offline muestra avatares, imágenes
    y videos guardados en vez de huecos.
    """
    for t in toots:
        status = t.get("reblog") or t
        account = status.get("account") or {}
        for key in ("avatar_static", "avatar"):
            local = store.media_local_url(account.get(key))
            if local:
                account[key] = local
        for m in status.get("media_attachments") or []:
            for key in ("preview_url", "url",
                        "preview_remote_url", "remote_url"):
                local = store.media_local_url(m.get(key))
                if local:
                    m[key] = local
    return toots


# Fallos seguidos de descarga (lista para poder modificarlo dentro de task)
_media_fails = [0]


def cache_next_media():
    """
    Descarga el siguiente lote de medios pendientes (pocos a la vez, para no
    bloquear la app). Emite 'media_cache_progress' con cuántos quedan.
    QML lo llama repetidamente mientras queden pendientes.

    Si detectamos que no hay red, vaciamos la cola y paramos: seguir
    intentando descargas sin conexión bloquea el hilo de Python durante
    segundos y puede impedir que la app se cierre (y por tanto que vuelva
    a abrirse).
    """
    def task():
        # Un solo archivo descargado por llamada: así una traducción, un
        # favorito o una publicación nunca esperan detrás de varias descargas.
        while _media_queue:
            url, es_video = _media_queue.pop(0)
            if store.has_media(url):
                continue
            limite = store.MAX_VIDEO_SIZE if es_video else (4 * 1024 * 1024)
            datos = api.download_media(url, limite)
            if datos:
                store.save_media(url, datos)
                _media_fails[0] = 0
            else:
                _media_fails[0] += 1
                # Dos fallos seguidos (aunque sea en llamadas distintas):
                # damos por hecho que no hay red y paramos.
                if _media_fails[0] >= 2:
                    del _media_queue[:]
                    _media_fails[0] = 0
                    pyotherside.send("log",
                                     "caché de medios: sin red, se detiene")
            break
        pyotherside.send("media_cache_progress", len(_media_queue))
    _run_async(task)


def clear_media_cache():
    """Borra el caché de imágenes y videos. Emite 'media_cache_cleared'."""
    store.clear_media()
    del _media_queue[:]
    pyotherside.send("media_cache_cleared", 0)


def get_media_cache_size():
    """Emite 'media_cache_size' con el tamaño del caché en MB."""
    mb = store.media_cache_size() / (1024.0 * 1024.0)
    pyotherside.send("media_cache_size", round(mb, 1))


# --- Traducción de toots -------------------------------------------------

def check_translation_support():
    """
    Consulta si el servidor traduce toots. Se llama cuando ya hay red (tras
    cargar el timeline), nunca en el arranque. Emite 'translation_support'.
    """
    def task():
        if _state.get("translation_enabled") is not None:
            pyotherside.send("translation_support", _state["translation_enabled"])
            return
        ok = api.get_translation_support(_state["instance"], _state["access_token"])
        if ok is None:
            return  # sin red: lo intentamos en la próxima carga
        _state["translation_enabled"] = ok
        pyotherside.send("translation_support", ok)
    _run_async(task)


def translate_toot(status_id, lang):
    """
    Traduce un toot al idioma del dispositivo. Emite 'toot_translated' con
    (status_id, contenido_html, idioma_origen, proveedor), o
    'translation_failed' con (status_id, mensaje).
    """
    def task():
        result = api.translate_status(
            _state["instance"], _state["access_token"], status_id, lang)
        if "error" in result:
            msg = result["error"]
            if _is_network_error(msg):
                msg = "Necesitas conexión a internet para traducir."
            pyotherside.send("translation_failed", str(status_id), msg)
            return
        pyotherside.send("toot_translated", str(status_id),
                         result.get("content") or "",
                         result.get("detected_source_language") or "",
                         result.get("provider") or "")
    _run_async(task)


def logout():
    """Borra la sesión guardada, el estado en memoria y el caché offline."""
    _state["access_token"] = None
    _state["client_id"] = None
    _state["client_secret"] = None
    _state["account_id"] = None
    _state["account_data"] = None
    _state["translation_enabled"] = None
    _save_session()
    # Al cerrar sesión no debe quedar contenido de la cuenta anterior
    store.save_timeline([])
    store.clear_queue()
    store.clear_media()
    del _media_queue[:]
    pyotherside.send("logged_out")
