/*
 * Login page.
 *
 * Step 1: the user enters their instance (mastodon.social by default).
 * Step 2: a WebView opens ONLY with Mastodon's OAuth authorization page
 *         (which is simple HTML/JS and does run in UT's Chromium,
 *         unlike the full timeline frontend).
 * Step 3: after authorizing, Mastodon shows the OOB code. We capture it
 *         automatically from the DOM/title and pass it to Python to
 *         exchange it for a token.
 *
 * Also used to add another account (addingAccount: pushed on top of the
 * main page, which it returns to on "back") and to log in again when an
 * account's token expired (instance: prefilled server).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import QtWebEngine 1.7

Page {
    id: loginPage

    // Server to prefill (e.g. that of an account whose token expired)
    property string instance: ""
    // True when logging in with an extra account from the main page
    property bool addingAccount: false

    header: PageHeader {
        id: pageHeader
        title: loginPage.addingAccount ? i18n.tr("Añadir cuenta")
                                       : i18n.tr("Iniciar sesión")
        // Back from the WebView to the instance form, or (when adding an
        // account) from the form to the page we came from
        leadingActionBar.actions: (webview.visible || loginPage.addingAccount)
                                  ? [backAction] : []
        // After a token expired, the other accounts are still usable
        trailingActionBar.actions: (!loginPage.addingAccount && root.loggedInCount > 0)
                                   ? [accountsAction] : []
    }

    Action {
        id: backAction
        iconName: "back"
        onTriggered: {
            if (webview.visible) {
                webview.visible = false;
                webview.url = "about:blank";
                instanceForm.visible = true;
                return;
            }
            root.callPython("cancel_login", []);
            pageStack.pop();
        }
    }

    Action {
        id: accountsAction
        iconName: "contact"
        text: i18n.tr("Cuentas")
        onTriggered: root.openAccounts()
    }

    // --- Instance form ----------------------------------------------------
    Column {
        id: instanceForm
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            margins: units.gu(3)
        }
        spacing: units.gu(2)
        visible: true

        Label {
            width: parent.width
            wrapMode: Text.WordWrap
            text: i18n.tr("Escribe tu servidor de Mastodon para iniciar sesión.")
            textSize: Label.Large
        }

        TextField {
            id: instanceField
            width: parent.width
            placeholderText: "mastodon.social"
            text: loginPage.instance || "mastodon.social"
            inputMethodHints: Qt.ImhUrlCharactersOnly | Qt.ImhNoAutoUppercase
            onAccepted: startLoginButton.clicked()
        }

        Button {
            id: startLoginButton
            width: parent.width
            text: i18n.tr("Continuar")
            color: theme.palette.normal.positive
            enabled: instanceField.text.trim().length > 0 && root.pythonReady
            onClicked: {
                errorLabel.visible = false;
                busyIndicator.running = true;
                root.currentInstance = instanceField.text.trim();
                root.callPython("start_login", [root.currentInstance]);
            }
        }

        ActivityIndicator {
            id: busyIndicator
            running: false
            anchors.horizontalCenter: parent.horizontalCenter
        }

        Label {
            id: errorLabel
            width: parent.width
            wrapMode: Text.WordWrap
            visible: false
            color: theme.palette.normal.negative
            textSize: Label.Small
        }
    }

    // --- OAuth WebView (hidden until we have the authorize_url) -----------
    WebEngineView {
        id: webview
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        visible: false

        // Scale content to the phone's DPI so it doesn't look tiny.
        zoomFactor: units.gu(1) / 8 * 1

        // Mobile user agent so Mastodon serves its mobile version.
        // Off the record: no cookies are kept between logins, so adding a
        // second account doesn't reuse the first one's browser session.
        profile: WebEngineProfile {
            offTheRecord: true
            httpUserAgent: "Mozilla/5.0 (Linux; Android 11; Mobile) " +
                           "AppleWebKit/537.36 (KHTML, like Gecko) " +
                           "Chrome/87.0.4280.141 Mobile Safari/537.36"
        }

        // The OOB code is shown at /oauth/authorize/native.
        // Watch every load change to capture it.
        onLoadingChanged: {
            if (loadRequest.status === WebEngineView.LoadSucceededStatus) {
                if (url.toString().indexOf("/oauth/authorize/native") !== -1) {
                    extractOobCode();
                }
            }
        }

        function extractOobCode() {
            // Mastodon puts the code in a read-only <input> and also
            // in the page title. Try the input first.
            runJavaScript(
                "(function(){" +
                "  var el = document.querySelector('input[readonly]');" +
                "  if (el && el.value) { return el.value; }" +
                "  var pre = document.querySelector('.oauth-code, code, pre');" +
                "  if (pre && pre.textContent) { return pre.textContent.trim(); }" +
                "  var m = document.title.match(/([A-Za-z0-9_-]{20,})/);" +
                "  if (m) { return m[1]; }" +
                "  return '';" +
                "})()",
                function (code) {
                    if (code && code.length > 0) {
                        webview.visible = false;
                        busyIndicator.running = true;
                        root.callPython("finish_login", ["" + code]);
                    } else {
                        errorLabel.text = i18n.tr(
                            "No se pudo leer el código de autorización. " +
                            "Intenta de nuevo.");
                        errorLabel.visible = true;
                        webview.visible = false;
                        instanceForm.visible = true;
                    }
                }
            );
        }
    }

    // --- Connections to Main.qml's global signals ------------------------
    Connections {
        target: root

        onAuthorizeUrlReady: {
            busyIndicator.running = false;
            instanceForm.visible = false;
            webview.url = url;
            webview.visible = true;
        }

        onErrorOccurred: {
            busyIndicator.running = false;
            errorLabel.text = message;
            errorLabel.visible = true;
            webview.visible = false;
            instanceForm.visible = true;
        }
    }
}
