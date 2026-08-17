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
import threading
import traceback

import pyotherside

import mastodon_api as api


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
}


def _save_session():
    try:
        with open(_SESSION_FILE, "w") as f:
            json.dump(_state, f)
    except OSError as e:
        pyotherside.send("log", "No se pudo guardar la sesión: %s" % e)


def _load_session():
    try:
        with open(_SESSION_FILE, "r") as f:
            data = json.load(f)
            _state.update(data)
            return True
    except (OSError, json.JSONDecodeError):
        return False


# --- Helper para correr en hilo y reportar excepciones -----------------------

def _run_async(fn):
    """Ejecuta fn() en un hilo daemon, capturando cualquier excepción."""
    def wrapper():
        try:
            fn()
        except Exception:  # noqa: BLE001
            pyotherside.send("error", "Error interno:\n%s" % traceback.format_exc())
    t = threading.Thread(target=wrapper, daemon=True)
    t.start()


# --- Funciones expuestas a QML -----------------------------------------------

def check_saved_session():
    """
    Al arrancar la app, QML llama esto. Si hay una sesión guardada y el token
    sigue siendo válido, emite 'session_restored' con la cuenta; si no,
    emite 'need_login'.
    """
    def task():
        if not _load_session() or not _state.get("access_token"):
            pyotherside.send("need_login")
            return
        account = api.verify_credentials(_state["instance"], _state["access_token"])
        if "error" in account:
            # Token caducado o revocado: limpiamos y pedimos login.
            _state["access_token"] = None
            _save_session()
            pyotherside.send("need_login")
        else:
            _state["account_id"] = account.get("id")
            pyotherside.send("session_restored", account)
    _run_async(task)


def start_login(instance):
    """
    Paso 1 del login: registra la app en la instancia y devuelve la URL de
    autorización para abrir en el WebView. Emite 'authorize_url' o 'error'.
    """
    def task():
        creds = api.register_app(instance)
        if "error" in creds:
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
        pyotherside.send("login_success", account)
    _run_async(task)


def load_timeline(max_id=None):
    """
    Carga el timeline de inicio. Emite 'timeline_loaded' con la lista de toots,
    o 'error'. Si max_id se pasa, carga toots más antiguos (paginación).
    """
    def task():
        result = api.get_home_timeline(
            _state["instance"],
            _state["access_token"],
            limit=20,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("timeline_loaded", result, bool(max_id))
    _run_async(task)


def post_toot(text, visibility="public", in_reply_to_id=None):
    """
    Publica un toot. Emite 'toot_posted' con el estado creado, o 'error'.
    """
    def task():
        if not text or not text.strip():
            pyotherside.send("error", "El toot no puede estar vacío.")
            return
        result = api.post_status(
            _state["instance"],
            _state["access_token"],
            text,
            visibility=visibility,
            in_reply_to_id=in_reply_to_id,
        )
        if "error" in result:
            pyotherside.send("error", result["error"])
            return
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
            pyotherside.send("error", result["error"])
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
            limit=20,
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
            limit=20,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("profile_statuses_loaded", result, bool(max_id))
    _run_async(task)


def do_search(query):
    """
    Busca cuentas, hashtags y toots. Emite 'search_results' con un dict
    {accounts, hashtags, statuses}, o 'error'.
    """
    def task():
        result = api.search(
            _state["instance"],
            _state["access_token"],
            query,
            limit=20,
        )
        if "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("search_results", result)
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
            limit=20,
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
            limit=20,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            pyotherside.send("error", result["error"])
            return
        pyotherside.send("hashtag_loaded", result, bool(max_id))
    _run_async(task)


def logout():
    """Borra la sesión guardada y el estado en memoria."""
    _state["access_token"] = None
    _state["client_id"] = None
    _state["client_secret"] = None
    _state["account_id"] = None
    _save_session()
    pyotherside.send("logged_out")


def get_authorize_redirect_marker():
    """
    Devuelve la parte de URL que el WebView debe vigilar para saber que
    Mastodon ya mostró el código OOB. Con redirect_uri OOB, Mastodon
    redirige a una página cuyo título/URL contiene el código.
    """
    return REDIRECT_MARKER


# Con redirect_uri = urn:ietf:wg:oauth:2.0:oob, Mastodon muestra el código en
# una página /oauth/authorize/native. El código queda en el título de la página.
REDIRECT_MARKER = "/oauth/authorize/native"
