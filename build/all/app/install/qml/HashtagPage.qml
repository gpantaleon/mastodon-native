/*
 * Página que muestra los toots de un hashtag.
 * Abierta al tocar un hashtag en la búsqueda.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: hashtagPage

    property string hashtag: ""

    header: PageHeader {
        id: pageHeader
        title: "#" + hashtagPage.hashtag
    }

    TimelineView {
        id: hashtagTimeline
        mode: "hashtag"
        hashtagName: hashtagPage.hashtag
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
    }
}
