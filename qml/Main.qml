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

    // Estado global compartido entre páginas
    property string currentInstance: ""
    property var currentAccount: null
    property bool pythonReady: false

    // --- Puente Python vía PyOtherSide -------------------------------------
    Python {
        id: python

        Component.onCompleted: {
            addImportPath(Qt.resolvedUrl("../src"));
            importModule("main", function () {
                root.pythonReady = true;
                // Al arrancar, comprobamos si hay sesión guardada
                python.call("main.check_saved_session", []);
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
        anchors.fill: parent

        Component.onCompleted: {
            // Pantalla de carga inicial mientras Python arranca
            push(Qt.resolvedUrl("LoadingPage.qml"));
        }
    }

    // Exponemos pageStack globalmente para las páginas
    property alias stack: pageStack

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
            errorToastTimer.restart();
        }
    }

    Connections {
        target: root
        onErrorOccurred: errorToast.show(message)
    }
}
