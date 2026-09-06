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
    property bool pythonReady: false
    // Estado de conexión y cola de acciones pendientes
    property bool offline: false
    property int pendingCount: 0
    // Caché de imágenes/videos para el modo offline
    property int mediaPending: 0
    property real mediaCacheMb: 0

    // Va descargando los medios por lotes, con una pausa entre lotes para
    // no saturar la red ni bloquear la app.
    Timer {
        id: mediaCacheTimer
        interval: 400
        repeat: false
        onTriggered: {
            if (root.mediaPending > 0 && !root.offline && root.pythonReady
                    && Qt.application.state === Qt.ApplicationActive) {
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

            setHandler("need_login", function () {
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("LoginPage.qml"));
            });

            setHandler("session_restored", function (account) {
                root.currentAccount = account;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("MainPage.qml"));
            });

            // Datos de la cuenta actualizados cuando ya hay conexión
            setHandler("account_refreshed", function (account) {
                root.currentAccount = account;
            });

            setHandler("authorize_url", function (url) {
                // LoginPage escucha esto a través de su propia conexión
                root.authorizeUrlReady(url);
            });

            setHandler("login_success", function (account) {
                root.currentAccount = account;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("MainPage.qml"));
            });

            setHandler("timeline_loaded", function (toots, isPagination) {
                root.timelineReady(toots, isPagination);
            });

            setHandler("notifications_loaded", function (notifications, isPagination) {
                root.notificationsReady(notifications, isPagination);
            });

            setHandler("profile_statuses_loaded", function (toots, isPagination) {
                root.profileStatusesReady(toots, isPagination);
            });

            setHandler("search_results", function (results) {
                root.searchResultsReady(results);
            });

            setHandler("account_profile_loaded", function (account) {
                root.accountProfileReady(account);
            });

            setHandler("account_statuses_loaded", function (toots, isPagination) {
                root.accountStatusesReady(toots, isPagination);
            });

            setHandler("hashtag_loaded", function (toots, isPagination) {
                root.hashtagReady(toots, isPagination);
            });

            setHandler("relationship_loaded", function (relationship) {
                root.relationshipReady(relationship);
            });

            setHandler("tag_info_loaded", function (tag) {
                root.tagInfoReady(tag);
            });

            // --- Modo offline ---
            setHandler("offline_mode", function (isOffline) {
                root.offline = isOffline;
                // Al recuperar la conexión, intentamos enviar lo pendiente
                if (!isOffline && root.pendingCount > 0) {
                    python.call("main.sync_pending", []);
                }
            });

            setHandler("queued", function (action, count) {
                root.pendingCount = count;
                root.actionQueued(action, count);
            });

            setHandler("pending_count", function (count) {
                root.pendingCount = count;
            });

            setHandler("sync_finished", function (sent, remaining) {
                root.pendingCount = remaining;
                if (sent > 0) root.syncFinished(sent, remaining);
            });

            // --- Caché de imágenes y videos ---
            // Descargamos los medios por lotes mientras haya pendientes y
            // estemos en línea, para poder verlos luego sin conexión.
            setHandler("media_cache_progress", function (remaining) {
                root.mediaPending = remaining;
                if (remaining > 0 && !root.offline) {
                    // El timer se arranca desde el hilo gráfico, nunca desde
                    // el hilo de Python (provoca "Timers cannot be started
                    // from another thread").
                    Qt.callLater(function () { mediaCacheTimer.restart(); });
                }
            });

            setHandler("media_cache_size", function (mb) {
                root.mediaCacheMb = mb;
            });

            setHandler("media_cache_cleared", function () {
                root.mediaCacheMb = 0;
                root.mediaPending = 0;
            });

            setHandler("status_updated", function (status) {
                root.statusUpdated(status);
            });

            setHandler("toot_posted", function (status) {
                root.tootPosted(status);
            });

            setHandler("logged_out", function () {
                root.currentAccount = null;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("LoginPage.qml"));
            });

            setHandler("error", function (message) {
                root.errorOccurred(message);
            });

            setHandler("log", function (message) {
                console.log("[python] " + message);
            });
        }

        onError: {
            console.log("[pyotherside error] " + traceback);
            root.errorOccurred("Error de Python: " + traceback);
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
    signal actionQueued(string action, int count)
    signal syncFinished(int sent, int remaining)
    signal statusUpdated(var status)
    signal tootPosted(var status)
    signal errorOccurred(string message)

    // Helper para que las páginas llamen a Python de forma uniforme
    function callPython(fn, args) {
        if (!root.pythonReady) {
            console.log("Python aún no está listo, ignorando llamada a " + fn);
            return;
        }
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
        }
        height: errorToastLabel.paintedHeight + units.gu(3)
        radius: units.gu(1)
        color: theme.palette.normal.negative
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

        function show(message) {
            errorToastLabel.text = message;
            opacity = 1;
            // El timer se arranca siempre desde el hilo gráfico: si se hace
            // desde el hilo de Python, Qt avisa ("Timers cannot be started
            // from another thread") y puede desestabilizar la app.
            Qt.callLater(function () { errorToastTimer.restart(); });
        }
    }

    Connections {
        target: root
        onErrorOccurred: errorToast.show(message)
    }
}
