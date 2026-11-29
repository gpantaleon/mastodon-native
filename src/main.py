"""
Bridge between Python and QML via PyOtherSide.

QML imports this module with:
    import io.thp.pyotherside 1.5
    Python { ... importModule('main') ... }

and calls the functions exposed here. Network calls run off the GUI thread
so they don't block the UI; results are returned to QML through signals
(pyotherside.send) that QML listens to in setHandler().

Persistence: every account the user logged in with (instance, access_token,
profile data) is stored in session.json in the app's data directory
(XDG_DATA_HOME or ~/.local/share/<appname>), together with which one is
active, so the sessions survive closing the app. Only one account is active
at a time; all API calls use the active account (_state).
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


# --- Session file location --------------------------------------------------

def _config_dir():
    """
    App data directory on Ubuntu Touch.
    Under confinement, XDG_DATA_HOME points to
    ~/.local/share/<appname>/ automatically.
    """
    base = os.environ.get(
        "XDG_DATA_HOME",
        os.path.join(os.path.expanduser("~"), ".local", "share"),
    )
    # APP_ID is set by Ubuntu Touch; if missing, fall back to the package name.
    app_pkg = os.environ.get("APP_ID", "io.github.gpantaleon.mastodon").split("_")[0]
    path = os.path.join(base, app_pkg)
    try:
        os.makedirs(path, exist_ok=True)
    except OSError:
        pass
    return path


_SESSION_FILE = os.path.join(_config_dir(), "session.json")


# --- In-memory state ---------------------------------------------------------

# Fields stored for each account. "uid" is a random identifier that never
# changes; it names the account's offline files (see offline_store).
_ACCOUNT_FIELDS = (
    "uid",
    "instance",
    "client_id",
    "client_secret",
    "access_token",
    "account_id",
    # Account data (to show the profile while offline)
    "account_data",
    "translation_enabled",
)


def _new_account():
    acc = dict.fromkeys(_ACCOUNT_FIELDS)
    acc["uid"] = uuid.uuid4().hex
    return acc


# All accounts the user has logged in with, in the order they were added.
_accounts = []

# The active account: always one of _accounts, or a blank dict when there
# are none. Every API call reads instance/access_token from here, so
# switching accounts only means pointing _state at another dict.
_state = dict.fromkeys(_ACCOUNT_FIELDS)

# OAuth app credentials of a login in progress. Kept apart from _state so
# that adding an account doesn't disturb the active one until it succeeds.
_login = {}


def _activate(acc):
    """Make `acc` the active account (None: no active account)."""
    global _state
    _state = acc if acc is not None else dict.fromkeys(_ACCOUNT_FIELDS)
    store.set_account(_state.get("uid"))
    # Pending media downloads belong to the previous account's timeline
    del _media_queue[:]


def _is_active(acc):
    return acc is _state


def _find_account(uid=None, account_id=None, instance=None):
    for acc in _accounts:
        if uid is not None and acc.get("uid") == uid:
            return acc
        if (account_id is not None
                and str(acc.get("account_id")) == str(account_id)
                and acc.get("instance") == instance):
            return acc
    return None


def _save_session():
    data = {
        "version": 2,
        "active": _state.get("uid") if any(map(_is_active, _accounts)) else None,
        "accounts": [{k: acc.get(k) for k in _ACCOUNT_FIELDS}
                     for acc in _accounts],
    }
    # Write to a temporary file and rename it, so a crash mid-write can't
    # lose every account at once.
    tmp = _SESSION_FILE + ".tmp"
    try:
        with open(tmp, "w") as f:
            json.dump(data, f)
        os.replace(tmp, _SESSION_FILE)
    except OSError as e:
        pyotherside.send("log", "No se pudo guardar la sesión: %s" % e)


def _valid_uid(uid):
    return (isinstance(uid, str) and len(uid) == 32
            and all(c in "0123456789abcdef" for c in uid))


def _load_session():
    """
    Load the saved accounts and activate the last used one. If the file is
    corrupt or has an unexpected format, ignore it (better to ask for login
    than to fail to start).

    Sessions from before multi-account support (a single flat dict) are
    converted to a one-account list, keeping its offline cache and queue.
    """
    try:
        with open(_SESSION_FILE, "r") as f:
            data = json.load(f)
    except (OSError, json.JSONDecodeError, ValueError, TypeError):
        return False
    if not isinstance(data, dict):
        return False

    legacy = "accounts" not in data
    if legacy:
        raw = [data] if data.get("instance") else []
        active_uid = None
    else:
        raw = data.get("accounts")
        raw = [a for a in raw if isinstance(a, dict)] if isinstance(raw, list) else []
        active_uid = data.get("active")

    accounts = []
    for item in raw:
        acc = _new_account()
        acc.update({k: item.get(k) for k in _ACCOUNT_FIELDS if k != "uid"})
        if _valid_uid(item.get("uid")):
            acc["uid"] = item["uid"]
        accounts.append(acc)
    _accounts[:] = accounts

    if legacy and accounts:
        store.adopt_legacy_files(accounts[0]["uid"])

    active = _find_account(uid=active_uid) if active_uid else None
    if active is None or not active.get("access_token"):
        active = next((a for a in accounts if a.get("access_token")),
                      accounts[0] if accounts else None)
    _activate(active)
    if legacy and accounts:
        _save_session()
    return bool(accounts)


def _account_summary(acc):
    """What QML needs to list an account in the account switcher."""
    data = acc.get("account_data") if isinstance(acc.get("account_data"), dict) else {}
    avatar = data.get("avatar_static") or data.get("avatar") or ""
    return {
        "uid": acc.get("uid"),
        "instance": acc.get("instance") or "",
        "acct": data.get("acct") or data.get("username") or "",
        "display_name": data.get("display_name") or "",
        "emojis": data.get("emojis") or [],
        # Use the cached avatar when we have it, so it shows offline too
        "avatar": store.media_local_url(avatar) or avatar,
        "active": _is_active(acc),
        "logged_in": bool(acc.get("access_token")),
    }


def _send_accounts():
    pyotherside.send("accounts_changed", [_account_summary(a) for a in _accounts])


def _account_data(acc):
    saved = acc.get("account_data")
    if isinstance(saved, dict) and saved:
        return saved
    # Session from an older version that did not store this data.
    return {"id": acc.get("account_id") or "",
            "username": "", "acct": "", "display_name": "",
            "note": "", "avatar": "", "avatar_static": "",
            "statuses_count": 0, "following_count": 0,
            "followers_count": 0}


def _announce_active():
    """
    Tell QML which account is active: its profile, whether its server
    translates, and how many actions it has pending. QML rebuilds the main
    page from scratch, so every view reloads with the new account.
    """
    _send_accounts()
    if not _state.get("access_token"):
        pyotherside.send("need_login", _state.get("instance") or "")
        return
    pyotherside.send("session_restored", _account_data(_state))
    pyotherside.send("translation_support", bool(_state.get("translation_enabled")))
    pyotherside.send("pending_count", store.queue_size())


def _token_expired():
    """The active account's token was rejected: ask to log in again."""
    _state["access_token"] = None
    _save_session()
    _send_accounts()
    pyotherside.send("need_login", _state.get("instance") or "")


