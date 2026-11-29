/*
 * Toot compose page.
 * Used for both new toots and replies (if replyToId is passed).
 * Lets you attach up to 4 images picked via Content Hub, each with
 * its description (alt text), choose the visibility and who can
 * quote, and add a content warning (CW).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3

Page {
    id: composePage

    // If set, this is a reply to another toot
    property string replyToId: ""
    property string replyToUser: ""
    // Visibility of the toot being replied to (the reply inherits it)
    property string replyVisibility: ""

    // Visibility: public | unlisted | private | direct. Defaults to
    // the one configured in the user's Mastodon account.
    property string tootVisibility: defaultVisibility()
    // Who can quote: public | followers | nobody (Mastodon 4.5+)
    property string quotePolicy: defaultQuotePolicy()
    readonly property bool quotable: tootVisibility === "public" || tootVisibility === "unlisted"

    // Content warning (CW)
    property bool cwEnabled: false

    // Image descriptions, keyed by path (survive removing another image)
    property var descriptions: ({})

    // If set, the page edits that toot instead of creating a new one
    property string editStatusId: ""
    property var editMediaIds: []
    readonly property bool editing: editStatusId !== ""
    property bool loadingSource: false

    property int maxChars: 500
    property int maxImages: 4

    // Local paths (in the app cache) of the attached images
    property var images: []

    // Plain text of the toot. The text field holds HTML (to color
    // mentions, hashtags and links), so everything else uses this value.
    property string plainText: ""
    property bool formatting: false

    // Account or hashtag suggestions while typing @… or #…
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
                // You can post text only, images only, or both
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
                // When editing, attachments are kept; no new ones are added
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
        // If it's a reply, prefill with a mention of the user
        if (replyToUser !== "") {
            setPlain(replyToUser + " ", replyToUser.length + 1);
        }
        textArea.forceActiveFocus();
    }

    // If the user leaves without posting, delete the temporary copies
    Component.onDestruction: {
        if (!composePage.publishing && composePage.images.length > 0) {
            root.callPython("discard_images", [composePage.images]);
        }
    }

    // Mastodon counts the warning together with the text
    readonly property int usedChars: plainText.length
                                     + (cwEnabled ? cwField.text.length : 0)

    function defaultVisibility() {
        var order = ["direct", "private", "unlisted", "public"];
        var src = (root.currentAccount && root.currentAccount.source) || {};
        var mine = order.indexOf(src.privacy) !== -1 ? src.privacy : "public";
        // A reply is never more public than the original toot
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

    // Visibility and quote menu (same menu as the toots' ⋮)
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
        composePage.descriptions = copia;   // reassign to notify the change
    }

    function openPicker() {
        composePage.waitingPicker = true;
        pageStack.push(Qt.resolvedUrl("ImagePickerPage.qml"));
    }

    // Only this page handles the picker it opened itself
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

    // --- Highlighting of @mentions, #hashtags and links -------------------
    // Qt has no syntax highlighting in QML, so the field works in
    // rich text: after each change the plain text is read, rewritten
    // with the colored pieces, and the cursor is left where it was.
    // (Tested on Qt 5.15: line breaks, spaces and cursor are preserved.)

    // (A function rather than a property: Qt 5 converts regular
    // expressions stored in properties and their .source is lost)
    function highlightRe() {
        return /(@[A-Za-z0-9_]+(?:@[A-Za-z0-9.\-]+[A-Za-z0-9])?|#+[^\s#@.,;:!?¿¡()\[\]{}"'<>]+|https?:\/\/[^\s<>"]+)/g;
    }

    function readPlain() {
        // Line breaks in rich text are U+2028/U+2029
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

    // Writes plain text into the field (colored) and places the cursor
    function setPlain(p, cursor) {
        formatting = true;
        // Truly empty so the placeholder text shows
        textArea.text = p === "" ? "" : toRich(p);
        plainText = p;
        textArea.cursorPosition = Math.max(0, Math.min(cursor, textArea.length));
        formatting = false;
    }

    function handleTextEdited() {
        if (formatting) return;
        // While the keyboard is composing a word, don't touch the text
        if (textArea.inputMethodComposing === true) return;
        var cursor = textArea.cursorPosition;
        var p = readPlain();
        setPlain(p, cursor);
        detectToken();
    }

    // Is the cursor at the end of a partially typed @mention or #hashtag?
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
            // "##ubports" is treated as "#ubports"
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

    // Waits for the user to stop typing before querying the server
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
            // "" instead of null: PyOtherSide can't convert null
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

            // Visibility and quotes: a "chip" like in the official app.
            // Hidden when editing: Mastodon doesn't allow changing visibility.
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

            // Content warning (CW)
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

            // Suggestions for @accounts and #hashtags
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
                // Remaining characters
                text: (composePage.maxChars - composePage.usedChars) + " " +
                      i18n.tr("caracteres restantes")
                textSize: Label.Small
                color: composePage.usedChars > composePage.maxChars
                       ? theme.palette.normal.negative
                       : theme.palette.normal.backgroundSecondaryText
            }

            // Thumbnails of the attached images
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

                        // Button to remove the image
                        Rectangle {
                            visible: !composePage.publishing
                            anchors {
                                top: parent.top
                                right: parent.right
                                margins: units.gu(0.75)
                            }
                            // 5 gu: comfortable touch target over the thumbnail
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

                        // Image description (alt text)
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

            // Large attach button (in addition to the header action)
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

    // Dialog for writing an image description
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

    // Listens for responses from Python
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
            // Only the response to the latest input counts
            if (query !== composePage.suggestQuery) return;
            composePage.suggestions = items;
        }

        onTootPosted: {
            composePage.publishing = false;
            composePage.images = [];   // Python already deleted the copies
            pageStack.pop();  // Back to the timeline (which already inserted the toot)
        }

        // Without network, the toot is queued: close anyway; the notice
        // comes from the offline status bar.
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
