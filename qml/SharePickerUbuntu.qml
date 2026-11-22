/*
 * Compartir un enlace con otra app (Mensajes, Telegram, correo…) mediante
 * Content Hub (variante Ubuntu.Content). SharePage carga la variante Lomiri y,
 * si el import falla, la Ubuntu.
 */
import QtQuick 2.7
import Ubuntu.Content 1.3

Item {
    id: shareRoot

    property string link: ""
    property string text: ""

    signal done()

    ContentPeerPicker {
        anchors.fill: parent
        showTitle: false
        contentType: ContentType.Links
        handler: ContentHandler.Share

        onPeerSelected: {
            var transfer = peer.request();
            transfer.items = [itemTemplate.createObject(shareRoot, {
                "url": shareRoot.link,
                "text": shareRoot.text
            })];
            transfer.state = ContentTransfer.Charged;
            shareRoot.done();
        }

        onCancelPressed: shareRoot.done()
    }

    Component {
        id: itemTemplate
        ContentItem {}
    }
}