# --- Helper to run tasks and report exceptions ------------------------------

# Toots per page. 40 is the maximum the Mastodon API accepts for timelines;
# with fewer, scrolling requests new pages twice as often.
PAGE_SIZE = 40


def _run_async(fn):
    """
    Run fn(), catching any exception.

    IMPORTANT: we do NOT create threads here. PyOtherSide already runs calls
    from QML on its own Python thread, separate from the GUI thread, so
    network requests don't block the UI.

    Creating extra threads caused 'pyotherside.send' to be emitted from
    threads PyOtherSide doesn't manage; when QML reacted by touching a Timer,
    Qt tried to start it from the wrong thread and the app died with SEGV
    ("Timers cannot be started from another thread").
    """
    try:
        fn()
    except Exception:  # noqa: BLE001
        # The full traceback goes to the log (clickable logs); the user only
        # sees a readable message.
        traceback.print_exc()
        pyotherside.send("log", "Error interno:\n%s" % traceback.format_exc())
        pyotherside.send("error", "Ocurrió un error inesperado. Inténtalo de nuevo.")


# --- Functions exposed to QML -----------------------------------------------

def check_saved_session():
    """
    Called by QML on app startup.

    We make NO network requests here. If there is a saved session, we
    restore it instantly from disk. This keeps startup from blocking on the
    network (while offline, that call could hang the process and prevent
    the app from opening again).

    Token validity is checked implicitly when loading the timeline: if the
    server responds 401, we end the session and ask for login there.
    """
    def task():
        pyotherside.send("log", "check_saved_session: inicio")
        if not _load_session() or not _state.get("access_token"):
            pyotherside.send("log", "check_saved_session: sin sesión -> login")
            _send_accounts()
            pyotherside.send("need_login", _state.get("instance") or "")
            return
        pyotherside.send("log", "check_saved_session: sesión restaurada (sin red)")
        _announce_active()
    _run_async(task)


