"""
Mastodon API client using ONLY the Python standard library.
No external dependencies -> clean Clickable build with no C extensions.

Covers what v0.1 needs:
  - App registration (/api/v1/apps)
  - OAuth flow (authorize URL + exchanging the code for a token)
  - Credential verification
  - Home timeline and public timeline

All network calls are synchronous and meant to run in a separate thread
from main.py (PyOtherSide runs the functions off the GUI thread, so they
don't block the UI).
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

# Global socket timeout: guarantees that NO connection can be left waiting
# forever. Without it, losing the network could leave a request hanging the
# process and prevent the app from opening again.
socket.setdefaulttimeout(8)

# Client application constants
CLIENT_NAME = "Ubuntu Touch Mastodon"
CLIENT_WEBSITE = "https://open-store.io/app/io.github.gpantaleon.mastodon"
# "Out-of-band" redirect_uri: Mastodon shows the code on screen to
# copy/paste. Since we use a WebView, we intercept it automatically.
REDIRECT_URI = "urn:ietf:wg:oauth:2.0:oob"
SCOPES = "read write follow push"

# Standard SSL context (verifies certificates; Mastodon instances use
# HTTPS with valid certificates).
_SSL_CTX = ssl.create_default_context()


def _request(method, url, data=None, headers=None, timeout=8,
             raw_body=None, content_type=None):
    """
    Performs an HTTP request and returns (status_code, parsed_json_body).
    Never raises: returns (0, {"error": ...}) if anything fails, so the QML
    side always receives a manageable response.

    data can be a dict or a list of (key, value) pairs; the list allows
    repeating keys, such as 'media_ids[]'. raw_body + content_type send an
    already built body (e.g. multipart for image uploads).
    """
    if headers is None:
        headers = {}

    body = None
    if raw_body is not None:
        body = raw_body
        headers["Content-Type"] = content_type
    elif data is not None:
        # Send as application/x-www-form-urlencoded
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
    except Exception as e:  # noqa: BLE001 - we want to catch everything for QML
        return 0, {"error": "Error inesperado: %s" % str(e)}


def register_app(instance):
    """
    Registers the app on the instance and returns the client credentials.
    Returns a dict with client_id and client_secret, or {"error": ...}.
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
    Builds the OAuth authorization URL that is opened in the WebView.
    The user logs in there and authorizes the app.
    """
    instance = _normalize_instance(instance)
    params = urllib.parse.urlencode({
        "client_id": client_id,
        "scope": SCOPES,
        "redirect_uri": REDIRECT_URI,
        "response_type": "code",
        # Always show the login form, even if the WebView still has a
        # browser session: needed to add a second account on the same server.
        "force_login": "true",
    })
    return "https://%s/oauth/authorize?%s" % (instance, params)


def exchange_code_for_token(instance, client_id, client_secret, code):
    """
    Exchanges the authorization code for an access_token.
    Returns a dict with access_token, or {"error": ...}.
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
    Verifies the token and returns the user's account.
    Returns the account dict, or {"error": ...}.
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
    Fetches the authenticated user's home timeline.
    Returns a list of statuses (toots), or a dict {"error": ...}.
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
    Publishes a new toot (or a reply if in_reply_to_id is given).
    visibility: public | unlisted | private | direct
    media_ids: list of ids returned by upload_media (at most 4).
    spoiler_text: content warning (CW); empty = no warning.
    quote_policy: public | followers | nobody (Mastodon 4.5+). Only sent for
    public or unlisted toots; older servers ignore it.
    Returns the created status, or {"error": ...}.
    """
    if visibility not in VISIBILITIES:
        visibility = "public"
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses" % instance
    headers = {"Authorization": "Bearer %s" % access_token}
    # List of pairs so 'media_ids[]' can be repeated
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
    """Favourites a toot. Returns the updated status or {"error": ...}."""
    return _status_action(instance, access_token, status_id, "favourite")


def unfavourite_status(instance, access_token, status_id):
    """Removes the favourite from a toot."""
    return _status_action(instance, access_token, status_id, "unfavourite")


def reblog_status(instance, access_token, status_id):
    """Boosts a toot. Returns the updated status or {"error": ...}."""
    return _status_action(instance, access_token, status_id, "reblog")


def unreblog_status(instance, access_token, status_id):
    """Undoes the boost of a toot."""
    return _status_action(instance, access_token, status_id, "unreblog")


def _status_action(instance, access_token, status_id, action):
    """
    Generic helper for actions on a toot:
    favourite / unfavourite / reblog / unreblog.
    All are POSTs to /api/v1/statuses/:id/:action and return the status.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s/%s" % (instance, status_id, action)
    headers = {"Authorization": "Bearer %s" % access_token}
    status, body = _request("POST", url, headers=headers)
    if status == 200:
        return body
    return {"error": body.get("error", "Acción '%s' falló (HTTP %s)" % (action, status))}


# --- Toot options menu ----------------------------------------------------
# bookmark / unbookmark / pin / unpin / mute / unmute use _status_action
# (POST /api/v1/statuses/:id/:action), just like favourite and boost.

STATUS_MENU_ACTIONS = ("bookmark", "unbookmark", "pin", "unpin", "mute", "unmute")


def status_menu_action(instance, access_token, status_id, action):
    """Runs a toot menu action. Returns the status or {"error"}."""
    if action not in STATUS_MENU_ACTIONS:
        return {"error": "Acción desconocida: %s" % action}
    return _status_action(instance, access_token, status_id, action)


