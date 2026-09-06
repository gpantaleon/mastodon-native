"""
Almacenamiento local para el modo offline.

Guarda dos cosas en el directorio de datos de la app:
  - timeline_cache.json : los últimos toots del timeline de inicio, para poder
                          leerlos sin conexión.
  - pending_queue.json  : cola de acciones (publicar, favoritar, boostear,
                          seguir) que se hicieron sin red y están pendientes
                          de enviarse cuando vuelva la conexión.

Solo usa la biblioteca estándar (json, os), igual que el resto del proyecto.
"""

import hashlib
import json
import os
import urllib.request
import urllib.error

MAX_CACHED_TOOTS = 40
# Límites del caché de multimedia (en bytes)
MAX_MEDIA_CACHE = 60 * 1024 * 1024      # 60 MB en total
MAX_VIDEO_SIZE = 25 * 1024 * 1024       # no cacheamos videos mayores de 25 MB


def _data_dir():
    """
    Directorio de datos de la app en Ubuntu Touch (el mismo que usa la sesión).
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


# --- Caché del timeline -------------------------------------------------

def save_timeline(toots):
    """
    Guarda los toots del timeline de inicio (recorta a MAX_CACHED_TOOTS).
    Devuelve True si se guardó bien.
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
    Devuelve los toots guardados, o [] si no hay caché o está corrupta.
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
    """True si hay un caché de timeline guardado."""
    return os.path.exists(_CACHE_FILE)


# --- Cola de acciones pendientes ----------------------------------------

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
    Añade una acción a la cola de pendientes.
    action: "post" | "favourite" | "unfavourite" | "reblog" | "unreblog" |
            "follow" | "unfollow"
    params: dict con los datos necesarios para reintentarla.
    """
    queue = _read_queue()
    queue.append({"action": action, "params": params})
    _write_queue(queue)
    return len(queue)


def get_queue():
    """Devuelve la lista de acciones pendientes."""
    return _read_queue()


def queue_size():
    """Número de acciones pendientes."""
    return len(_read_queue())


def clear_queue():
    """Vacía la cola (tras sincronizar con éxito)."""
    _write_queue([])


def replace_queue(queue):
    """Reemplaza la cola completa (para dejar solo las que fallaron)."""
    _write_queue(queue)


# --- Caché de imágenes y videos -----------------------------------------

_MEDIA_DIR = os.path.join(_data_dir(), "media")


def _media_dir():
    try:
        os.makedirs(_MEDIA_DIR, exist_ok=True)
    except OSError:
        pass
    return _MEDIA_DIR


def _media_path(url):
    """Ruta local donde se guarda el archivo de una URL (nombre = hash)."""
    name = hashlib.sha1(url.encode("utf-8")).hexdigest()
    return os.path.join(_media_dir(), name)


def has_media(url):
    """True si esa URL ya está descargada en el caché."""
    if not url:
        return False
    return os.path.exists(_media_path(url))


def media_local_url(url):
    """
    Devuelve la URL local (file://...) si el archivo está cacheado,
    o "" si no lo está. QML puede usarla directamente como fuente de Image.
    """
    if not url:
        return ""
    path = _media_path(url)
    if os.path.exists(path):
        return "file://" + path
    return ""


def save_media(url, data):
    """
    Guarda los bytes descargados de una URL en el caché.
    Devuelve True si se guardó.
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
    Si el caché supera MAX_MEDIA_CACHE, borra los archivos más antiguos
    hasta bajar del límite.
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
        # Más antiguos primero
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
    """Tamaño total del caché de medios en bytes."""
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
    """Borra todo el caché de imágenes y videos."""
    try:
        for name in os.listdir(_media_dir()):
            p = os.path.join(_media_dir(), name)
            try:
                os.remove(p)
            except OSError:
                pass
    except OSError:
        pass
