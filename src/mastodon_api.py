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
import ssl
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


def _request(method, url, data=None, headers=None, timeout=8):
    """
    Realiza una petición HTTP y devuelve (status_code, cuerpo_parseado_json).
    Nunca lanza excepción hacia arriba: devuelve (0, {"error": ...}) si algo falla,
    para que el lado QML siempre reciba una respuesta manejable.
    """
    if headers is None:
        headers = {}

    body = None
    if data is not None:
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


def post_status(instance, access_token, text, visibility="public", in_reply_to_id=None):
    """
    Publica un nuevo toot (o una respuesta si in_reply_to_id se pasa).
    visibility: public | unlisted | private | direct
    Devuelve el estado creado, o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses" % instance
    headers = {"Authorization": "Bearer %s" % access_token}
    data = {
        "status": text,
        "visibility": visibility,
    }
    if in_reply_to_id:
        data["in_reply_to_id"] = in_reply_to_id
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


def search(instance, access_token, query, limit=20):
    """
    Busca cuentas, hashtags y toots que coincidan con la consulta.
    Usa /api/v2/search. Devuelve dict con claves 'accounts', 'hashtags',
    'statuses', o {"error": ...}.
    """
    instance = _normalize_instance(instance)
    query = query.strip()
    if not query:
        return {"accounts": [], "hashtags": [], "statuses": []}
    params = {
        "q": query,
        "limit": limit,
        "resolve": "true",   # permite encontrar cuentas remotas por @user@server
    }
    url = "https://%s/api/v2/search?%s" % (
        instance, urllib.parse.urlencode(params))
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("GET", url, headers=headers)
    if status == 200 and isinstance(body, dict):
        return {
            "accounts": body.get("accounts", []),
            "hashtags": body.get("hashtags", []),
            "statuses": body.get("statuses", []),
        }
    if isinstance(body, dict):
        return {"error": body.get("error", "La búsqueda falló (HTTP %s)" % status)}
    return {"error": "Respuesta inesperada del servidor (HTTP %s)" % status}


def get_tag_timeline(instance, access_token, hashtag, limit=20, max_id=None):
    """
    Obtiene los toots de un hashtag concreto (al tocar un resultado de tag).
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


def search(instance, access_token, query, search_type=None, limit=20):
    """
    Busca en Mastodon usando /api/v2/search.
    Devuelve dict con 'accounts', 'hashtags' y 'statuses' (listas),
    o {"error": ...}.
    search_type: None (todo), "accounts", "hashtags" o "statuses".
    """
    instance = _normalize_instance(instance)
    params = {"q": query, "limit": limit, "resolve": "true"}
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