def refresh_account():
    """
    Refresh the account data from the server. Called once we know we are
    online (after successfully loading the timeline), never at startup.
    Emits 'account_refreshed' or, if the token is no longer valid, 'need_login'.
    """
    def task():
        account = api.verify_credentials(_state["instance"], _state["access_token"])
        if "error" in account:
            if _is_token_error(account["error"]):
                _token_expired()
            return
        _state["account_id"] = account.get("id")
        _state["account_data"] = account
        _save_session()
        _send_accounts()
        pyotherside.send("account_refreshed", account)
    _run_async(task)


def _is_token_error(message):
    """True if the error indicates the token is no longer valid."""
    msg = str(message).lower()
    return ("401" in msg
            or "token" in msg
            or "unauthorized" in msg
            or "invalid" in msg)


def start_login(instance):
    """
    Login step 1: register the app on the instance and return the
    authorization URL to open in the WebView. Emits 'authorize_url' or 'error'.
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
        _login.clear()
        _login["instance"] = api._normalize_instance(instance)
        _login["client_id"] = creds["client_id"]
        _login["client_secret"] = creds["client_secret"]
        url = api.build_authorize_url(_login["instance"], _login["client_id"])
        pyotherside.send("authorize_url", url)
    _run_async(task)


def finish_login(code):
    """
    Login step 2: take the authorization code (intercepted from the
    WebView) and exchange it for an access_token. Emits 'login_success'
    with the account, or 'error'.
    """
    def task():
        if not _login.get("instance"):
            pyotherside.send("error", "Ocurrió un error inesperado. Inténtalo de nuevo.")
            return
        instance = _login["instance"]
        token_resp = api.exchange_code_for_token(
            instance,
            _login["client_id"],
            _login["client_secret"],
            code,
        )
        if "error" in token_resp:
            pyotherside.send("error", token_resp["error"])
            return
        token = token_resp["access_token"]
        account = api.verify_credentials(instance, token)
        if "error" in account:
            pyotherside.send("error", account["error"])
            return
        # Logging in again with an account we already have (e.g. after
        # its token expired) updates it instead of adding a duplicate.
        acc = _find_account(account_id=account.get("id"), instance=instance)
        if acc is None:
            acc = _new_account()
            _accounts.append(acc)
        acc["instance"] = instance
        acc["client_id"] = _login["client_id"]
        acc["client_secret"] = _login["client_secret"]
        acc["access_token"] = token
        acc["account_id"] = account.get("id")
        acc["account_data"] = account
        _login.clear()
        _activate(acc)
        _save_session()
        _send_accounts()
        pyotherside.send("translation_support", bool(acc.get("translation_enabled")))
        pyotherside.send("pending_count", store.queue_size())
        pyotherside.send("login_success", account)
    _run_async(task)


def load_timeline(max_id=None):
    """
    Load the home timeline. Emits 'timeline_loaded' with the list of toots,
    or 'error'. If max_id is given, load older toots (pagination).

    Offline mode: if the request fails due to the network and it is NOT
    pagination, the saved cache is used and the UI is notified via
    'offline_mode'.
    """
    def task():
        result = api.get_home_timeline(
            _state["instance"],
            _state["access_token"],
            limit=PAGE_SIZE,
            max_id=max_id,
        )
        if isinstance(result, dict) and "error" in result:
            # Network failure? Then try the cache.
            if not max_id and _is_network_error(result["error"]):
                cached = store.load_timeline()
                pyotherside.send("log",
                                 "load_timeline: sin red, caché con %d toots"
                                 % len(cached))
                if cached:
                    # Replace URLs with the already downloaded local ones
                    cached = _localize_media(cached)
                    pyotherside.send("offline_mode", True)
                    pyotherside.send("timeline_loaded", cached, False)
                    return
            # Token no longer valid? Then the user must log in again.
            if _is_token_error(result["error"]):
                _token_expired()
                return
            pyotherside.send("error", result["error"])
            return
        # Loaded successfully: we are online
        pyotherside.send("offline_mode", False)
        # Only store the first page (the most recent timeline)
        if not max_id:
            store.save_timeline(result)
            # Queue images and videos for background download so they are
            # available the next time there is no network.
            del _media_queue[:]
            _media_queue.extend(_collect_media_urls(result))
            pyotherside.send("media_cache_progress", len(_media_queue))
            # We know we are online: take the chance to refresh the account
            if not _state.get("account_data"):
                refresh_account()
            if _state.get("translation_enabled") is None:
                check_translation_support()
        # Whatever is already cached is shown from disk: it loads instantly
        # and doesn't waste data downloading the same thing again.
        result = _localize_media(result)
        pyotherside.send("timeline_loaded", result, bool(max_id))
    _run_async(task)


def _is_network_error(message):
    """Heuristic to tell a network failure apart from an API error."""
    msg = str(message).lower()
    return ("error de red" in msg
            or "network" in msg
            or "urlopen" in msg
            or "temporary failure" in msg
            or "name or service not known" in msg
            or "timed out" in msg
            or "unreachable" in msg)


# --- Images attached when posting ---------------------------------------

_IMAGE_EXTS = (".jpg", ".jpeg", ".png", ".gif", ".webp")


def _compose_dir():
    """
    Folder where images chosen for a toot are copied.
    Content Hub puts them in a temporary folder (HubIncoming) that the system
    may clean up; we copy them to our cache so they're still there on upload.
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
    """Convert 'file:///path/with%20spaces.jpg' into a filesystem path."""
    url = str(url)
    if url.startswith("file://"):
        url = url[len("file://"):]
    return urllib.parse.unquote(url)


