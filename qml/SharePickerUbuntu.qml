/*
 * Share a link with another app (Messages, Telegram, email…) via
 * Content Hub (Ubuntu.Content variant). SharePage loads the Lomiri variant and,
 * if the import fails, the Ubuntu one.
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
