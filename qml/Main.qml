/*
 * Native Mastodon for Ubuntu Touch — v0.1
 * OAuth login + read-only timeline.
 * Python (API) <-> QML via PyOtherSide.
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

    // --- Internationalization -------------------------------------------
    // Loads the translations. Clickable compiles the .po files (po/ folder) and
    // installs them in share/locale/<lang>/LC_MESSAGES/<domain>.mo inside the .click.
    // i18n.tr() uses the system language if there is a .mo for it;
    // otherwise it uses the base text (Spanish).
    Component.onCompleted: {
        i18n.domain = "io.github.gpantaleon.mastodon";
    }

    // Global state shared between pages
    property string currentInstance: ""
    property var currentAccount: null
    // Every account the user is logged in with (see main._account_summary):
    // [{uid, instance, acct, display_name, emojis, avatar, active, logged_in}]
    property var accounts: []
    // Number of accounts that can be switched to without logging in again
    readonly property int loggedInCount: {
        var n = 0;
        for (var i = 0; i < accounts.length; i++) {
            if (accounts[i].logged_in) n++;
        }
        return n;
    }
    // Height of the visible page's bottom bar (0 if it has none)
    readonly property real bottomInset: (pageStack.currentPage
                                         && pageStack.currentPage.bottomInset !== undefined)
                                        ? pageStack.currentPage.bottomInset : 0
    // Space taken by the notice while shown: the ＋ button moves up to
    // make room for it, as on Android.
    readonly property real toastSpace: errorToast.opacity > 0
                                       ? errorToast.height + units.gu(1) : 0
    property bool pythonReady: false
    // Connection state and queue of pending actions
    property bool offline: false
    property int pendingCount: 0
    // Translation: whether the server supports it, and the device language
    // ("es_MX" -> "es", "zh_CN" -> "zh").
    property bool translationEnabled: false
    // If the system returns a generic locale ("C", "POSIX"), we use
    // English so we don't request translations into a nonexistent language.
    readonly property string deviceLang: {
        var l = Qt.locale().name.split("_")[0].toLowerCase();
        return (l.length >= 2 && l.length <= 3 && l !== "c") ? l : "en";
    }
    // Image/video cache for offline mode
    property int mediaPending: 0
    property real mediaCacheMb: 0
    // Time of the user's last action that called Python. While
    // it is recent, background downloads wait their turn.
    property double lastUserCall: 0

    // Downloads media in batches, pausing between batches so as
    // not to saturate the network or block the app.
    Timer {
        id: mediaCacheTimer
        interval: 300
        repeat: false
        onTriggered: {
            if (root.mediaPending > 0 && !root.offline && root.pythonReady
                    && Qt.application.state === Qt.ApplicationActive) {
                // The user just requested something: leave the Python thread
                // free for a moment and try again later.
                if (Date.now() - root.lastUserCall < 1500) {
                    mediaCacheTimer.restart();
                    return;
                }
                root.callPython("cache_next_media", []);
            }
        }
    }

    // If the app goes to the background or is closing, stop downloading.
    // A running download can keep the process from exiting, and then
    // the app won't open again until the phone is rebooted.
    Connections {
        target: Qt.application
        onStateChanged: {
            if (Qt.application.state !== Qt.ApplicationActive) {
                mediaCacheTimer.stop();
            }
        }
    }

    // --- Python bridge via PyOtherSide -------------------------------------
    Python {
        id: python

        // Registers a handler for a Python signal that runs on the
        // GUI thread. PyOtherSide may invoke handlers from its
        // own thread; if pages are created there or properties changed that
        // start animations or timers, Qt warns "Timers cannot be
        // started from another thread" and may eventually crash the app.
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
                // On startup, check whether there is a saved session
                python.call("main.check_saved_session", []);
                // And how many actions are still pending sync
                python.call("main.get_pending_count", []);
            });

            // --- Signals Python emits to QML ---

            // instance: the server of the account whose token expired, to
            // prefill the form ("" when there are no accounts)
            listen("need_login", function (instance) {
                root.currentAccount = null;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("LoginPage.qml"),
                               { instance: instance || "" });
            });

            // On startup and when switching accounts: the main page is
            // rebuilt from scratch so every view loads the new account.
            listen("session_restored", function (account) {
                root.currentAccount = account;
                root.offline = false;
                root.mediaPending = 0;
                pageStack.clear();
                pageStack.push(Qt.resolvedUrl("MainPage.qml"));
            });

            listen("accounts_changed", function (accounts) {
                root.accounts = accounts;
            });

            // Account data refreshed once we are online
            listen("account_refreshed", function (account) {
                root.currentAccount = account;
            });

            listen("authorize_url", function (url) {
                // LoginPage listens to this through its own connection
                root.authorizeUrlReady(url);
            });

            listen("login_success", function (account) {
                root.currentAccount = account;
                root.offline = false;
                root.mediaPending = 0;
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

            // --- Images when posting ---
            listen("images_staged", function (paths) {
                root.imagesStaged(paths);
            });

            listen("upload_progress", function (current, total) {
                root.uploadProgress(current, total);
            });

            // --- Toot translation ---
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

            // --- Offline mode ---
            listen("offline_mode", function (isOffline) {
                root.offline = isOffline;
                // When the connection is back, try to send pending items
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

            // --- Image and video cache ---
            // Download media in batches while there are pending items and
            // we are online, so they can be viewed offline later.
            listen("media_cache_progress", function (remaining) {
                root.mediaPending = remaining;
                if (remaining > 0 && !root.offline) {
                    // The timer is started from the GUI thread, never from
                    // the Python thread (that causes "Timers cannot be started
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
                // If the text is in the catalog it is shown translated;
                // otherwise (messages with variable data) it stays as is.
                root.errorOccurred(i18n.tr(message));
            });

            setHandler("log", function (message) {
                console.log("[python] " + message);
            });
        }

        onError: {
            console.log("[pyotherside error] " + traceback);
            // The traceback goes to the log; the user gets a readable message
            root.errorOccurred(i18n.tr("Ocurrió un error inesperado. Inténtalo de nuevo."));
        }
    }

    // Global signals pages can listen to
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
    // Non-error notices ("Link copied", "Toot deleted")
    signal infoOccurred(string message)
    signal tootDeleted(string statusId)
    signal autocompleteReady(string query, string kind, var items)
    signal tootSourceLoaded(string statusId, string text, string spoiler)
    signal tootEdited(var status)

    // Helper so pages call Python in a uniform way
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
            // Initial loading screen while Python starts
            push(Qt.resolvedUrl("LoadingPage.qml"));
        }
    }

    // Expose pageStack globally for the pages
    property alias stack: pageStack

    // --- Accounts ---------------------------------------------------------
    function openAccounts() {
        pageStack.push(Qt.resolvedUrl("AccountsPage.qml"));
    }

    // Log in with another account on top of the current one; going back
    // from the login page returns to where the user was.
    function addAccount() {
        pageStack.push(Qt.resolvedUrl("LoginPage.qml"), { addingAccount: true });
    }

    function switchAccount(uid) {
        root.callPython("switch_account", [uid]);
    }

    // --- Offline mode notice bar -----------------------------------------
    // Appears at the top when the connection state changes or there are
    // unsynced actions, and hides itself after a few seconds so it doesn't
    // permanently eat into reading space.
    property bool offlineBarShown: false

    // Each time the bar is shown, schedule it to hide automatically.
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
            // Tapping the bar retries the sync
            onClicked: {
                if (root.pendingCount > 0) {
                    root.callPython("sync_pending", []);
                }
            }
        }
    }

    // --- Toot ⋮ menu (above everything, including the bottom bar) ---------
    TootMenu {
        id: tootMenu
        anchors.fill: parent
    }

    function openTootMenu(caller, items) {
        tootMenu.open(caller, items);
    }

    // --- Global error toast -----------------------------------------------
    // Any error emitted by Python is shown briefly here, so that
    // API failures don't go unnoticed.
    Rectangle {
        id: errorToast
        anchors {
            bottom: parent.bottom
            left: parent.left
            right: parent.right
            margins: units.gu(2)
            // Above the bottom bar (Home, Explore…) when the
            // current page has one, so the notice never covers it.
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
            // The timer is always started from the GUI thread: if it is
            // started from the Python thread, Qt warns ("Timers cannot be started
            // from another thread") and it can destabilize the app.
            Qt.callLater(function () { errorToastTimer.restart(); });
        }
    }

    Connections {
        target: root
        onErrorOccurred: errorToast.show(message, true)
        onInfoOccurred: errorToast.show(message, false)
    }
}
