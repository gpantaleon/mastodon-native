/*
 * Página que muestra los toots de un hashtag.
 * Abierta al tocar un hashtag en la búsqueda o dentro de un toot.
 * Incluye botón para seguir / dejar de seguir el hashtag.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: hashtagPage

    property string hashtag: ""

    // Estado de seguimiento del hashtag
    property bool following: false
    property bool tagLoaded: false
    property bool followBusy: false

    header: PageHeader {
        id: pageHeader
        title: "#" + hashtagPage.hashtag
    }

    Component.onCompleted: {
        root.callPython("load_tag_info", [hashtagPage.hashtag]);
    }

    // Barra con el botón de seguir el hashtag
    Rectangle {
        id: followBar
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
        }
        height: hashtagPage.tagLoaded ? units.gu(7) : 0
        visible: hashtagPage.tagLoaded
        color: theme.palette.normal.background

        Row {
            anchors {
                verticalCenter: parent.verticalCenter
                left: parent.left
                right: parent.right
                margins: units.gu(2)
            }
            spacing: units.gu(1)

            Button {
                text: hashtagPage.following
                      ? i18n.tr("Dejar de seguir")
                      : i18n.tr("Seguir")
                color: hashtagPage.following
                       ? theme.palette.normal.base
                       : theme.palette.normal.positive
                enabled: !hashtagPage.followBusy
                onClicked: {
                    hashtagPage.followBusy = true;
                    root.callPython("toggle_follow_tag",
                        [hashtagPage.hashtag, hashtagPage.following]);
                }
            }

            ActivityIndicator {
                running: hashtagPage.followBusy
                anchors.verticalCenter: parent.verticalCenter
            }
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: units.dp(1)
            color: theme.palette.normal.base
        }
    }

    TimelineView {
        id: hashtagTimeline
        mode: "hashtag"
        hashtagName: hashtagPage.hashtag
        anchors {
            top: followBar.visible ? followBar.bottom : pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
    }

    Connections {
        target: root

        onTagInfoReady: {
            // Solo nos interesa el tag de ESTA página
            if (tag.name && tag.name.toLowerCase()
                !== hashtagPage.hashtag.toLowerCase()) return;
            hashtagPage.following = tag.following || false;
            hashtagPage.tagLoaded = true;
            hashtagPage.followBusy = false;
        }

        onErrorOccurred: {
            hashtagPage.followBusy = false;
        }
    }
}
