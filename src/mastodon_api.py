"""
Cliente de la API de Mastodon usando SOLO la biblioteca estándar de Python.
Sin dependencias externas -> build de Clickable limpio y sin extensiones C.

Cubre lo necesario para la v0.1:
  - Registro de la aplicación (/api/v1/apps)
  - Flujo OAuth (authorize URL + intercambio de código por token)
  - Verificación de credenciales
  - Timeline de inicio (home) y timeline público

Todas las llamadas de red son síncronas y están pensadas para ejecutarse
en un hilo aparte desde main.py (PyOtherSide corre las funciones fuera del
hilo de la GUI, así que no bloquean la interfaz).
"""

import json
import os
import ssl
import time
import uuid
import socket
import urllib.request
import urllib.parse
import urllib.error

# Timeout global de sockets: garantiza que NINGUNA conexión pueda quedarse
# esperando indefinidamente. Sin esto, al perder la red una petición podía
# dejar el proceso colgado e impedir que la app volviera a abrirse.
socket.setdefaulttimeout(8)

# Constantes de la aplicación cliente
CLIENT_NAME = "Ubuntu Touch Mastodon"
CLIENT_WEBSITE = "https://open-store.io/app/io.github.gpantaleon.mastodon"
# redirect_uri "out-of-band": Mastodon muestra el código en pantalla para
# copiar/pegar. Como usamos un WebView, lo interceptamos automáticamente.
REDIRECT_URI = "urn:ietf:wg:oauth:2.0:oob"
SCOPES = "read write follow push"

# Contexto SSL estándar (verifica certificados; las instancias de Mastodon
# usan HTTPS con certificados válidos).
_SSL_CTX = ssl.create_default_context()


def _request(method, url, data=None, headers=None, timeout=8,
             raw_body=None, content_type=None):
    """
    Realiza una petición HTTP y devuelve (status_code, cuerpo_parseado_json).
    Nunca lanza excepción hacia arriba: devuelve (0, {"error": ...}) si algo falla,
    para que el lado QML siempre reciba una respuesta manejable.

    data puede ser un dict o una lista de pares (clave, valor); la lista permite
    repetir claves, como 'media_ids[]'. raw_body + content_type envían un cuerpo
    ya construido (por ejemplo multipart para subir imágenes).
    """
    if headers is None:
        headers = {}

    body = None
    if raw_body is not None:
        body = raw_body
        headers["Content-Type"] = content_type
    elif data is not None:
        # Enviamos como application/x-www-form-urlencoded
        body = urllib.parse.urlencode(data).encode("utf-8")
        headers.setdefault("Content-Type", "application/x-www-form-urlencoded")

    req = urllib.request.Request(url, data=body, headers=headers, method=method)

    try:
        with urllib.request.urlopen(req, timeout=timeout, context=_SSL_CTX) as resp:
            raw = resp.read().decode("utf-8")
            status = resp.getcode()
            try:
                parsed = json.loads(raw) if raw else {}
            except json.JSONDecodeError:
                parsed = {"raw": raw}
            return status, parsed
    except urllib.error.HTTPError as e:
        raw = e.read().decode("utf-8", errors="replace")
        try:
            parsed = json.loads(raw) if raw else {}
        except json.JSONDecodeError:
            parsed = {"error": raw}
        return e.code, parsed
    except urllib.error.URLError as e:
        return 0, {"error": "Error de red: %s" % str(e.reason)}
    except Exception as e:  # noqa: BLE001 - queremos capturar todo hacia QML
        return 0, {"error": "Error inesperado: %s" % str(e)}


def register_app(instance):
    """
    Registra la aplicación en la instancia y devuelve las credenciales del cliente.
    Devuelve dict con client_id y client_secret, o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/apps" % instance
    data = {
        "client_name": CLIENT_NAME,
        "redirect_uris": REDIRECT_URI,
        "scopes": SCOPES,
        "website": CLIENT_WEBSITE,
    }
    status, body = _request("POST", url, data=data)
    if status == 200 and "client_id" in body:
        return {
            "client_id": body["client_id"],
            "client_secret": body["client_secret"],
        }
    return {"error": body.get("error", "No se pudo registrar la app (HTTP %s)" % status)}


def build_authorize_url(instance, client_id):
    """
    Construye la URL de autorización OAuth que se abre en el WebView.
    El usuario inicia sesión ahí y autoriza la app.
    """
    instance = _normalize_instance(instance)
    params = urllib.parse.urlencode({
        "client_id": client_id,
        "scope": SCOPES,
        "redirect_uri": REDIRECT_URI,
        "response_type": "code",
    })
    return "https://%s/oauth/authorize?%s" % (instance, params)


def exchange_code_for_token(instance, client_id, client_secret, code):
    """
    Intercambia el código de autorización por un access_token.
    Devuelve dict con access_token, o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/oauth/token" % instance
    data = {
        "client_id": client_id,
        "client_secret": client_secret,
        "grant_type": "authorization_code",
        "code": code,
        "redirect_uri": REDIRECT_URI,
        "scope": SCOPES,
    }
    status, body = _request("POST", url, data=data)
    if status == 200 and "access_token" in body:
        return {"access_token": body["access_token"]}
    return {"error": body.get("error", "No se pudo obtener el token (HTTP %s)" % status)}


