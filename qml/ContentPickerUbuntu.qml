/*
 * Image picker using Content Hub (Ubuntu.Content variant).
 * Ubuntu Touch 24.04 uses Lomiri.Content; older versions use Ubuntu.Content.
 * ImagePickerPage loads this variant and, if the import fails, the other one.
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
            // Allow picking several photos at once (max 4 per toot)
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