def stage_images(urls):
    """
    Copy the images chosen in the picker to the app cache.
    Emits 'images_staged' with the list of paths ready to upload.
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
    """Delete cached images the user removed or that were already posted."""
    for p in paths or []:
        if str(p).startswith(_compose_dir()):
            try:
                os.remove(p)
            except OSError:
                pass


def post_toot(text, visibility="public", in_reply_to_id=None, image_paths=None,
              options=None):
    """
    Post a toot, optionally with up to 4 images.

    options (dict, all optional):
      spoiler_text  content warning (CW)
      quote_policy  public | followers | nobody — who may quote it
      descriptions  list of alt texts, one per image
    Emits 'toot_posted' with the created status, or 'error'.

    Images are uploaded first (emitting 'upload_progress'); if there is no
    network to upload them, an error is shown: images are not stored in the
    offline queue. If the images upload fine but the toot fails due to the
    network, the toot is queued with the ids of the uploaded images.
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
    Toggle a toot's favourite. Emits 'status_updated' with the new status,
    or 'error'. currently_favourited is the CURRENT state (to know whether
    to favourite or unfavourite).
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
    Toggle a toot's boost. Emits 'status_updated' with the new status,
    or 'error'. Note: when undoing a reblog, the API returns the original
    status wrapped; we normalize it in QML.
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


# --- Toot options menu ----------------------------------------------------
# These actions are not stored in the offline queue: deleting or editing a
# toot hours later, once the network returns, would surprise more than help.

_SIN_RED_MENU = "Necesitas conexión a internet para hacer esto."


def _menu_error(result):
    msg = result["error"]
    pyotherside.send("error", _SIN_RED_MENU if _is_network_error(msg) else msg)