def verify_credentials(instance, access_token):
    """
    Verifica el token y devuelve la cuenta del usuario.
    Devuelve dict de la cuenta, o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/accounts/verify_credentials" % instance
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "Token inválido (HTTP %s)" % status)}


def get_home_timeline(instance, access_token, limit=20, max_id=None):
    """
    Obtiene el timeline de inicio del usuario autenticado.
    Devuelve una lista de estados (toots), o dict {"error": ...}.
    """
    instance = _normalize_instance(instance)
    params = {"limit": limit}
    if max_id:
        params["max_id"] = max_id
    url = "https://%s/api/v1/timelines/home?%s" % (
        instance, urllib.parse.urlencode(params))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, list):
        return body
    if isinstance(body, dict):
        return {"error": body.get("error", "No se pudo cargar el timeline (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


VISIBILITIES = ("public", "unlisted", "private", "direct")


def post_status(instance, access_token, text, visibility="public",
                in_reply_to_id=None, media_ids=None, spoiler_text="",
                quote_policy=""):
    """
    Publica un nuevo toot (o una respuesta si in_reply_to_id se pasa).
    visibility: public | unlisted | private | direct
    media_ids: lista de ids devueltos por upload_media (máximo 4).
    spoiler_text: advertencia de contenido (CW); vacío = sin advertencia.
    quote_policy: public | followers | nobody (Mastodon 4.5+). Solo se envía
    en toots públicos o no listados; los servidores anteriores lo ignoran.
    Devuelve el estado creado, o {"error": ...}.
    """
    if visibility not in VISIBILITIES:
        visibility = "public"
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses" % instance
    headers = {"Authorization": "Bearer %s" % access_token}
    # Lista de pares para poder repetir 'media_ids[]'
    data = [
        ("status", text or ""),
        ("visibility", visibility),
    ]
    if spoiler_text and spoiler_text.strip():
        data.append(("spoiler_text", spoiler_text.strip()))
    if quote_policy in QUOTE_POLICIES and visibility in ("public", "unlisted"):
        data.append(("quote_approval_policy", quote_policy))
    if in_reply_to_id:
        data.append(("in_reply_to_id", in_reply_to_id))
    for mid in media_ids or []:
        data.append(("media_ids[]", str(mid)))
    status, body = _request("POST", url, data=data, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo publicar (HTTP %s)" % status)}


def favourite_status(instance, access_token, status_id):
    """Marca un toot como favorito. Devuelve el estado actualizado o {"error": ...}."""
    return _status_action(instance, access_token, status_id, "favourite")


def unfavourite_status(instance, access_token, status_id):
    """Quita el favorito de un toot."""
    return _status_action(instance, access_token, status_id, "unfavourite")


def reblog_status(instance, access_token, status_id):
    """Impulsa (boost) un toot. Devuelve el estado actualizado o {"error": ...}."""
    return _status_action(instance, access_token, status_id, "reblog")


def unreblog_status(instance, access_token, status_id):
    """Deshace el boost de un toot."""
    return _status_action(instance, access_token, status_id, "unreblog")


def _status_action(instance, access_token, status_id, action):
    """
    Helper genérico para acciones sobre un toot:
    favourite / unfavourite / reblog / unreblog.
    Todas son POST a /api/v1/statuses/:id/:action y devuelven el estado.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s/%s" % (instance, status_id, action)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("POST", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "Acción '%s' falló (HTTP %s)" % (action, status))}


# --- Menú de opciones de un toot ------------------------------------------
# bookmark / unbookmark / pin / unpin / mute / unmute usan _status_action
# (POST /api/v1/statuses/:id/:accion), igual que favorito e impulso.

STATUS_MENU_ACTIONS = ("bookmark", "unbookmark", "pin", "unpin", "mute", "unmute")


