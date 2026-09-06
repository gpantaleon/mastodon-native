/*
 * Página de redacción de toots.
 * Sirve tanto para toots nuevos como para respuestas (si replyToId se pasa).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: composePage

    // Si se pasan, esta es una respuesta a otro toot
    property string replyToId: ""
    property string replyToUser: ""

    property int maxChars: 500

    header: PageHeader {
        id: pageHeader
        title: composePage.replyToId !== ""
               ? i18n.tr("Responder")
               : i18n.tr("Nuevo toot")
        trailingActionBar.actions: [
            Action {
                iconName: "send"
                text: i18n.tr("Publicar")
                enabled: textArea.text.trim().length > 0
                         && textArea.text.length <= composePage.maxChars
                         && !publishing
                onTriggered: composePage.publish()
            }
        ]
    }

    property bool publishing: false

    Component.onCompleted: {
        // Si es respuesta, prellenamos con la mención al usuario
        if (replyToUser !== "") {
            textArea.text = replyToUser + " ";
        }
        textArea.forceActiveFocus();
    }

    function publish() {
        composePage.publishing = true;
        var visibility = "public";
        if (composePage.replyToId !== "") {
            root.callPython("post_toot",
                [textArea.text, visibility, composePage.replyToId]);
        } else {
            root.callPython("post_toot", [textArea.text, visibility]);
        }
    }

    Column {
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            margins: units.gu(2)
        }
        spacing: units.gu(1)

        TextArea {
            id: textArea
            width: parent.width
            height: units.gu(20)
            placeholderText: i18n.tr("¿Qué estás pensando?")
            autoSize: false
        }

        Row {
            width: parent.width

            Label {
                // Caracteres restantes
                text: (composePage.maxChars - textArea.text.length) + " " +
                      i18n.tr("caracteres restantes")
                textSize: Label.Small
                color: textArea.text.length > composePage.maxChars
                       ? theme.palette.normal.negative
                       : theme.palette.normal.backgroundSecondaryText
            }
        }

        ActivityIndicator {
            running: composePage.publishing
            anchors.horizontalCenter: parent.horizontalCenter
        }
    }

    // Escucha la confirmación de publicación para cerrar la página
    Connections {
        target: root

        onTootPosted: {
            composePage.publishing = false;
            pageStack.pop();  // Vuelve al timeline (que ya insertó el toot)
        }

        // Si no hay red, el toot queda en cola: cerramos igual y el aviso
        // lo da la barra de estado offline.
        onActionQueued: {
            if (action !== "post") return;
            composePage.publishing = false;
            pageStack.pop();
        }

        onErrorOccurred: {
            composePage.publishing = false;
        }
    }
}
