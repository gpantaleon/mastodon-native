/*
 * Página de login.
 *
 * Paso 1: el usuario escribe su instancia (por defecto mastodon.social).
 * Paso 2: se abre un WebView SOLO con la página de autorización OAuth de
 *         Mastodon (que es HTML/JS simple y sí corre en el Chromium de UT,
 *         a diferencia del frontend completo del timeline).
 * Paso 3: tras autorizar, Mastodon muestra el código OOB. Lo capturamos
 *         automáticamente del DOM/título y se lo pasamos a Python para
 *         intercambiarlo por un token.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import QtWebEngine 1.7

Page {
    id: loginPage

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Iniciar sesión")
        // Botón para volver del WebView al formulario de instancia
        leadingActionBar.actions: webview.visible ? [backAction] : []
    }

    Action {
        id: backAction
        iconName: "back"
        onTriggered: {
            webview.visible = false;
            webview.url = "about:blank";
            instanceForm.visible = true;
        }
    }

    // --- Formulario de instancia ------------------------------------------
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
            text: "mastodon.social"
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

    // --- WebView OAuth (oculto hasta tener la authorize_url) ---------------
    WebEngineView {
        id: webview
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        visible: false

        // Escala el contenido al DPI del teléfono para que no se vea diminuto.
        zoomFactor: units.gu(1) / 8 * 1

        // User-agent móvil para que Mastodon sirva su versión móvil.
        profile: WebEngineProfile {
            httpUserAgent: "Mozilla/5.0 (Linux; Android 11; Mobile) " +
                           "AppleWebKit/537.36 (KHTML, like Gecko) " +
                           "Chrome/87.0.4280.141 Mobile Safari/537.36"
        }

        // El código OOB se muestra en /oauth/authorize/native.
        // Vigilamos cada cambio de carga para capturarlo.
        onLoadingChanged: {
            if (loadRequest.status === WebEngineView.LoadSucceededStatus) {
                if (url.toString().indexOf("/oauth/authorize/native") !== -1) {
                    extractOobCode();
                }
            }
        }

        function extractOobCode() {
            // Mastodon pone el código en un <input> de solo lectura y también
            // en el título de la página. Intentamos el input primero.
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

    // --- Conexiones con las señales globales de Main.qml ------------------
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
