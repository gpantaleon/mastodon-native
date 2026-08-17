/*
 * Reproductor de video a pantalla completa, nativo con QtMultimedia.
 * Usa el tipo Video (MediaPlayer + VideoOutput combinados).
 * Controles: tocar para play/pausa, barra de progreso.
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

    // Fondo negro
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
        // Los gifv de Mastodon van en bucle; para videos normales, una vez.
        loops: MediaPlayer.Infinite
        fillMode: VideoOutput.PreserveAspectFit

        // Tocar el video alterna play/pausa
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

        // Indicador de carga
        ActivityIndicator {
            anchors.centerIn: parent
            running: videoPlayer.status === MediaPlayer.Loading
                     || videoPlayer.status === MediaPlayer.Buffering
        }

        // Icono grande de play cuando está en pausa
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

    // --- Controles de reproducción ----------------------------------------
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

            // Botón play/pausa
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

            // Barra de progreso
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

    // Detiene la reproducción al salir de la página
    Component.onDestruction: videoPlayer.stop()
}
