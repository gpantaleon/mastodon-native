/*
 * Página de redacción de toots.
 * Sirve tanto para toots nuevos como para respuestas (si replyToId se pasa).
 * Permite adjuntar hasta 4 imágenes elegidas con Content Hub, cada una con
 * su descripción (texto alternativo), elegir la visibilidad y quién puede
 * citar, y añadir una advertencia de contenido (CW).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3

Page {
    id: composePage

    // Si se pasan, esta es una respuesta a otro toot
    property string replyToId: ""
    property string replyToUser: ""
    // Visibilidad del toot al que se responde (la respuesta la hereda)
    property string replyVisibility: ""

    // Visibilidad: public | unlisted | private | direct. Por defecto, la
    // que el usuario tiene configurada en su cuenta de Mastodon.
    property string tootVisibility: defaultVisibility()
    // Quién puede citar: public | followers | nobody (Mastodon 4.5+)
    property string quotePolicy: defaultQuotePolicy()
    readonly property bool quotable: tootVisibility === "public" || tootVisibility === "unlisted"

    // Advertencia de contenido (CW)
    property bool cwEnabled: false

    // Descripciones de las imágenes, por ruta (sobreviven a quitar otra)
    property var descriptions: ({})

    // Si se pasa, la página edita ese toot en lugar de crear uno nuevo
    property string editStatusId: ""
    property var editMediaIds: []
    readonly property bool editing: editStatusId !== ""
    property bool loadingSource: false

    property int maxChars: 500
    property int maxImages: 4

    // Rutas locales (en la caché de la app) de las imágenes adjuntas
    property var images: []

    // Texto plano del toot. El campo de texto guarda HTML (para colorear
    // menciones, hashtags y enlaces), así que todo lo demás usa este valor.
    property string plainText: ""
    property bool formatting: false

    // Sugerencias de cuentas o hashtags mientras se escribe @… o #…
    property var suggestions: []
    property string suggestQuery: ""
    property int tokenStart: -1
    property int tokenEnd: -1

    property bool publishing: false
    property bool staging: false
    property string progressText: ""

    header: PageHeader {
        id: pageHeader
        title: composePage.editing
               ? i18n.tr("Editar toot")
               : (composePage.replyToId !== ""
                  ? i18n.tr("Responder")
                  : i18n.tr("Nuevo toot"))
        trailingActionBar.actions: [
            Action {
                iconName: composePage.editing ? "ok" : "send"
                text: composePage.editing ? i18n.tr("Guardar") : i18n.tr("Publicar")
                // Se puede publicar solo texto, solo imágenes, o ambos
                enabled: (composePage.plainText.trim().length > 0
                          || composePage.images.length > 0
                          || composePage.editMediaIds.length > 0)
                         && !composePage.loadingSource
                         && composePage.usedChars <= composePage.maxChars
                         && !composePage.publishing
                         && !composePage.staging
                onTriggered: composePage.publish()
            },
            Action {
                iconName: "security-alert"
                text: i18n.tr("Advertencia de contenido")
                enabled: !composePage.publishing
                onTriggered: {
                    composePage.cwEnabled = !composePage.cwEnabled;
                    if (composePage.cwEnabled) cwField.forceActiveFocus();
                    else textArea.forceActiveFocus();
                }
            },
            Action {
                iconName: "insert-image"
                text: i18n.tr("Añadir imagen")
                // Al editar se conservan los adjuntos; no se añaden nuevos
                visible: !composePage.editing
                enabled: composePage.images.length < composePage.maxImages
                         && !composePage.publishing
                         && !composePage.staging
                onTriggered: composePage.openPicker()
            }
        ]
    }

    Component.onCompleted: {
        if (editing) {
            loadingSource = true;
            root.callPython("load_toot_source", [editStatusId]);
            return;
        }
        // Si es respuesta, prellenamos con la mención al usuario
        if (replyToUser !== "") {
            setPlain(replyToUser + " ", replyToUser.length + 1);
        }
        textArea.forceActiveFocus();
    }

    // Si el usuario sale sin publicar, borramos las copias temporales
    Component.onDestruction: {
        if (!composePage.publishing && composePage.images.length > 0) {
            root.callPython("discard_images", [composePage.images]);
        }
    }

    // Mastodon cuenta la advertencia junto con el texto
    readonly property int usedChars: plainText.length
                                     + (cwEnabled ? cwField.text.length : 0)

    function defaultVisibility() {
        var order = ["direct", "private", "unlisted", "public"];
        var src = (root.currentAccount && root.currentAccount.source) || {};
        var mine = order.indexOf(src.privacy) !== -1 ? src.privacy : "public";
        // Una respuesta nunca es más pública que el toot original
        if (order.indexOf(replyVisibility) !== -1
                && order.indexOf(replyVisibility) < order.indexOf(mine)) {
            return replyVisibility;
        }
        return mine;
    }

    function defaultQuotePolicy() {
        var src = (root.currentAccount && root.currentAccount.source) || {};
        var q = src.quote_policy;
        return (q === "public" || q === "followers" || q === "nobody") ? q : "public";
    }

    function visibilityLabel(v) {
        if (v === "unlisted") return i18n.tr("No listada");
        if (v === "private") return i18n.tr("Solo seguidores");
        if (v === "direct") return i18n.tr("Mención privada");
        return i18n.tr("Pública");
    }

    function visibilityIcon(v) {
        if (v === "unlisted") return "night-mode";
        if (v === "private") return "lock";
        if (v === "direct") return "message";
        return "language-chooser";
    }

    function quoteLabel(q) {
        if (q === "followers") return i18n.tr("Solo seguidores");
        if (q === "nobody") return i18n.tr("Solo yo");
        return i18n.tr("Cualquiera");
    }

    // Menú de visibilidad y citas (mismo menú que el ⋮ de los toots)
    function openVisibilityMenu(caller) {
        var e = [{ "header": true, "text": i18n.tr("Visibilidad") }];
        ["public", "unlisted", "private", "direct"].forEach(function (v) {
            e.push({ "icon": visibilityIcon(v), "text": visibilityLabel(v),
                     "checked": composePage.tootVisibility === v,
                     "action": function () { composePage.tootVisibility = v; } });
        });
        if (quotable) {
            e.push({ "header": true, "text": i18n.tr("Quién puede citar") });
            ["public", "followers", "nobody"].forEach(function (q) {
                e.push({ "icon": "", "text": quoteLabel(q),
                         "checked": composePage.quotePolicy === q,
                         "action": function () { composePage.quotePolicy = q; } });
            });
        }
        root.openTootMenu(caller, e);
    }

    function openAltDialog(path) {
        PopupUtils.open(altDialog, composePage, {
            "path": path,
            "initial": composePage.descriptions[path] || ""
        });
    }

    function setDescription(path, text) {
        var copia = {};
        for (var k in composePage.descriptions) copia[k] = composePage.descriptions[k];
        copia[path] = text.trim();
        composePage.descriptions = copia;   // reasignar para notificar el cambio
    }

    function openPicker() {
        composePage.waitingPicker = true;
        pageStack.push(Qt.resolvedUrl("ImagePickerPage.qml"));
    }

    // Solo esta página atiende al selector que ella misma abrió
    property bool waitingPicker: false

    function handleImagesChosen(urls) {
        var libres = composePage.maxImages - composePage.images.length;
        if (urls.length > libres) {
            root.errorOccurred(
                i18n.tr("Máximo %1 imágenes por toot").arg(composePage.maxImages));
            urls = urls.slice(0, libres);
        }
        if (urls.length > 0) {
            composePage.staging = true;
            root.callPython("stage_images", [urls]);
        }
    }

    function removeImage(index) {
        var copia = composePage.images.slice();
        var quitada = copia.splice(index, 1);
        composePage.images = copia;
        setDescription(quitada[0], "");
        root.callPython("discard_images", [quitada]);
    }

    // --- Resaltado de @menciones, #hashtags y enlaces -----------------------
    // Qt no tiene resaltado de sintaxis en QML, así que el campo trabaja en
    // texto enriquecido: tras cada cambio se lee el texto plano, se vuelve a
    // escribir con los trozos coloreados y se deja el cursor donde estaba.
    // (Probado en Qt 5.15: se conservan saltos de línea, espacios y cursor.)

    // (Una función y no una propiedad: Qt 5 convierte las expresiones
    // regulares guardadas en propiedades y se pierde su .source)
    function highlightRe() {
        return /(@[A-Za-z0-9_]+(?:@[A-Za-z0-9.\-]+[A-Za-z0-9])?|#+[^\s#@.,;:!?¿¡()\[\]{}"'<>]+|https?:\/\/[^\s<>"]+)/g;
    }

    function readPlain() {
        // Los saltos de línea del texto enriquecido son U+2028/U+2029
        var seps = new RegExp("[" + String.fromCharCode(0x2028, 0x2029) + "]", "g");
        return textArea.getText(0, textArea.length).replace(seps, "\n");
    }

    function escapeHtml(s) {
        return s.replace(/&/g, "&amp;").replace(/</g, "&lt;")
                .replace(/>/g, "&gt;").replace(/\n/g, "<br>");
    }

    function toRich(p) {
        var color = String(theme.palette.normal.activity);
        var re = highlightRe();
        var out = "", last = 0, m;
        while ((m = re.exec(p)) !== null) {
            out += escapeHtml(p.slice(last, m.index))
                 + '<span style="color:' + color + '">' + escapeHtml(m[0]) + '</span>';
            last = m.index + m[0].length;
        }
        return '<div style="white-space:pre-wrap">' + out + escapeHtml(p.slice(last)) + '</div>';
    }

    // Escribe texto plano en el campo (ya coloreado) y coloca el cursor
    function setPlain(p, cursor) {
        formatting = true;
        // Vacío de verdad para que se vea el texto de ayuda
        textArea.text = p === "" ? "" : toRich(p);
        plainText = p;
        textArea.cursorPosition = Math.max(0, Math.min(cursor, textArea.length));
        formatting = false;
    }

    function handleTextEdited() {
        if (formatting) return;
        // Mientras el teclado compone una palabra no tocamos el texto
        if (textArea.inputMethodComposing === true) return;
        var cursor = textArea.cursorPosition;
        var p = readPlain();
        setPlain(p, cursor);
        detectToken();
    }

    // ¿El cursor está al final de una @mención o un #hashtag a medio escribir?
    function detectToken() {
        var p = plainText;
        var end = textArea.cursorPosition;
        var start = end;
        while (start > 0 && !/\s/.test(p.charAt(start - 1))) start--;
        var token = p.slice(start, end);
        var kind = "";
        if (/^@[A-Za-z0-9_]+(@[A-Za-z0-9.\-]*)?$/.test(token)) kind = "accounts";
        else if (/^#+[^\s#]+$/.test(token)) kind = "hashtags";
        if (kind === "") {
            suggestTimer.stop();
            suggestions = [];
            suggestQuery = "";
            return;
        }
        tokenStart = start;
        tokenEnd = end;
        if (kind === "hashtags") {
            // "##ubports" se trata como "#ubports"
            while (token.charAt(1) === "#") { token = token.slice(1); tokenStart++; }
        }
        suggestQuery = token;
        suggestTimer.kind = kind;
        suggestTimer.restart();
    }

    function applySuggestion(value) {
        var p = plainText;
        var nuevo = p.slice(0, tokenStart) + value + " " + p.slice(tokenEnd);
        suggestions = [];
        suggestQuery = "";
        setPlain(nuevo, tokenStart + value.length + 1);
        textArea.forceActiveFocus();
    }

    // Espera a que el usuario deje de escribir antes de preguntar al servidor
    Timer {
        id: suggestTimer
        interval: 300
        property string kind: ""
        onTriggered: root.callPython("autocomplete", [composePage.suggestQuery, kind])
    }

    function publish() {
        composePage.publishing = true;
        composePage.progressText = "";
        if (composePage.editing) {
            root.callPython("edit_toot", [composePage.editStatusId,
                                          composePage.plainText,
                                          composePage.editMediaIds,
                                          composePage.cwEnabled ? cwField.text : ""]);
            return;
        }
        var descs = composePage.images.map(function (p) {
            return composePage.descriptions[p] || "";
        });
        root.callPython("post_toot", [
            composePage.plainText,
            composePage.tootVisibility,
            // "" en vez de null: PyOtherSide no sabe convertir null
            // ("Cannot convert: QVariant(std::nullptr_t)")
            composePage.replyToId,
            composePage.images,
            {
                "spoiler_text": composePage.cwEnabled ? cwField.text : "",
                "quote_policy": composePage.quotable ? composePage.quotePolicy : "",
                "descriptions": descs
            }
        ]);
    }

    Flickable {
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        contentHeight: content.height + units.gu(4)
        clip: true

        Column {
            id: content
            anchors {
                top: parent.top
                left: parent.left
                right: parent.right
                margins: units.gu(2)
            }
            spacing: units.gu(1)

            // Visibilidad y citas: un "chip" como en la app oficial.
            // Al editar no se muestra: Mastodon no deja cambiar la visibilidad.
            AbstractButton {
                id: visChip
                visible: !composePage.editing
                width: Math.min(parent.width, chipRow.width + units.gu(4))
                height: units.gu(5)
                enabled: !composePage.publishing
                onClicked: composePage.openVisibilityMenu(visChip)

                Rectangle {
                    anchors.fill: parent
                    radius: height / 2
                    color: visChip.pressed ? theme.palette.highlighted.base : "transparent"
                    border.width: units.dp(1)
                    border.color: theme.palette.normal.base
                }

                Row {
                    id: chipRow
                    anchors.centerIn: parent
                    spacing: units.gu(1)

                    Icon {
                        width: units.gu(2.2)
                        height: units.gu(2.2)
                        anchors.verticalCenter: parent.verticalCenter
                        name: composePage.visibilityIcon(composePage.tootVisibility)
                        color: theme.palette.normal.backgroundText
                    }

                    Label {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth,
                                        composePage.width - units.gu(14))
                        elide: Text.ElideRight
                        text: composePage.quotable
                              ? composePage.visibilityLabel(composePage.tootVisibility)
                                + " · "
                                + i18n.tr("Citas: %1").arg(
                                      composePage.quoteLabel(composePage.quotePolicy))
                              : composePage.visibilityLabel(composePage.tootVisibility)
                    }

                    Icon {
                        width: units.gu(1.6)
                        height: units.gu(1.6)
                        anchors.verticalCenter: parent.verticalCenter
                        name: "go-down"
                        color: theme.palette.normal.backgroundSecondaryText
                    }
                }
            }

            // Advertencia de contenido (CW)
            TextField {
                id: cwField
                width: parent.width
                visible: composePage.cwEnabled
                placeholderText: i18n.tr("Escribe la advertencia aquí")
            }

            TextArea {
                id: textArea
                width: parent.width
                height: units.gu(20)
                placeholderText: i18n.tr("¿Qué estás pensando?")
                autoSize: false
                textFormat: TextEdit.RichText
                onTextChanged: composePage.handleTextEdited()
                onCursorPositionChanged: {
                    if (!composePage.formatting) composePage.detectToken();
                }
            }

            // Sugerencias de @cuentas y #hashtags
            Rectangle {
                width: parent.width
                height: suggestCol.height
                visible: composePage.suggestions.length > 0
                radius: units.gu(1)
                color: theme.palette.normal.overlay
                border.width: units.dp(1)
                border.color: theme.palette.normal.base
                clip: true

                Column {
                    id: suggestCol
                    width: parent.width

                    Repeater {
                        model: composePage.suggestions.length

                        delegate: AbstractButton {
                            id: sug
                            property var item: composePage.suggestions[index] || ({})
                            width: suggestCol.width
                            height: units.gu(6)
                            onClicked: composePage.applySuggestion(sug.item.value)

                            Rectangle {
                                anchors.fill: parent
                                color: theme.palette.highlighted.overlay
                                visible: sug.pressed
                            }

                            UbuntuShape {
                                id: sugAvatar
                                visible: (sug.item.avatar || "") !== ""
                                anchors {
                                    left: parent.left
                                    leftMargin: units.gu(1.5)
                                    verticalCenter: parent.verticalCenter
                                }
                                width: units.gu(4)
                                height: units.gu(4)
                                radius: "small"
                                backgroundColor: theme.palette.normal.base
                                sourceFillMode: UbuntuShape.PreserveAspectCrop
                                source: Image {
                                    source: sug.item.avatar || ""
                                    asynchronous: true
                                    sourceSize.width: units.gu(4)
                                    sourceSize.height: units.gu(4)
                                }
                            }

                            Column {
                                anchors {
                                    left: sugAvatar.visible ? sugAvatar.right : parent.left
                                    leftMargin: units.gu(1.5)
                                    right: parent.right
                                    rightMargin: units.gu(1.5)
                                    verticalCenter: parent.verticalCenter
                                }
                                Label {
                                    width: parent.width
                                    text: sug.item.title || ""
                                    elide: Text.ElideRight
                                    color: theme.palette.normal.overlayText
                                }
                                Label {
                                    width: parent.width
                                    visible: text !== ""
                                    text: sug.item.subtitle || ""
                                    textSize: Label.Small
                                    elide: Text.ElideRight
                                    color: theme.palette.normal.overlaySecondaryText
                                }
                            }
                        }
                    }
                }
            }

            Label {
                // Caracteres restantes
                text: (composePage.maxChars - composePage.usedChars) + " " +
                      i18n.tr("caracteres restantes")
                textSize: Label.Small
                color: composePage.usedChars > composePage.maxChars
                       ? theme.palette.normal.negative
                       : theme.palette.normal.backgroundSecondaryText
            }

            // Miniaturas de las imágenes adjuntas
            Grid {
                id: thumbs
                width: parent.width
                columns: 2
                spacing: units.gu(1)
                visible: composePage.images.length > 0

                Repeater {
                    model: composePage.images

                    delegate: UbuntuShape {
                        id: thumb
                        property bool described: (composePage.descriptions[modelData] || "") !== ""
                        width: (thumbs.width - units.gu(1)) / 2
                        height: units.gu(16)
                        radius: "medium"
                        backgroundColor: theme.palette.normal.base
                        sourceFillMode: UbuntuShape.PreserveAspectCrop
                        source: Image {
                            source: "file://" + modelData
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            sourceSize.width: 512
                        }

                        // Botón para quitar la imagen
                        Rectangle {
                            visible: !composePage.publishing
                            anchors {
                                top: parent.top
                                right: parent.right
                                margins: units.gu(0.75)
                            }
                            // 5 gu: objetivo táctil cómodo sobre la miniatura
                            width: units.gu(5)
                            height: units.gu(5)
                            radius: width / 2
                            color: "#99000000"

                            Icon {
                                anchors.centerIn: parent
                                name: "close"
                                width: units.gu(2)
                                height: units.gu(2)
                                color: "white"
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: composePage.removeImage(index)
                            }
                        }

                        // Descripción (texto alternativo) de la imagen
                        AbstractButton {
                            visible: !composePage.publishing
                            anchors {
                                left: parent.left
                                bottom: parent.bottom
                                margins: units.gu(0.75)
                            }
                            width: Math.max(units.gu(7), altLabel.implicitWidth + units.gu(2.5))
                            height: units.gu(5)
                            onClicked: composePage.openAltDialog(modelData)

                            Rectangle {
                                anchors.fill: parent
                                radius: units.gu(0.75)
                                color: thumb.described ? theme.palette.normal.activity
                                                       : "#99000000"
                            }
                            Label {
                                id: altLabel
                                anchors.centerIn: parent
                                text: thumb.described ? "ALT ✓" : "+ ALT"
                                color: "white"
                                font.weight: Font.Bold
                                textSize: Label.Small
                            }
                        }
                    }
                }
            }

            // Botón grande de adjuntar (además de la acción del encabezado)
            Label {
                width: parent.width
                visible: composePage.editing && composePage.editMediaIds.length > 0
                wrapMode: Text.WordWrap
                textSize: Label.Small
                color: theme.palette.normal.backgroundSecondaryText
                text: i18n.tr("Las imágenes del toot se conservan.")
            }

            Button {
                width: parent.width
                visible: composePage.images.length < composePage.maxImages
                         && !composePage.publishing && !composePage.editing
                enabled: !composePage.staging
                text: composePage.images.length === 0
                      ? i18n.tr("Añadir imagen")
                      : i18n.tr("Añadir otra imagen (%1/%2)")
                            .arg(composePage.images.length)
                            .arg(composePage.maxImages)
                iconName: "insert-image"
                onClicked: composePage.openPicker()
            }

            Row {
                spacing: units.gu(1)
                anchors.horizontalCenter: parent.horizontalCenter
                visible: composePage.publishing || composePage.staging
                         || composePage.loadingSource

                ActivityIndicator {
                    running: parent.visible
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: composePage.progressText
                    visible: text.length > 0
                    textSize: Label.Small
                }
            }
        }
    }

    // Diálogo para escribir la descripción de una imagen
    Component {
        id: altDialog
        Dialog {
            id: altDlg
            property string path: ""
            property string initial: ""
            title: i18n.tr("Descripción de la imagen")
            text: i18n.tr("Describe la imagen para quien no puede verla.")

            TextArea {
                id: altText
                autoSize: true
                maximumLineCount: 6
                text: altDlg.initial
                Component.onCompleted: {
                    cursorPosition = text.length;
                    forceActiveFocus();
                }
            }
            Label {
                text: (1500 - altText.text.length) + " " + i18n.tr("caracteres restantes")
                textSize: Label.Small
                color: altText.text.length > 1500 ? theme.palette.normal.negative
                                                  : theme.palette.normal.backgroundSecondaryText
            }
            Button {
                text: i18n.tr("Guardar")
                color: theme.palette.normal.positive
                enabled: altText.text.length <= 1500
                onClicked: {
                    composePage.setDescription(altDlg.path, altText.text);
                    PopupUtils.close(altDlg);
                }
            }
            Button {
                text: i18n.tr("Cancelar")
                onClicked: PopupUtils.close(altDlg)
            }
        }
    }

    // Escucha las respuestas de Python
    Connections {
        target: root

        onImagesPicked: {
            if (!composePage.waitingPicker) return;
            composePage.waitingPicker = false;
            composePage.handleImagesChosen(urls);
        }

        onImagesStaged: {
            composePage.staging = false;
            composePage.images = composePage.images.concat(paths)
                                     .slice(0, composePage.maxImages);
        }

        onUploadProgress: {
            composePage.progressText =
                i18n.tr("Subiendo imagen %1 de %2…").arg(current).arg(total);
        }

        onTootSourceLoaded: {
            if (statusId !== composePage.editStatusId) return;
            composePage.loadingSource = false;
            if (spoiler !== "") {
                composePage.cwEnabled = true;
                cwField.text = spoiler;
            }
            composePage.setPlain(text, text.length);
            textArea.forceActiveFocus();
        }

        onTootEdited: {
            if (!composePage.editing) return;
            composePage.publishing = false;
            pageStack.pop();
        }

        onAutocompleteReady: {
            // Solo vale la respuesta a lo último que se escribió
            if (query !== composePage.suggestQuery) return;
            composePage.suggestions = items;
        }

        onTootPosted: {
            composePage.publishing = false;
            composePage.images = [];   // Python ya borró las copias
            pageStack.pop();  // Vuelve al timeline (que ya insertó el toot)
        }

        // Si no hay red, el toot queda en cola: cerramos igual y el aviso
        // lo da la barra de estado offline.
        onActionQueued: {
            if (action !== "post") return;
            composePage.publishing = false;
            composePage.images = [];
            pageStack.pop();
        }

        onErrorOccurred: {
            composePage.publishing = false;
            composePage.loadingSource = false;
            composePage.staging = false;
            composePage.progressText = "";
        }
    }
}