def status_menu_action(instance, access_token, status_id, action):
    """Ejecuta una acción del menú del toot. Devuelve el estado o {"error"}."""
    if action not in STATUS_MENU_ACTIONS:
        return {"error": "Acción desconocida: %s" % action}
    return _status_action(instance, access_token, status_id, action)


def delete_status(instance, access_token, status_id):
    """
    Elimina un toot propio (DELETE /api/v1/statuses/:id).
    Devuelve el toot borrado o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("DELETE", url, headers=headers)
    if status == 200:
        return body
    if status == 404:
        return {"error": "Este toot ya no existe o no es tuyo."}
    return {"error": body.get("error", "No se pudo eliminar (HTTP %s)" % status)}


def get_status_source(instance, access_token, status_id):
    """
    Texto original de un toot, para editarlo
    (GET /api/v1/statuses/:id/source). Devuelve {"id","text",...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s/source" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, dict):
        return body
    return {"error": body.get("error", "No se pudo cargar el toot (HTTP %s)" % status)}


def edit_status(instance, access_token, status_id, text, media_ids=None,
                spoiler_text=""):
    """
    Edita un toot propio (PUT /api/v1/statuses/:id).
    Se reenvían los ids de los adjuntos actuales: la documentación no
    garantiza qué pasa con ellos si se omiten.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    # spoiler_text se envía siempre: vacío quita una advertencia anterior
    data = [("status", text or ""), ("spoiler_text", (spoiler_text or "").strip())]
    for mid in media_ids or []:
        data.append(("media_ids[]", str(mid)))
    status, body = _request("PUT", url, data=data, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo editar (HTTP %s)" % status)}


QUOTE_POLICIES = ("public", "followers", "nobody")


def set_quote_policy(instance, access_token, status_id, policy):
    """
    Cambia quién puede citar un toot propio
    (PUT /api/v1/statuses/:id/interaction_policy, Mastodon 4.5+).
    policy: public | followers | nobody
    """
    if policy not in QUOTE_POLICIES:
        return {"error": "Opción no válida: %s" % policy}
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s/interaction_policy" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("PUT", url, data={"quote_approval_policy": policy},
                            headers=headers)
    if status == 200:
        return body
    if status == 404:
        return {"error": "Tu servidor no permite cambiar quién puede citar este toot."}
    return {"error": body.get("error", "No se pudo cambiar (HTTP %s)" % status)}


def get_notifications(instance, access_token, limit=20, max_id=None):
    """
    Obtiene las notificaciones del usuario (favoritos, boosts, follows,
    menciones). Devuelve lista de notificaciones o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    params = {"limit": limit}
    if max_id:
        params["max_id"] = max_id
    url = "https://%s/api/v1/notifications?%s" % (
        instance, urllib.parse.urlencode(params))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, list):
        return body
    if isinstance(body, dict):
        return {"error": body.get("error", "No se pudieron cargar las notificaciones (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


def get_account_statuses(instance, access_token, account_id, limit=20, max_id=None):
    """
    Obtiene los toots publicados por una cuenta (para la pestaña Perfil).
    Devuelve lista de estados o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    params = {"limit": limit}
    if max_id:
        params["max_id"] = max_id
    url = "https://%s/api/v1/accounts/%s/statuses?%s" % (
        instance, account_id, urllib.parse.urlencode(params))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, list):
        return body
    if isinstance(body, dict):
        return {"error": body.get("error", "No se pudieron cargar los toots (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


def search(instance, access_token, query, search_type=None, limit=20,
           resolve=True):
    """
    Busca en Mastodon usando /api/v2/search.
    Devuelve dict con 'accounts', 'hashtags' y 'statuses' (listas),
    o {"error": ...}.
    search_type: None (todo), "accounts", "hashtags" o "statuses".
    """
    instance = _normalize_instance(instance)
    # resolve=true busca también en otros servidores (lento); las
    # sugerencias al escribir usan resolve=false para responder rápido.
    params = {"q": query, "limit": limit,
              "resolve": "true" if resolve else "false"}
    if search_type:
        params["type"] = search_type
    url = "https://%s/api/v2/search?%s" % (
        instance, urllib.parse.urlencode(params))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, dict):
        return body
    if isinstance(body, dict):
        return {"error": body.get("error", "La búsqueda falló (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


def get_account(instance, access_token, account_id):
    """
    Obtiene los datos de una cuenta por su id (para ver perfiles ajenos).
    Devuelve el dict de la cuenta o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/accounts/%s" % (instance, account_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo cargar la cuenta (HTTP %s)" % status)}


