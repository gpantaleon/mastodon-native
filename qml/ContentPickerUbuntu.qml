/*
 * Selector de imágenes con Content Hub (variante Ubuntu.Content).
 * Ubuntu Touch 24.04 usa Lomiri.Content; versiones anteriores Ubuntu.Content.
 * ImagePickerPage carga esta variante y, si el import falla, la otra.
 */
import QtQuick 2.7
import Ubuntu.Content 1.3

Item {
    id: pickerRoot

    signal picked(var urls)
    signal canceled()

    property var activeTransfer: null

    ContentPeerPicker {
        anchors.fill: parent
        showTitle: false
        contentType: ContentType.Pictures
        handler: ContentHandler.Source

        onPeerSelected: {
            // Permitimos elegir varias fotos de una vez (máximo 4 por toot)
            peer.selectionType = ContentTransfer.Multiple;
            pickerRoot.activeTransfer = peer.request();
        }

        onCancelPressed: pickerRoot.canceled()
    }

    Connections {
        target: pickerRoot.activeTransfer
        onStateChanged: {
            var t = pickerRoot.activeTransfer;
            if (t.state === ContentTransfer.Charged) {
                var urls = [];
                for (var i = 0; i < t.items.length; i++) {
                    urls.push(String(t.items[i].url));
                }
                pickerRoot.picked(urls);
            } else if (t.state === ContentTransfer.Aborted) {
                pickerRoot.canceled();
            }
        }
    }
}
