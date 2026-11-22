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
    // Contenido ya formateado (StyledText), preparado al cargar el modelo
    property string richText: ""
    property string createdAt: ""
    property int reblogsCount: 0
    property int favouritesCount: 0
    property bool favourited: false
    property bool pinned: false
    property bool reblogged: false
    property string mediaUrls: ""     // miniaturas para la lista
    property string mediaFull: ""     // archivos completos para el visor
    property int mediaCount: 0
    property string mediaTypes: ""
    property string mediaVideos: ""

    // Traducción
    property string language: ""        // idioma declarado del toot (ISO 639-1)
    property string visibility: "public"
    property string translatedHtml: ""
    property string translatedFrom: ""
    property string translatedProvider: ""
    property bool showTranslation: false
    property bool translating: false

    // Se ofrece traducir si el servidor lo soporta, el toot está en otro
    // idioma que el del dispositivo, y es público o no listado (Mastodon no
    // traduce toots privados ni mensajes directos).
    readonly property bool canTranslate: root.translationEnabled
        && tootItem.contentHtml !== ""
        && tootItem.language !== ""
        && tootItem.language.split("-")[0] !== root.deviceLang
        && (tootItem.visibility === "public" || tootItem.visibility === "unlisted")

    // Señales que la página escucha para llamar a Python
    signal favouriteToggled(string statusId, bool current)
    signal reblogToggled(string statusId, bool current)
    signal replyRequested(string statusId, string username)
    signal imageTapped(string imageUrl)
    signal videoTapped(string videoUrl)
    signal linkClicked(string url)
    signal authorTapped(string accountId)
    signal translateRequested(string statusId)
    // Menú de tres puntos; 'caller' es el botón, para colocar el menú
    signal menuRequested(var caller)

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
                        // Se decodifica al tamaño en pantalla (un avatar
                        // original puede medir 400×400 o más)
                        sourceSize.width: avatarShape.width
                        sourceSize.height: avatarShape.height
                    }
                    sourceFillMode: UbuntuShape.PreserveAspectCrop
                    visible: true
                }

                Column {
                    width: parent.width - avatarShape.width - units.gu(1.5)
                           - menuButton.width
                    anchors.verticalCenter: avatarShape.verticalCenter

                    Label {
                        // Puede llevar emojis personalizados (<img>)
                        text: tootItem.displayName
                        textFormat: Text.StyledText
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
                anchors {
                    left: parent.left
                    top: parent.top
                    bottom: parent.bottom
                    right: menuButton.left
                }
                onClicked: {
                    if (tootItem.accountId !== "") {
                        tootItem.authorTapped(tootItem.accountId);
                    }
                }
            }

            // Botón de opciones (⋮)
            AbstractButton {
                id: menuButton
                anchors {
                    right: parent.right
                    rightMargin: -units.gu(1)
                    verticalCenter: parent.verticalCenter
                }
                width: units.gu(5)
                height: units.gu(5)
                // ⋮ dibujado a mano: el icono "contextual-menu" de Suru
                // son rayas, no los tres puntos que la gente reconoce
                Column {
                    anchors.centerIn: parent
                    spacing: units.dp(3)
                    Repeater {
                        model: 3
                        Rectangle {
                            width: units.dp(4)
                            height: width
                            radius: width / 2
                            color: menuButton.pressed
                                   ? theme.palette.normal.activity
                                   : theme.palette.normal.backgroundSecondaryText
                        }
                    }
                }
                onClicked: tootItem.menuRequested(menuButton)
            }
        }

        // Marca de toot anclado en el perfil
        Label {
            visible: tootItem.pinned
            text: i18n.tr("Anclado")
            textSize: Label.Small
            font.weight: Font.DemiBold
            color: theme.palette.normal.backgroundSecondaryText
        }

        // Contenido del toot (RichText con enlaces, hashtags y menciones)
        Label {
            id: contentLabel
            width: parent.width
            text: (tootItem.showTranslation && tootItem.translatedHtml !== "")
                  ? tootItem.translatedHtml
                  : (tootItem.richText !== "" ? tootItem.richText
                                              : tootItem.contentText)
            // StyledText se dibuja mucho más rápido que RichText
            textFormat: Text.StyledText
            wrapMode: Text.WordWrap
            textSize: Label.Medium
            visible: text.length > 0
            linkColor: theme.palette.normal.activity

            onLinkActivated: tootItem.linkClicked(link)
        }

        // Traducir / mostrar original
        Item {
            width: parent.width
            height: Math.max(units.gu(5), translateRow.height)
            visible: tootItem.canTranslate || tootItem.translatedHtml !== ""

            Row {
                id: translateRow
                spacing: units.gu(1)
                width: parent.width
                anchors.verticalCenter: parent.verticalCenter

                Icon {
                    name: "language-chooser"
                    width: units.gu(2)
                    height: units.gu(2)
                    anchors.verticalCenter: parent.verticalCenter
                    color: theme.palette.normal.activity
                    visible: !tootItem.translating
                }

                ActivityIndicator {
                    running: tootItem.translating
                    visible: tootItem.translating
                    width: units.gu(2)
                    height: units.gu(2)
                    anchors.verticalCenter: parent.verticalCenter
                }

                Label {
                    width: parent.width - units.gu(3)
                    anchors.verticalCenter: parent.verticalCenter
                    textSize: Label.Small
                    wrapMode: Text.WordWrap
                    color: theme.palette.normal.activity
                    text: {
                        if (tootItem.translating)
                            return i18n.tr("Traduciendo…");
                        if (tootItem.showTranslation && tootItem.translatedHtml !== "") {
                            var desde = tootItem.translatedFrom || tootItem.language;
                            var nombre = Qt.locale(desde).nativeLanguageName || desde;
                            // nativeLanguageName da el nombre en su propio
                            // idioma ("français", "Deutsch"), por eso va entre
                            // paréntesis y no dentro de la frase.
                            var info = tootItem.translatedProvider !== ""
                                ? i18n.tr("Traducido con %1 (original: %2)")
                                      .arg(tootItem.translatedProvider).arg(nombre)
                                : i18n.tr("Traducido (original: %1)").arg(nombre);
                            return info + " · " + i18n.tr("Ver original");
                        }
                        return i18n.tr("Traducir");
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: !tootItem.translating
                onClicked: tootItem.translateRequested(tootItem.statusId)
            }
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
                    property var fullArr: tootItem.mediaFull.split("|")
                    property string fullUrl: index < fullArr.length && fullArr[index] !== ""
                                             ? fullArr[index] : modelData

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
                        // Una sola imagen ocupa todo el ancho: usamos el
                        // archivo completo para que se vea nítida. En la
                        // cuadrícula basta la miniatura.
                        source: (tootItem.mediaCount === 1 && !mediaShape.isVideo)
                                ? mediaShape.fullUrl : modelData
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: true
                        // Se decodifica al tamaño del recuadro, no al
                        // original (una foto de 4000 px ocupa ~60 MB en RAM)
                        sourceSize.width: mediaShape.width
                        sourceSize.height: mediaShape.height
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
                                tootItem.imageTapped(mediaShape.fullUrl);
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
            spacing: units.gu(2)

            // Responder
            AbstractButton {
                width: units.gu(6)
                height: units.gu(6)
                Icon {
                    name: "mail-reply"
                    width: units.gu(2.5)
                    height: units.gu(2.5)
                    anchors.centerIn: parent
                    color: theme.palette.normal.backgroundSecondaryText
                }
                onClicked: tootItem.replyRequested(tootItem.statusId, tootItem.username)
            }

            // Boost
            AbstractButton {
                width: units.gu(9)
                height: units.gu(6)
                Row {
                    anchors.centerIn: parent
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
                width: units.gu(9)
                height: units.gu(6)
                Row {
                    anchors.centerIn: parent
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
}