def status_menu_action(status_id, action):
    """
    bookmark/unbookmark, pin/unpin, mute/unmute.
    Emits 'status_updated' with the updated toot, or 'error'.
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
    """Delete your own toot. Emits 'toot_deleted' with its id, or 'error'."""
    def task():
        result = api.delete_status(
            _state["instance"], _state["access_token"], status_id)
        if "error" in result:
            _menu_error(result)
            return
        pyotherside.send("toot_deleted", str(status_id))
    _run_async(task)


def load_toot_source(status_id):
    """Fetch the original text for editing. Emits 'toot_source' (id, text)."""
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
    """Save an edited toot. Emits 'toot_edited' with the new toot."""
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
    """Change who may quote the toot. Emits 'status_updated'."""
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
    Load notifications. Emits 'notifications_loaded' with the list,
    or 'error'.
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
    Load the current user's toots (for the Profile tab). Emits
    'profile_statuses_loaded' with the list, or 'error'.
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
    Suggestions while typing a mention (@) or a hashtag (#).
    kind: "accounts" | "hashtags". Emits 'autocomplete_results' with
    (query, kind, list). On failure, silently returns an empty list:
    a missing suggestion doesn't deserve an error message.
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
    Run a search. Emits 'search_results' with accounts/hashtags/statuses,
    or 'error'.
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
    Load another account's data (to view its profile). Emits
    'account_profile_loaded' with the account, or 'error'.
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
    Load another account's toots by its id. Emits
    'account_statuses_loaded' with the list, or 'error'.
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
    Load a hashtag's toots. Emits 'hashtag_loaded' with the list,
    or 'error'.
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
    Check whether you follow an account. Emits 'relationship_loaded' with
    the relationship, or 'error'. Includes is_self to tell whether it is
    your own account.
    """
    def task():
        if str(account_id) == str(_state.get("account_id")):
            # It's your own account: you can't follow yourself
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
    Toggle follow/unfollow for an account. Emits 'relationship_loaded'
    with the updated relationship, or 'error'.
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
    Check whether you follow a hashtag. Emits 'tag_info_loaded' with the tag,
    or 'error'.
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
    Toggle follow/unfollow for a hashtag. Emits 'tag_info_loaded' with the
    updated tag, or 'error'.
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
    Report how many actions are pending sync.
    Emits 'pending_count' with the number.
    """
    pyotherside.send("pending_count", store.queue_size())


# Whether sync_pending is running (a list so the task can modify it)
_syncing = [False]


def sync_pending():
    """
    Try to send all pending actions in the queue.
    Successfully sent ones are removed; those failing due to the network are
    kept for the next attempt. Emits 'sync_finished' with how many were
    sent and how many remain.
    """
    # Reentrancy guard: sync_pending refreshes the timeline at the end,
    # which re-emits 'offline_mode' and could trigger this function again.
    if _syncing[0]:
        return

    def task():
        queue = store.get_queue()
        if not queue:
            pyotherside.send("sync_finished", 0, 0)
            return

        _syncing[0] = True
        try:
            remaining = []
            sent = 0
            for item in queue:
                action = item.get("action")
                p = item.get("params", {})
                result = _replay_action(action, p)

                if result is None:
                    # Unknown action: drop it so it doesn't block the queue
                    continue
                if isinstance(result, dict) and "error" in result:
                    if _is_network_error(result["error"]):
                        # Still offline: keep this one and the rest
                        remaining.append(item)
                        continue
                    # API error (e.g. toot already deleted): drop it
                    continue
                sent += 1

            store.replace_queue(remaining)
            pyotherside.send("sync_finished", sent, len(remaining))
        finally:
            _syncing[0] = False

        # If anything was sent, refresh the timeline to reflect it
        if sent > 0:
            load_timeline()
    _run_async(task)


def _replay_action(action, p):
    """Replay a queued action. Returns the API result."""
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


# Queue of media URLs pending download to the cache.
# Filled when the timeline loads while online, and drained gradually
# in small batches so the Python thread isn't blocked.
_media_queue = []


def _collect_media_urls(toots):
    """
    Extract the URLs worth caching from a list of toots:
    avatars, images and (if small) videos/GIFs.
    Returns a list of (url, is_video) tuples.
    """
    # Three priority tiers: avatars and thumbnails (small, seen first),
    # then full images, and finally videos (large).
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
            # In federated toots 'url' may be empty (our instance hasn't
            # copied the file yet); then the remote URL is used.
            add(m.get("preview_url") or m.get("preview_remote_url"), False)
            mtype = m.get("type")
            if mtype in ("video", "gifv"):
                add(m.get("url") or m.get("remote_url"), True, videos)
            elif mtype == "image":
                add(m.get("url") or m.get("remote_url"), False, large)
    return small + large + videos


def _localize_media(toots):
    """
    Replace remote URLs with local ones (file://) for files we already
    have cached. That way the offline timeline shows saved avatars, images
    and videos instead of blanks.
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


# Consecutive download failures (a list so it can be modified inside task)
_media_fails = [0]


def cache_next_media():
    """
    Download the next batch of pending media (a few at a time, so the app
    isn't blocked). Emits 'media_cache_progress' with how many remain.
    QML calls it repeatedly while items remain.

    If we detect there is no network, we empty the queue and stop: retrying
    downloads while offline blocks the Python thread for seconds and can
    prevent the app from closing (and therefore from opening again).
    """
    def task():
        # Only one file downloaded per call: that way a translation, a
        # favourite or a post never waits behind several downloads.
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
                # Two failures in a row (even across separate calls):
                # assume there is no network and stop.
                if _media_fails[0] >= 2:
                    del _media_queue[:]
                    _media_fails[0] = 0
                    pyotherside.send("log",
                                     "caché de medios: sin red, se detiene")
            break
        pyotherside.send("media_cache_progress", len(_media_queue))
    _run_async(task)


def clear_media_cache():
    """Clear the image and video cache. Emits 'media_cache_cleared'."""
    store.clear_media()
    del _media_queue[:]
    pyotherside.send("media_cache_cleared", 0)


def get_media_cache_size():
    """Emit 'media_cache_size' with the cache size in MB."""
    mb = store.media_cache_size() / (1024.0 * 1024.0)
    pyotherside.send("media_cache_size", round(mb, 1))


# --- Toot translation ----------------------------------------------------

def check_translation_support():
    """
    Check whether the server translates toots. Called once online (after
    loading the timeline), never at startup. Emits 'translation_support'.
    """
    def task():
        if _state.get("translation_enabled") is not None:
            pyotherside.send("translation_support", _state["translation_enabled"])
            return
        ok = api.get_translation_support(_state["instance"], _state["access_token"])
        if ok is None:
            return  # offline: retry on the next load
        _state["translation_enabled"] = ok
        pyotherside.send("translation_support", ok)
    _run_async(task)


def translate_toot(status_id, lang):
    """
    Translate a toot into the device language. Emits 'toot_translated' with
    (status_id, content_html, source_language, provider), or
    'translation_failed' with (status_id, message).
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
    """
    Log out of the active account: forget it along with its offline cache
    and pending actions, then switch to another account if there is one.
    The media cache is cleared too, so nothing seen with this account stays
    on the device.
    """
    def task():
        acc = _state
        store.delete_account_data(acc.get("uid"))
        _accounts[:] = [a for a in _accounts if a is not acc]
        store.clear_media()
        pyotherside.send("media_cache_cleared", 0)
        nxt = next((a for a in _accounts if a.get("access_token")),
                   _accounts[0] if _accounts else None)
        _activate(nxt)
        _save_session()
        if nxt is None:
            _send_accounts()
            pyotherside.send("logged_out")
            return
        _announce_active()
    _run_async(task)


# --- Multiple accounts -------------------------------------------------------

def get_accounts():
    """Emit 'accounts_changed' with the list of accounts."""
    _send_accounts()


def switch_account(uid):
    """
    Make account `uid` the active one. QML reloads everything for it
    ('session_restored'), or shows the login page if its token expired
    ('need_login').
    """
    def task():
        acc = _find_account(uid=uid)
        if acc is None:
            return
        if not _is_active(acc):
            _activate(acc)
            _save_session()
        _announce_active()
    _run_async(task)


def cancel_login():
    """Forget the credentials of a login that was abandoned."""
    _login.clear()
