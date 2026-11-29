/*
 * Page for picking images from other apps (Gallery, Files…)
 * via Content Hub. Emits imagesPicked(urls) and closes itself.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: pickerPage

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Elegir imagen")
    }

    // Try Lomiri.Content (24.04) first and, if that module doesn't exist
    // on the device, fall back to Ubuntu.Content (20.04).
    Loader {
        id: pickerLoader
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        source: "ContentPickerLomiri.qml"
        onStatusChanged: {
            if (status === Loader.Error
                    && String(source).indexOf("Lomiri") !== -1) {
                source = "ContentPickerUbuntu.qml";
            }
        }
    }

    Connections {
        target: pickerLoader.item
        onPicked: {
            // Notify via a global signal (ComposePage listens to it) instead of
            // relying on the return value of pageStack.push(), which isn't
            // guaranteed across all versions of Ubuntu.Components.
            pageStack.pop();
            root.imagesPicked(urls);
        }
        onCanceled: pageStack.pop()
    }

    Label {
        anchors.centerIn: parent
        visible: pickerLoader.status === Loader.Error
        width: parent.width - units.gu(4)
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
        text: i18n.tr("No se pudo abrir el selector de imágenes.")
    }
}