def get_hashtag_timeline(instance, access_token, hashtag, limit=20, max_id=None):
    """
    Obtiene los toots de un hashtag (/api/v1/timelines/tag/:hashtag).
    Devuelve lista de estados o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    params = {"limit": limit}
    if max_id:
        params["max_id"] = max_id
    url = "https://%s/api/v1/timelines/tag/%s?%s" % (
        instance, urllib.parse.quote(hashtag), urllib.parse.urlencode(params))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, list):
        return body
    if isinstance(body, dict):
        return {"error": body.get("error", "No se pudo cargar el hashtag (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


def follow_account(instance, access_token, account_id):
    """
    Sigue a una cuenta. Devuelve la relación actualizada o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/accounts/%s/follow" % (instance, account_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("POST", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo seguir la cuenta (HTTP %s)" % status)}


def unfollow_account(instance, access_token, account_id):
    """
    Deja de seguir a una cuenta. Devuelve la relación actualizada o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/accounts/%s/unfollow" % (instance, account_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("POST", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo dejar de seguir (HTTP %s)" % status)}


def get_relationship(instance, access_token, account_id):
    """
    Consulta la relación con una cuenta (si la sigues, si te sigue, etc.).
    Devuelve el primer objeto de relación o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/accounts/relationships?%s" % (
        instance, urllib.parse.urlencode({"id[]": account_id}))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, list) and len(body) > 0:
        return body[0]
    if status == 200:
        return {"error": "No se encontró la relación con esa cuenta."}
    if isinstance(body, dict):
        return {"error": body.get("error", "No se pudo consultar la relación (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


def get_tag(instance, access_token, hashtag):
    """
    Consulta la info de un hashtag, incluyendo si lo sigues (campo 'following').
    Devuelve el dict del tag o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/tags/%s" % (instance, urllib.parse.quote(hashtag))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo consultar el hashtag (HTTP %s)" % status)}


def follow_tag(instance, access_token, hashtag):
    """
    Sigue un hashtag. Devuelve el tag actualizado o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/tags/%s/follow" % (
        instance, urllib.parse.quote(hashtag))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("POST", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo seguir el hashtag (HTTP %s)" % status)}


def unfollow_tag(instance, access_token, hashtag):
    """
    Deja de seguir un hashtag. Devuelve el tag actualizado o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/tags/%s/unfollow" % (
        instance, urllib.parse.quote(hashtag))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("POST", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "No se pudo dejar de seguir el hashtag (HTTP %s)" % status)}


def get_translation_support(instance, access_token):
    """
    Indica si el servidor tiene la traducción activada
    (/api/v2/instance -> configuration.translation.enabled, Mastodon 4.0+).
    Devuelve True/False, o None si no se pudo consultar (p. ej. sin red).
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v2/instance" % instance
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status != 200 or not isinstance(body, dict):
        return None
    conf = body.get("configuration") or {}
    return bool((conf.get("translation") or {}).get("enabled"))


def translate_status(instance, access_token, status_id, lang):
    """
    Pide al servidor que traduzca un toot al idioma 'lang' (código ISO 639-1).
    Devuelve la entidad Translation (content, spoiler_text,
    detected_source_language, provider) o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s/translate" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    # Traducir puede tardar más que una petición normal
    status, body = _request("POST", url, data={"lang": lang},
                            headers=headers, timeout=20)
    if status == 200 and isinstance(body, dict) and "content" in body:
        return body
    # Para los códigos conocidos damos un mensaje claro en lugar del texto
    # técnico (en inglés) que devuelve el servidor.
    if status == 403:
        return {"error": "Este toot no se puede traducir (solo públicos)."}
    if status in (422, 503):
        return {"error": "El servicio de traducción del servidor no está disponible."}
    if isinstance(body, dict) and body.get("error"):
        return {"error": body["error"]}
    return {"error": "No se pudo traducir (HTTP %s)" % status}


# No usamos el módulo mimetypes: lee /etc/mime.types y AppArmor lo bloquea
# dentro del confinamiento de la app (PermissionError en el dispositivo).
_MIME_BY_EXT = {
    ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png",
    ".gif": "image/gif", ".webp": "image/webp",
}


def _image_mime(data, filename):
    """Detecta el tipo de imagen por sus primeros bytes y, si no, por extensión."""
    if data[:3] == b"\xff\xd8\xff":
        return "image/jpeg"
    if data[:8] == b"\x89PNG\r\n\x1a\n":
        return "image/png"
    if data[:6] in (b"GIF87a", b"GIF89a"):
        return "image/gif"
    if data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        return "image/webp"
    ext = os.path.splitext(filename)[1].lower()
    return _MIME_BY_EXT.get(ext, "application/octet-stream")


MAX_UPLOAD_BYTES = 16 * 1024 * 1024   # límite habitual de Mastodon para imágenes


def upload_media(instance, access_token, path, description=""):
    """
    Sube una imagen a /api/v2/media y devuelve {"id": ...} cuando está lista
    para adjuntarse, o {"error": ...}.

    El multipart se construye a mano para no depender de librerías externas.
    Si el servidor responde 202 (procesando en segundo plano), consultamos
    /api/v1/media/:id hasta que deje de devolver 206; publicar antes de eso
    da error 422 ("no se pueden adjuntar archivos sin procesar").
    """
    instance = _normalize_instance(instance)
    try:
        size = os.path.getsize(path)
        if size > MAX_UPLOAD_BYTES:
            return {"error": "La imagen supera los 16 MB y el servidor no la acepta."}
        with open(path, "rb") as f:
            payload = f.read()
    except OSError:
        return {"error": "No se pudo leer la imagen seleccionada."}

    filename = os.path.basename(path) or "imagen.jpg"
    mime = _image_mime(payload, filename)
    boundary = "----mastodonnative" + uuid.uuid4().hex

    parts = []
    parts.append(("--%s\r\n" % boundary).encode())
    parts.append(('Content-Disposition: form-data; name="file"; filename="%s"\r\n'
                  % filename.replace('"', "")).encode("utf-8"))
    parts.append(("Content-Type: %s\r\n\r\n" % mime).encode())
    parts.append(payload)
    parts.append(b"\r\n")
    if description:
        parts.append(("--%s\r\n" % boundary).encode())
        parts.append(b'Content-Disposition: form-data; name="description"\r\n\r\n')
        parts.append(description.encode("utf-8"))
        parts.append(b"\r\n")
    parts.append(("--%s--\r\n" % boundary).encode())

    url = "https://%s/api/v2/media" % instance
    headers = {"Authorization": "Bearer %s" % access_token}
    # Timeout largo: subir una foto por datos móviles puede tardar.
    status, body = _request("POST", url, headers=headers, timeout=90,
                            raw_body=b"".join(parts),
                            content_type="multipart/form-data; boundary=%s" % boundary)
    if status not in (200, 202) or not isinstance(body, dict) or "id" not in body:
        if isinstance(body, dict) and "error" in body:
            return {"error": body["error"]}
        return {"error": "No se pudo subir la imagen (HTTP %s)" % status}

    media_id = body["id"]
    if status == 200 and body.get("url"):
        return {"id": media_id}

    # Procesamiento asíncrono: esperamos a que el servidor termine
    poll_url = "https://%s/api/v1/media/%s" % (instance, media_id)
    for _ in range(30):
        time.sleep(1)
        st, b = _request("GET", poll_url, headers=headers)
        if st == 200:
            return {"id": media_id}
        if st != 206:
            if isinstance(b, dict) and "error" in b:
                return {"error": b["error"]}
            return {"error": "Error procesando la imagen (HTTP %s)" % st}
    return {"error": "El servidor tardó demasiado en procesar la imagen."}


def download_media(url, max_bytes):
    """
    Descarga un archivo (imagen o video) y devuelve sus bytes.
    Devuelve None si falla, si no hay red, o si excede max_bytes.

    Comprobamos primero la cabecera Content-Length para no empezar a bajar
    un archivo enorme, y aun así cortamos la lectura al llegar al límite.
    """
    if not url:
        return None
    try:
        req = urllib.request.Request(url, headers={"User-Agent": CLIENT_NAME})
        # Timeout corto: una imagen que tarda más de 5 s no merece bloquear
        # el hilo de Python (y con la red caída, esperar impide que la app
        # se cierre limpiamente).
        with urllib.request.urlopen(req, timeout=5, context=_SSL_CTX) as resp:
            length = resp.headers.get("Content-Length")
            if length:
                try:
                    if int(length) > max_bytes:
                        return None
                except ValueError:
                    pass
            # Leemos un byte de más para detectar si se pasa del límite
            data = resp.read(max_bytes + 1)
            if len(data) > max_bytes:
                return None
            return data
    except Exception:  # noqa: BLE001 - cualquier fallo = no cacheamos
        return None


def _normalize_instance(instance):
    """Limpia la instancia: quita https://, barras finales y espacios."""
    instance = instance.strip()
    instance = instance.replace("https://", "").replace("http://", "")
    instance = instance.rstrip("/")
    return instance
