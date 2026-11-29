"""
Local storage for offline mode.

Stores two things in the app's data directory:
  - timeline_cache.json : the latest toots from the home timeline, so they
                          can be read without a connection.
  - pending_queue.json  : queue of actions (post, favourite, boost, follow)
                          performed without network that are waiting to be
                          sent once the connection is back.

Uses only the standard library (json, os), like the rest of the project.
"""

import hashlib
import json
import os

MAX_CACHED_TOOTS = 40
# Media cache limits (in bytes)
MAX_MEDIA_CACHE = 60 * 1024 * 1024      # 60 MB in total
MAX_VIDEO_SIZE = 25 * 1024 * 1024       # don't cache videos larger than 25 MB


def _data_dir():
    """
    App data directory on Ubuntu Touch (the same one the session uses).
    """
    base = os.environ.get(
        "XDG_DATA_HOME",
        os.path.join(os.path.expanduser("~"), ".local", "share"),
    )
    app_pkg = os.environ.get("APP_ID", "io.github.gpantaleon.mastodon").split("_")[0]
    path = os.path.join(base, app_pkg)
    try:
        os.makedirs(path, exist_ok=True)
    except OSError:
        pass
    return path


_CACHE_FILE = os.path.join(_data_dir(), "timeline_cache.json")
_QUEUE_FILE = os.path.join(_data_dir(), "pending_queue.json")


# --- Timeline cache -----------------------------------------------------

def save_timeline(toots):
    """
    Saves the home timeline toots (truncated to MAX_CACHED_TOOTS).
    Returns True if saved successfully.
    """
    try:
        subset = toots[:MAX_CACHED_TOOTS]
        with open(_CACHE_FILE, "w") as f:
            json.dump(subset, f)
        return True
    except (OSError, TypeError, ValueError):
        return False


def load_timeline():
    """
    Returns the saved toots, or [] if there is no cache or it is corrupt.
    """
    try:
        with open(_CACHE_FILE, "r") as f:
            data = json.load(f)
            if isinstance(data, list):
                return data
            return []
    except (OSError, json.JSONDecodeError):
        return []


def has_cache():
    """True if a timeline cache has been saved."""
    return os.path.exists(_CACHE_FILE)


# --- Pending actions queue ----------------------------------------------

def _read_queue():
    try:
        with open(_QUEUE_FILE, "r") as f:
            data = json.load(f)
            if isinstance(data, list):
                return data
            return []
    except (OSError, json.JSONDecodeError):
        return []


def _write_queue(queue):
    try:
        with open(_QUEUE_FILE, "w") as f:
            json.dump(queue, f)
        return True
    except (OSError, TypeError, ValueError):
        return False


def enqueue(action, params):
    """
    Adds an action to the pending queue.
    action: "post" | "favourite" | "unfavourite" | "reblog" | "unreblog" |
            "follow" | "unfollow"
    params: dict with the data needed to retry it.
    """
    queue = _read_queue()
    queue.append({"action": action, "params": params})
    _write_queue(queue)
    return len(queue)


def get_queue():
    """Returns the list of pending actions."""
    return _read_queue()


def queue_size():
    """Number of pending actions."""
    return len(_read_queue())


def clear_queue():
    """Empties the queue (after a successful sync)."""
    _write_queue([])


def replace_queue(queue):
    """Replaces the whole queue (to keep only the ones that failed)."""
    _write_queue(queue)


# --- Image and video cache ----------------------------------------------

_MEDIA_DIR = os.path.join(_data_dir(), "media")


def _media_dir():
    try:
        os.makedirs(_MEDIA_DIR, exist_ok=True)
    except OSError:
        pass
    return _MEDIA_DIR


def _media_path(url):
    """Local path where a URL's file is stored (name = hash)."""
    name = hashlib.sha1(url.encode("utf-8")).hexdigest()
    return os.path.join(_media_dir(), name)


def has_media(url):
    """True if that URL is already downloaded into the cache."""
    if not url:
        return False
    return os.path.exists(_media_path(url))


def media_local_url(url):
    """
    Returns the local URL (file://...) if the file is cached,
    or "" if it isn't. QML can use it directly as an Image source.
    """
    if not url:
        return ""
    path = _media_path(url)
    if os.path.exists(path):
        return "file://" + path
    return ""


def save_media(url, data):
    """
    Saves the downloaded bytes of a URL into the cache.
    Returns True if saved.
    """
    if not url or not data:
        return False
    try:
        with open(_media_path(url), "wb") as f:
            f.write(data)
        _prune_media()
        return True
    except OSError:
        return False


def _prune_media():
    """
    If the cache exceeds MAX_MEDIA_CACHE, deletes the oldest files
    until it is below the limit.
    """
    try:
        files = []
        total = 0
        for name in os.listdir(_media_dir()):
            p = os.path.join(_media_dir(), name)
            if os.path.isfile(p):
                st = os.stat(p)
                files.append((st.st_mtime, st.st_size, p))
                total += st.st_size
        if total <= MAX_MEDIA_CACHE:
            return
        # Oldest first
        files.sort()
        for _mtime, size, path in files:
            if total <= MAX_MEDIA_CACHE:
                break
            try:
                os.remove(path)
                total -= size
            except OSError:
                pass
    except OSError:
        pass


def media_cache_size():
    """Total size of the media cache in bytes."""
    total = 0
    try:
        for name in os.listdir(_media_dir()):
            p = os.path.join(_media_dir(), name)
            if os.path.isfile(p):
                total += os.path.getsize(p)
    except OSError:
        pass
    return total


def clear_media():
    """Deletes the entire image and video cache."""
    try:
        for name in os.listdir(_media_dir()):
            p = os.path.join(_media_dir(), name)
            try:
                os.remove(p)
            except OSError:
                pass
    except OSError:
        pass
