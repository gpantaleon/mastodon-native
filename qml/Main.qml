/*
 * Mastodon nativo para Ubuntu Touch — v0.1
 * Login OAuth + timeline de solo lectura.
 * Python (API) <-> QML vía PyOtherSide.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import io.thp.pyotherside 1.5

MainView {
    id: root
    objectName: "mainView"
    applicationName: "io.github.gpantaleon.mastodon"
    automaticOrientation: true

    width: units.gu(45)
    height: units.gu(75)

    // --- Internacionalización -------------------------------------------
    // Carga las traducciones. Clickable compila los .po (carpeta po/) y los
    // instala en share/locale/<lang>/LC_MESSAGES/<dominio>.mo dentro del .click.
    // i18n.tr() usará el idioma del sistema si hay un .mo para ese idioma;
    // si no, usa el texto base (español).
    Component.onCompleted: {
        i18n.domain = "io.github.gpantaleon.mastodon";
    }

    // Estado global compartido entre páginas
    property string currentInstance: ""
    property var currentAccount: null
    // Alto de la barra inferior de la página visible (0 si no tiene)
    readonly property real bottomInset: (pageStack.currentPage
                                         && pageStack.currentPage.bottomInset !== undefined)
                                        ? pageStack.currentPage.bottomInset : 0
    // Espacio que ocupa el aviso mientras se ve: el botón ＋ sube para
    // dejarle sitio, como en Android.
    readonly property real toastSpace: errorToast.opacity > 0
                                       ? errorToast.height + units.gu(1) : 0
    property bool pythonReady: false
    // Estado de conexión y cola de acciones pendientes
    property bool offline: false
    property int pendingCount: 0
    // Traducción: el servidor la soporta, y el idioma del dispositivo
    // ("es_MX" -> "es", "zh_CN" -> "zh").
    property bool translationEnabled: false
    // Si el sistema devuelve una locale genérica ("C", "POSIX"), usamos
    // inglés para no pedir traducciones a un idioma que no existe.
    readonly property string deviceLang: {
        var l = Qt.locale().name.split("_")[0].toLowerCase();
        return (l.length >= 2 && l.length <= 3 && l !== "c") ? l : "en";
    }
    // Caché de imágenes/videos para el modo offline
    property int mediaPending: 0
    property real mediaCacheMb: 0
    // Momento de la última acción del usuario que llama a Python. Mientras
    // sea reciente, las descargas en segundo plano esperan su turno.
    property double lastUserCall: 0

    // Va descargando los medios por lotes, con una pausa entre lotes para
    // no saturar la red ni bloquear la app.
    Timer {
        id: mediaCacheTimer
        interval: 300
        repeat: false
        onTriggered: {
            if (root.mediaPending > 0 && !root.offline && root.pythonReady
                    && Qt.application.state === Qt.ApplicationActive) {
                // El usuario acaba de pedir algo: dejamos libre el hilo de
                // Python un momento y lo volvemos a intentar después.
                if (Date.now() - root.lastUserCall < 1500) {
                    mediaCacheTimer.restart();
                    return;
                }
                root.callPython("cache_next_media", []);
            }
        }
    }

    // Si la app pasa a segundo plano o se está cerrando, paramos de descargar.
    // Una descarga en curso puede impedir que el proceso termine, y entonces
    // la app no vuelve a abrirse hasta reiniciar el teléfono.
    Connections {
        target: Qt.application
        onStateChanged: {
            if (Qt.application.state !== Qt.ApplicationActive) {
                mediaCacheTimer.stop();
            }
        }
    }

    // --- Puente Python vía PyOtherSide -------------------------------------
    Python {
        id: python

        // Registra un manejador de una señal de Python que se ejecuta en el
        // hilo gráfico. PyOtherSide puede invocar los manejadores desde su
        // propio hilo; si ahí se crean páginas o cambian propiedades que
        // arrancan animaciones o timers, Qt avisa con "Timers cannot be
        // started from another thread" y a la larga puede cerrar la app.
        function listen(name, fn) {
            python.setHandler(name, function () {
                var args = arguments;
                Qt.callLater(function () { fn.apply(null, args); });
            });
        }

        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("../src"));
            importModule("main", function () {
                root.pythonReady = true;
                // Al arrancar, comprobamos si hay sesión guardada
                python.call("main.check_saved_session", []);
                // Y cuántas acciones quedaron pendientes de sincronizar
                python.call("main.get_pending_count", []);
            });

            // --- Señales que Python emite hacia QML ---

            listen("need_login", function () {
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("LoginPage.qml"));
            });

            listen("session_restored", function (account) {
                root.currentAccount = account;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("MainPage.qml"));
            });

            // Datos de la cuenta actualizados cuando ya hay conexión
            listen("account_refreshed", function (account) {
                root.currentAccount = account;
            });

            listen("authorize_url", function (url) {
                // LoginPage escucha esto a través de su propia conexión
                root.authorizeUrlReady(url);
            });

            listen("login_success", function (account) {
                root.currentAccount = account;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("MainPage.qml"));
            });

            listen("timeline_loaded", function (toots, isPagination) {
                root.timelineReady(toots, isPagination);
            });

            listen("notifications_loaded", function (notifications, isPagination) {
                root.notificationsReady(notifications, isPagination);
            });

            listen("profile_statuses_loaded", function (toots, isPagination) {
                root.profileStatusesReady(toots, isPagination);
            });

            listen("search_results", function (results) {
                root.searchResultsReady(results);
            });

            listen("account_profile_loaded", function (account) {
                root.accountProfileReady(account);
            });

            listen("account_statuses_loaded", function (toots, isPagination) {
                root.accountStatusesReady(toots, isPagination);
            });

            listen("hashtag_loaded", function (toots, isPagination) {
                root.hashtagReady(toots, isPagination);
            });

            listen("relationship_loaded", function (relationship) {
                root.relationshipReady(relationship);
            });

            listen("tag_info_loaded", function (tag) {
                root.tagInfoReady(tag);
            });

            // --- Imágenes al publicar ---
            listen("images_staged", function (paths) {
                root.imagesStaged(paths);
            });

            listen("upload_progress", function (current, total) {
                root.uploadProgress(current, total);
            });

            // --- Traducción de toots ---
            listen("translation_support", function (enabled) {
                root.translationEnabled = enabled;
            });

            listen("toot_translated", function (statusId, html, fromLang, provider) {
                root.tootTranslated(statusId, html, fromLang, provider);
            });

            listen("translation_failed", function (statusId, message) {
                root.translationFailed(statusId);
                root.errorOccurred(i18n.tr(message));
            });

            // --- Modo offline ---
            listen("offline_mode", function (isOffline) {
                root.offline = isOffline;
                // Al recuperar la conexión, intentamos enviar lo pendiente
                if (!isOffline && root.pendingCount > 0) {
                    python.call("main.sync_pending", []);
                }
            });

            listen("queued", function (action, count) {
                root.pendingCount = count;
                root.actionQueued(action, count);
            });

            listen("pending_count", function (count) {
                root.pendingCount = count;
            });

            listen("sync_finished", function (sent, remaining) {
                root.pendingCount = remaining;
                if (sent > 0) root.syncFinished(sent, remaining);
            });

            // --- Caché de imágenes y videos ---
            // Descargamos los medios por lotes mientras haya pendientes y
            // estemos en línea, para poder verlos luego sin conexión.
            listen("media_cache_progress", function (remaining) {
                root.mediaPending = remaining;
                if (remaining > 0 && !root.offline) {
                    // El timer se arranca desde el hilo gráfico, nunca desde
                    // el hilo de Python (provoca "Timers cannot be started
                    // from another thread").
                    Qt.callLater(function () { mediaCacheTimer.restart(); });
                }
            });

            listen("media_cache_size", function (mb) {
                root.mediaCacheMb = mb;
            });

            listen("media_cache_cleared", function () {
                root.mediaCacheMb = 0;
                root.mediaPending = 0;
            });

            listen("status_updated", function (status) {
                root.statusUpdated(status);
            });

            listen("autocomplete_results", function (query, kind, items) {
                root.autocompleteReady(query, kind, items);
            });

            listen("toot_deleted", function (statusId) {
                root.tootDeleted(statusId);
                root.infoOccurred(i18n.tr("Toot eliminado"));
            });

            listen("toot_source", function (statusId, text, spoiler) {
                root.tootSourceLoaded(statusId, text, spoiler || "");
            });

            listen("toot_edited", function (status) {
                root.tootEdited(status);
            });

            listen("toot_posted", function (status) {
                root.tootPosted(status);
            });

            listen("logged_out", function () {
                root.currentAccount = null;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("LoginPage.qml"));
            });

            listen("error", function (message) {
                // Si el texto está en el catálogo se muestra traducido;
                // si no (mensajes con datos variables), queda tal cual.
                root.errorOccurred(i18n.tr(message));
            });

            setHandler("log", function (message) {
                console.log("[python] " + message);
            });
        }

        onError: {
            console.log("[pyotherside error] " + traceback);
            // La traza va al log; al usuario, un mensaje entendible
            root.errorOccurred(i18n.tr("Ocurrió un error inesperado. Inténtalo de nuevo."));
        }
    }

    // Señales globales que las páginas pueden escuchar
    signal authorizeUrlReady(string url)
    signal timelineReady(var toots, bool isPagination)
    signal notificationsReady(var notifications, bool isPagination)
    signal profileStatusesReady(var toots, bool isPagination)
    signal searchResultsReady(var results)
    signal accountProfileReady(var account)
    signal accountStatusesReady(var toots, bool isPagination)
    signal hashtagReady(var toots, bool isPagination)
    signal relationshipReady(var relationship)
    signal tagInfoReady(var tag)
    signal imagesPicked(var urls)
    signal imagesStaged(var paths)
    signal uploadProgress(int current, int total)
    signal tootTranslated(string statusId, string html, string fromLang, string provider)
    signal translationFailed(string statusId)
    signal actionQueued(string action, int count)
    signal syncFinished(int sent, int remaining)
    signal statusUpdated(var status)
    signal tootPosted(var status)
    signal errorOccurred(string message)
    // Avisos que no son errores ("Vínculo copiado", "Toot eliminado")
    signal infoOccurred(string message)
    signal tootDeleted(string statusId)
    signal autocompleteReady(string query, string kind, var items)
    signal tootSourceLoaded(string statusId, string text, string spoiler)
    signal tootEdited(var status)

    // Helper para que las páginas llamen a Python de forma uniforme
    function callPython(fn, args) {
        if (!root.pythonReady) {
            console.log("Python aún no está listo, ignorando llamada a " + fn);
            return;
        }
        if (fn !== "cache_next_media") root.lastUserCall = Date.now();
        python.call("main." + fn, args || []);
    }

    PageStack {
        id: pageStack
        anchors {
            top: offlineBar.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }

        Component.onCompleted: {
            // Pantalla de carga inicial mientras Python arranca
            push(Qt.resolvedUrl("LoadingPage.qml"));
        }
    }

    // Exponemos pageStack globalmente para las páginas
    property alias stack: pageStack

    // --- Barra de aviso de modo offline -----------------------------------
    // Aparece arriba cuando cambia el estado de conexión o hay acciones sin
    // sincronizar, y se retira sola a los pocos segundos para no comerse
    // espacio de lectura de forma permanente.
    property bool offlineBarShown: false

    // Cada vez que la barra se muestra, programamos su ocultado automático.
    onOfflineBarShownChanged: {
        if (offlineBarShown) {
            Qt.callLater(function () { offlineBarTimer.restart(); });
        }
    }

    onOfflineChanged: {
        offlineBarShown = (offline || pendingCount > 0);
    }

    onPendingCountChanged: {
        if (pendingCount > 0) {
            offlineBarShown = true;
        }
    }

    Timer {
        id: offlineBarTimer
        interval: 5000
        onTriggered: root.offlineBarShown = false
    }

    Rectangle {
        id: offlineBar
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
        }
        height: visible ? units.gu(4) : 0
        visible: root.offlineBarShown && (root.offline || root.pendingCount > 0)
        color: root.offline ? "#B34A00" : "#3A6EA5"
        z: 900

        Behavior on height {
            UbuntuNumberAnimation { duration: 200 }
        }

        Label {
            anchors.centerIn: parent
            color: "white"
            textSize: Label.Small
            text: root.offline
                  ? (root.pendingCount > 0
                     ? i18n.tr("Sin conexión — %1 acción(es) pendiente(s)").arg(root.pendingCount)
                     : i18n.tr("Sin conexión — mostrando contenido guardado"))
                  : i18n.tr("Sincronizando %1 acción(es)…").arg(root.pendingCount)
        }

        MouseArea {
            anchors.fill: parent
            // Tocar la barra reintenta la sincronización
            onClicked: {
                if (root.pendingCount > 0) {
                    root.callPython("sync_pending", []);
                }
            }
        }
    }

    // --- Menú ⋮ de los toots (encima de todo, incluida la barra inferior) ---
    TootMenu {
        id: tootMenu
        anchors.fill: parent
    }

    function openTootMenu(caller, items) {
        tootMenu.open(caller, items);
    }

    // --- Toast de error global --------------------------------------------
    // Cualquier error emitido por Python se muestra brevemente aquí, para que
    // los fallos de la API no pasen desapercibidos.
    Rectangle {
        id: errorToast
        anchors {
            bottom: parent.bottom
            left: parent.left
            right: parent.right
            margins: units.gu(2)
            // Por encima de la barra inferior (Inicio, Explorar…) cuando la
            // página actual tiene una; así el aviso nunca la tapa.
            bottomMargin: units.gu(1) + root.bottomInset
        }
        height: errorToastLabel.paintedHeight + units.gu(3)
        radius: units.gu(1)
        property bool isError: true
        color: isError ? theme.palette.normal.negative : "#E6333333"
        opacity: 0
        visible: opacity > 0
        z: 1000

        Label {
            id: errorToastLabel
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                margins: units.gu(1.5)
            }
            wrapMode: Text.WordWrap
            color: "white"
            textSize: Label.Small
        }

        Behavior on opacity {
            UbuntuNumberAnimation {}
        }

        Timer {
            id: errorToastTimer
            interval: 4000
            onTriggered: errorToast.opacity = 0
        }

        MouseArea {
            anchors.fill: parent
            onClicked: errorToast.opacity = 0
        }

        function show(message, isError) {
            errorToast.isError = (isError !== false);
            errorToastLabel.text = message;
            errorToastTimer.interval = Math.min(10000, 3000 + message.length * 50);
            opacity = 1;
            // El timer se arranca siempre desde el hilo gráfico: si se hace
            // desde el hilo de Python, Qt avisa ("Timers cannot be started
            // from another thread") y puede desestabilizar la app.
            Qt.callLater(function () { errorToastTimer.restart(); });
        }
    }

    Connections {
        target: root
        onErrorOccurred: errorToast.show(message, true)
        onInfoOccurred: errorToast.show(message, false)
    }
}
