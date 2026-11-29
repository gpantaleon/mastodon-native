/*
 * Full-screen video player, native with QtMultimedia.
 * Uses the Video type (MediaPlayer + VideoOutput combined).
 * Controls: tap to play/pause, progress bar.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import QtMultimedia 5.6

Page {
    id: videoViewer

    property string videoUrl: ""

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Video")
    }

    // Black background
    Rectangle {
        anchors.fill: parent
        color: "#000000"
    }

    Video {
        id: videoPlayer
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: controls.top
        }
        source: videoViewer.videoUrl
        autoPlay: true
        // Mastodon gifv files loop; regular videos play once.
        loops: MediaPlayer.Infinite
        fillMode: VideoOutput.PreserveAspectFit

        // Tapping the video toggles play/pause
        MouseArea {
            anchors.fill: parent
            onClicked: {
                if (videoPlayer.playbackState === MediaPlayer.PlayingState) {
                    videoPlayer.pause();
                } else {
                    videoPlayer.play();
                }
            }
        }

        // Loading indicator
        ActivityIndicator {
            anchors.centerIn: parent
            running: videoPlayer.status === MediaPlayer.Loading
                     || videoPlayer.status === MediaPlayer.Buffering
        }

        // Large play icon when paused
        Rectangle {
            visible: videoPlayer.playbackState === MediaPlayer.PausedState
            anchors.centerIn: parent
            width: units.gu(8)
            height: units.gu(8)
            radius: width / 2
            color: "#99000000"
            Icon {
                anchors.centerIn: parent
                name: "media-playback-start"
                width: units.gu(4.5)
                height: units.gu(4.5)
                color: "white"
            }
        }
    }

    // --- Playback controls -----------------------------------------------
    Rectangle {
        id: controls
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        height: units.gu(7)
        color: "#CC000000"

        Row {
            anchors {
                fill: parent
                margins: units.gu(1.5)
            }
            spacing: units.gu(1.5)

            // Play/pause button
            AbstractButton {
                width: units.gu(4)
                height: units.gu(4)
                anchors.verticalCenter: parent.verticalCenter
                Icon {
                    anchors.centerIn: parent
                    name: videoPlayer.playbackState === MediaPlayer.PlayingState
                          ? "media-playback-pause"
                          : "media-playback-start"
                    width: units.gu(3)
                    height: units.gu(3)
                    color: "white"
                }
                onClicked: {
                    if (videoPlayer.playbackState === MediaPlayer.PlayingState) {
                        videoPlayer.pause();
                    } else {
                        videoPlayer.play();
                    }
                }
            }

            // Progress bar
            Item {
                width: parent.width - units.gu(6)
                height: parent.height
                anchors.verticalCenter: parent.verticalCenter

                Rectangle {
                    id: progressTrack
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    height: units.gu(0.5)
                    radius: height / 2
                    color: "#55FFFFFF"

                    Rectangle {
                        height: parent.height
                        radius: height / 2
                        color: "white"
                        width: videoPlayer.duration > 0
                               ? parent.width * (videoPlayer.position / videoPlayer.duration)
                               : 0
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        if (videoPlayer.duration > 0) {
                            var ratio = mouse.x / width;
                            videoPlayer.seek(ratio * videoPlayer.duration);
                        }
                    }
                }
            }
        }
    }

    // Stop playback when leaving the page
    Component.onDestruction: videoPlayer.stop()
}
