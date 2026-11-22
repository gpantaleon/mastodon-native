/*
 * Página para compartir el enlace de un toot con otra app.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: sharePage

    property string link: ""
    property string text: ""

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Compartir")
    }

    Loader {
        id: shareLoader
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        source: "SharePickerLomiri.qml"
        onStatusChanged: {
            if (status === Loader.Error
                    && String(source).indexOf("Lomiri") !== -1) {
                source = "SharePickerUbuntu.qml";
            }
        }
        onLoaded: {
            item.link = sharePage.link;
            item.text = sharePage.text;
        }
    }

    Connections {
        target: shareLoader.item
        onDone: pageStack.pop()
    }

    Label {
        anchors.centerIn: parent
        visible: shareLoader.status === Loader.Error
        width: parent.width - units.gu(4)
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
        text: i18n.tr("No se pudo abrir el menú para compartir.")
    }
}