def delete_status(instance, access_token, status_id):
    """
    Deletes one of your own toots (DELETE /api/v1/statuses/:id).
    Returns the deleted toot or {"error": ...}.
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
    Original text of a toot, for editing it
    (GET /api/v1/statuses/:id/source). Returns {"id","text",...}.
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
    Edits one of your own toots (PUT /api/v1/statuses/:id).
    The current attachment ids are sent again: the documentation doesn't
    guarantee what happens to them if they are omitted.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    # spoiler_text is always sent: empty removes a previous warning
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
    Changes who can quote one of your own toots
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
    Fetches the user's notifications (favourites, boosts, follows,
    mentions). Returns a list of notifications or {"error": ...}.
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
    Fetches the toots posted by an account (for the Profile tab).
    Returns a list of statuses or {"error": ...}.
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
    Searches Mastodon using /api/v2/search.
    Returns a dict with 'accounts', 'hashtags' and 'statuses' (lists),
    or {"error": ...}.
    search_type: None (everything), "accounts", "hashtags" or "statuses".
    """
    instance = _normalize_instance(instance)
    # resolve=true also searches other servers (slow); suggestions while
    # typing use resolve=false to respond quickly.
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
    Fetches an account's data by its id (for viewing other people's profiles).
    Returns the account dict or {"error": ...}.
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
    Fetches the toots for a hashtag (/api/v1/timelines/tag/:hashtag).
    Returns a list of statuses or {"error": ...}.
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
    Follows an account. Returns the updated relationship or {"error": ...}.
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
    Unfollows an account. Returns the updated relationship or {"error": ...}.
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
    Queries the relationship with an account (whether you follow it, it follows you, etc.).
    Returns the first relationship object or {"error": ...}.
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
    Queries a hashtag's info, including whether you follow it ('following' field).
    Returns the tag dict or {"error": ...}.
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
    Follows a hashtag. Returns the updated tag or {"error": ...}.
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
    Unfollows a hashtag. Returns the updated tag or {"error": ...}.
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
    Tells whether the server has translation enabled
    (/api/v2/instance -> configuration.translation.enabled, Mastodon 4.0+).
    Returns True/False, or None if it couldn't be queried (e.g. no network).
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
    Asks the server to translate a toot into language 'lang' (ISO 639-1 code).
    Returns the Translation entity (content, spoiler_text,
    detected_source_language, provider) or {"error": ...}.
    """
    instance = _normalize_instance(instance)
    url = "https://%s/api/v1/statuses/%s/translate" % (instance, status_id)
    headers = {"Authorization": "Bearer %s" % access_token}
    # Translating can take longer than a normal request
    status, body = _request("POST", url, data={"lang": lang},
                            headers=headers, timeout=20)
    if status == 200 and isinstance(body, dict) and "content" in body:
        return body
    # For known codes we give a clear message instead of the technical
    # text (in English) returned by the server.
    if status == 403:
        return {"error": "Este toot no se puede traducir (solo públicos)."}
    if status in (422, 503):
        return {"error": "El servicio de traducción del servidor no está disponible."}
    if isinstance(body, dict) and body.get("error"):
        return {"error": body["error"]}
    return {"error": "No se pudo traducir (HTTP %s)" % status}


# We don't use the mimetypes module: it reads /etc/mime.types, which AppArmor
# blocks inside the app's confinement (PermissionError on the device).
_MIME_BY_EXT = {
    ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".png": "image/png",
    ".gif": "image/gif", ".webp": "image/webp",
}


def _image_mime(data, filename):
    """Detects the image type from its first bytes, falling back to the extension."""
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


MAX_UPLOAD_BYTES = 16 * 1024 * 1024   # usual Mastodon limit for images


def upload_media(instance, access_token, path, description=""):
    """
    Uploads an image to /api/v2/media and returns {"id": ...} once it is ready
    to be attached, or {"error": ...}.

    The multipart body is built by hand to avoid external libraries.
    If the server responds 202 (processing in the background), we poll
    /api/v1/media/:id until it stops returning 206; posting before that
    gives a 422 error ("cannot attach files that have not finished processing").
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
    # Long timeout: uploading a photo over mobile data can take a while.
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

    # Asynchronous processing: wait for the server to finish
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
    Downloads a file (image or video) and returns its bytes.
    Returns None on failure, with no network, or if it exceeds max_bytes.

    We check the Content-Length header first to avoid starting to download
    a huge file, and still cut off reading once the limit is reached.
    """
    if not url:
        return None
    try:
        req = urllib.request.Request(url, headers={"User-Agent": CLIENT_NAME})
        # Short timeout: an image taking more than 5 s isn't worth blocking
        # the Python thread (and with the network down, waiting keeps the
        # app from closing cleanly).
        with urllib.request.urlopen(req, timeout=5, context=_SSL_CTX) as resp:
            length = resp.headers.get("Content-Length")
            if length:
                try:
                    if int(length) > max_bytes:
                        return None
                except ValueError:
                    pass
            # Read one extra byte to detect whether it exceeds the limit
            data = resp.read(max_bytes + 1)
            if len(data) > max_bytes:
                return None
            return data
    except Exception:  # noqa: BLE001 - any failure = don't cache
        return None


def _normalize_instance(instance):
    """Cleans up the instance: strips https://, trailing slashes and whitespace."""
    instance = instance.strip()
    instance = instance.replace("https://", "").replace("http://", "")
    instance = instance.rstrip("/")
    return instance
