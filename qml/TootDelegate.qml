/*
 * Representación visual de un toot individual en el timeline.
 * Componentes 100% nativos de Lomiri — sin WebView.
 * Los iconos de boost y favorito son interactivos.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Item {
    id: tootItem

    property string statusId: ""
    property string accountId: ""
    property string displayName: ""
    property string username: ""
    property string avatarUrl: ""
    property string contentText: ""
    property string contentHtml: ""
    property string createdAt: ""
    property int reblogsCount: 0
    property int favouritesCount: 0
    property bool favourited: false
    property bool reblogged: false
    property string mediaUrls: ""
    property int mediaCount: 0
    property string mediaTypes: ""
    property string mediaVideos: ""

    // Señales que la página escucha para llamar a Python
    signal favouriteToggled(string statusId, bool current)
    signal reblogToggled(string statusId, bool current)
    signal replyRequested(string statusId, string username)
    signal imageTapped(string imageUrl)
    signal videoTapped(string videoUrl)
    signal linkClicked(string url)
    signal authorTapped(string accountId)

    height: layout.height + units.gu(4)

    Column {
        id: layout
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: units.gu(2)
        }
        spacing: units.gu(1)

        // Cabecera: avatar + nombre + usuario (clicable -> perfil del autor)
        Item {
            width: parent.width
            height: headerRow.height

            Row {
                id: headerRow
                spacing: units.gu(1.5)
                width: parent.width

                UbuntuShape {
                    id: avatarShape
                    width: units.gu(5)
                    height: units.gu(5)
                    radius: "medium"
                    backgroundColor: theme.palette.normal.base
                    source: Image {
                        id: avatarImage
                        source: tootItem.avatarUrl
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                    }
                    sourceFillMode: UbuntuShape.PreserveAspectCrop
                    visible: true
                }

                Column {
                    width: parent.width - avatarShape.width - units.gu(1.5)
                    anchors.verticalCenter: avatarShape.verticalCenter

                    Label {
                        text: tootItem.displayName
                        font.weight: Font.DemiBold
                        textSize: Label.Medium
                        elide: Text.ElideRight
                        width: parent.width
                    }

                    Label {
                        text: tootItem.username
                        textSize: Label.Small
                        color: theme.palette.normal.backgroundSecondaryText
                        elide: Text.ElideRight
                        width: parent.width
                    }
                }
            }

            // Tocar el avatar o el nombre abre el perfil del autor
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (tootItem.accountId !== "") {
                        tootItem.authorTapped(tootItem.accountId);
                    }
                }
            }
        }

        // Contenido del toot (RichText con enlaces, hashtags y menciones)
        Label {
            id: contentLabel
            width: parent.width
            text: tootItem.contentHtml !== ""
                  ? processContent(tootItem.contentHtml)
                  : tootItem.contentText
            textFormat: Text.RichText
            wrapMode: Text.WordWrap
            textSize: Label.Medium
            visible: text.length > 0
            linkColor: theme.palette.normal.activity

            onLinkActivated: tootItem.linkClicked(link)
        }

        // Imágenes y videos adjuntos
        Grid {
            id: mediaGrid
            width: parent.width
            visible: tootItem.mediaCount > 0
            columns: tootItem.mediaCount === 1 ? 1 : 2
            spacing: units.gu(0.5)

            Repeater {
                model: tootItem.mediaUrls === ""
                       ? []
                       : tootItem.mediaUrls.split("|")

                delegate: UbuntuShape {
                    id: mediaShape
                    // Tipo y URL de video de este adjunto (arrays sincronizados)
                    property var typesArr: tootItem.mediaTypes.split("|")
                    property var videosArr: tootItem.mediaVideos.split("|")
                    property string mediaType: index < typesArr.length ? typesArr[index] : "image"
                    property string videoUrl: index < videosArr.length ? videosArr[index] : ""
                    property bool isVideo: mediaType === "video" || mediaType === "gifv"

                    width: tootItem.mediaCount === 1
                           ? mediaGrid.width
                           : (mediaGrid.width - units.gu(0.5)) / 2
                    height: tootItem.mediaCount === 1
                            ? units.gu(30)
                            : units.gu(18)
                    radius: "medium"
                    backgroundColor: theme.palette.normal.base
                    sourceFillMode: UbuntuShape.PreserveAspectCrop
                    source: Image {
                        source: modelData
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                    }

                    // Botón de play superpuesto (solo para videos/gifv)
                    Rectangle {
                        visible: mediaShape.isVideo
                        anchors.centerIn: parent
                        width: units.gu(6)
                        height: units.gu(6)
                        radius: width / 2
                        color: "#99000000"   // negro semi-transparente
                        Icon {
                            anchors.centerIn: parent
                            name: "media-playback-start"
                            width: units.gu(3.5)
                            height: units.gu(3.5)
                            color: "white"
                        }
                    }

                    // Etiqueta GIF (esquina inferior izquierda) para gifv
                    Rectangle {
                        visible: mediaShape.mediaType === "gifv"
                        anchors {
                            left: parent.left
                            bottom: parent.bottom
                            margins: units.gu(1)
                        }
                        width: gifLabel.paintedWidth + units.gu(1)
                        height: gifLabel.paintedHeight + units.gu(0.5)
                        radius: units.gu(0.3)
                        color: "#99000000"
                        Label {
                            id: gifLabel
                            anchors.centerIn: parent
                            text: "GIF"
                            color: "white"
                            textSize: Label.XSmall
                            font.weight: Font.DemiBold
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            if (mediaShape.isVideo && mediaShape.videoUrl !== "") {
                                tootItem.videoTapped(mediaShape.videoUrl);
                            } else {
                                tootItem.imageTapped(modelData);
                            }
                        }
                    }
                }
            }
        }

        // Fecha
        Label {
            text: tootItem.createdAt
            textSize: Label.Small
            color: theme.palette.normal.backgroundSecondaryText
        }

        // Barra de acciones: responder | boost | favorito
        Row {
            spacing: units.gu(4)
            topPadding: units.gu(0.5)

            // Responder
            AbstractButton {
                width: units.gu(6)
                height: units.gu(4)
                Icon {
                    name: "mail-reply"
                    width: units.gu(2.5)
                    height: units.gu(2.5)
                    anchors.verticalCenter: parent.verticalCenter
                    color: theme.palette.normal.backgroundSecondaryText
                }
                onClicked: tootItem.replyRequested(tootItem.statusId, tootItem.username)
            }

            // Boost
            AbstractButton {
                width: units.gu(7)
                height: units.gu(4)
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: units.gu(0.5)
                    Icon {
                        name: "media-playlist-repeat"
                        width: units.gu(2.5)
                        height: units.gu(2.5)
                        anchors.verticalCenter: parent.verticalCenter
                        color: tootItem.reblogged
                               ? UbuntuColors.green
                               : theme.palette.normal.backgroundSecondaryText
                    }
                    Label {
                        text: tootItem.reblogsCount
                        textSize: Label.Small
                        anchors.verticalCenter: parent.verticalCenter
                        color: tootItem.reblogged
                               ? UbuntuColors.green
                               : theme.palette.normal.backgroundSecondaryText
                    }
                }
                onClicked: tootItem.reblogToggled(tootItem.statusId, tootItem.reblogged)
            }

            // Favorito
            AbstractButton {
                width: units.gu(7)
                height: units.gu(4)
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: units.gu(0.5)
                    Icon {
                        name: tootItem.favourited ? "starred" : "non-starred"
                        width: units.gu(2.5)
                        height: units.gu(2.5)
                        anchors.verticalCenter: parent.verticalCenter
                        color: tootItem.favourited
                               ? UbuntuColors.orange
                               : theme.palette.normal.backgroundSecondaryText
                    }
                    Label {
                        text: tootItem.favouritesCount
                        textSize: Label.Small
                        anchors.verticalCenter: parent.verticalCenter
                        color: tootItem.favourited
                               ? UbuntuColors.orange
                               : theme.palette.normal.backgroundSecondaryText
                    }
                }
                onClicked: tootItem.favouriteToggled(tootItem.statusId, tootItem.favourited)
            }
        }
    }

    // Separador inferior
    Rectangle {
        anchors.bottom: parent.bottom
        width: parent.width
        height: units.dp(1)
        color: theme.palette.normal.base
    }

    // Convierte el HTML de Mastodon en RichText con enlaces navegables.
    // Cada tipo de enlace recibe un esquema propio que linkClicked interpreta:
    //   - hashtag://NOMBRE   -> abrir timeline del hashtag
    //   - mention://URL      -> abrir perfil (resolviendo la URL)
    //   - http(s)://...      -> abrir en el navegador
    function processContent(html) {
        if (!html) return "";
        var out = html;

        // 1. Hashtags: <a href="..." class="mention hashtag">#<span>TAG</span></a>
        //    Capturamos el nombre del tag (dentro del span) y lo convertimos.
        out = out.replace(
            /<a[^>]*class="[^"]*hashtag[^"]*"[^>]*>#?<span>([^<]+)<\/span><\/a>/gi,
            function (match, tag) {
                return '<a href="hashtag://' + tag + '">#' + tag + '</a>';
            }
        );

        // 2. Menciones: <a href="URL" class="...mention...">@<span>USER</span></a>
        out = out.replace(
            /<a href="([^"]+)"[^>]*class="[^"]*mention[^"]*"[^>]*>@?<span>([^<]+)<\/span><\/a>/gi,
            function (match, url, user) {
                return '<a href="mention://' + encodeURIComponent(url) + '">@' + user + '</a>';
            }
        );

        // 3. Enlaces normales restantes: dejamos el href tal cual (http/https).
        //    Mastodon los envuelve con spans "invisible"/"ellipsis"; los limpiamos
        //    para mostrar una URL legible.
        out = out.replace(/<span class="invisible">[^<]*<\/span>/gi, "");
        out = out.replace(/<span class="ellipsis">([^<]*)<\/span>/gi, "$1…");
        out = out.replace(/<span class="">([^<]*)<\/span>/gi, "$1");

        // 4. Párrafos y saltos -> saltos de línea de RichText
        out = out.replace(/<\/p>/gi, "<br><br>");
        out = out.replace(/<p>/gi, "");

        return out;
    }
}
