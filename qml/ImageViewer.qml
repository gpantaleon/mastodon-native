/*
 * Full-screen image viewer.
 * Shows an attached image enlarged, with pinch-to-zoom.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: imageViewer

    property string imageUrl: ""

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Imagen")
    }

    // Dark background so the image stands out
    Rectangle {
        anchors.fill: parent
        color: "#000000"
    }

    Flickable {
        id: flick
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        contentWidth: imageContainer.width
        contentHeight: imageContainer.height
        clip: true

        Item {
            id: imageContainer
            width: Math.max(flick.width, fullImage.width * fullImage.scale)
            height: Math.max(flick.height, fullImage.height * fullImage.scale)

            Image {
                id: fullImage
                anchors.centerIn: parent
                source: imageViewer.imageUrl
                fillMode: Image.PreserveAspectFit
                width: flick.width
                height: flick.height
                asynchronous: true

                // Pinch-to-zoom
                PinchArea {
                    anchors.fill: parent
                    pinch.target: fullImage
                    pinch.minimumScale: 1.0
                    pinch.maximumScale: 4.0
                }
            }
        }

        ActivityIndicator {
            anchors.centerIn: parent
            running: fullImage.status === Image.Loading
        }
    }
}
