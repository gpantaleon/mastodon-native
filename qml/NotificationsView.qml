/*
 * Vista de notificaciones: favoritos, boosts, seguimientos y menciones.
 * Cada tipo de notificación se muestra con un icono y texto descriptivo.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import "TootFormat.js" as Fmt

Item {
    id: notifView

    property string oldestId: ""
    readonly property int emojiPx: Math.round(units.gu(2.4))
    property bool loading: false

    Component.onCompleted: refresh()

    Timer {
        id: loadTimeout
        interval: 15000
        onTriggered: {
            if (notifView.loading) {
                notifView.loading = false;
            }
        }
    }

    function refresh() {
        if (loading) return;
        loading = true;
        // Siempre desde el hilo gráfico (evita el aviso de Qt sobre timers)
        Qt.callLater(function () { loadTimeout.restart(); });
        emptyLabel.visible = false;
        oldestId = "";
        root.callPython("load_notifications", []);
    }

    function loadMore() {
        if (loading || oldestId === "") return;
        loading = true;
        root.callPython("load_notifications", [oldestId]);
    }

    // Sube al tope con animación suave; si ya está arriba, no hace nada.
    function scrollToTop() {
        if (listView.contentY > listView.originY + units.gu(1)) {
            listView.positionViewAtBeginning();
        }
    }

    ListModel {
        id: notifModel
    }

    ListView {
        id: listView
        anchors.fill: parent
        clip: true
        model: notifModel
        cacheBuffer: units.gu(50)

        // Gesto propio de "tirar para refrescar" (el PullToRefresh de Lomiri
        // deja un hueco muerto arriba al recargar el modelo).
        property real pullThreshold: units.gu(8)

        onDragEnded: {
            if (contentY < originY - pullThreshold && !notifView.loading) {
                notifView.refresh();
            }
        }

        onMovementEnded: {
            if (atYEnd && !notifView.loading) {
                notifView.loadMore();
            }
        }

        delegate: Item {
            width: listView.width
            height: notifLayout.height + units.gu(3)

            Row {
                id: notifLayout
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: units.gu(2)
                }
                spacing: units.gu(1.5)

                // Icono según el tipo de notificación
                Icon {
                    width: units.gu(3)
                    height: units.gu(3)
                    name: model.iconName
                    color: model.iconColor
                    anchors.top: parent.top
                }

                Column {
                    width: parent.width - units.gu(4.5)
                    spacing: units.gu(0.5)

                    Label {
                        width: parent.width
                        text: model.description
                        textFormat: Text.StyledText
                        wrapMode: Text.WordWrap
                        textSize: Label.Medium
                        font.weight: Font.DemiBold
                    }

                    Label {
                        width: parent.width
                        text: model.statusPreview
                        textFormat: Text.StyledText
                        wrapMode: Text.WordWrap
                        textSize: Label.Small
                        color: theme.palette.normal.backgroundSecondaryText
                        visible: text.length > 0
                        maximumLineCount: 3
                        elide: Text.ElideRight
                    }
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: units.dp(1)
                color: theme.palette.normal.base
            }
        }
    }

    // Indicador de refresco flotante (no ocupa espacio en el layout)
    Rectangle {
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: units.gu(1)
        }
        width: units.gu(5)
        height: units.gu(5)
        radius: width / 2
        color: theme.palette.normal.foreground
        border.width: units.dp(1)
        border.color: theme.palette.normal.base
        z: 10
        // No se muestra en la carga inicial (ahí va el spinner central)
        opacity: (notifModel.count > 0
                  && (notifView.loading
                      || listView.contentY < listView.originY - units.gu(2)))
                 ? 1 : 0
        visible: opacity > 0

        Behavior on opacity {
            UbuntuNumberAnimation { duration: 150 }
        }

        ActivityIndicator {
            anchors.centerIn: parent
            running: notifView.loading
            visible: notifView.loading
        }

        Icon {
            anchors.centerIn: parent
            name: "view-refresh"
            width: units.gu(2.5)
            height: units.gu(2.5)
            visible: !notifView.loading
            color: theme.palette.normal.backgroundSecondaryText
        }
    }

    ActivityIndicator {
        running: notifView.loading && notifModel.count === 0
        anchors.centerIn: parent
    }

    Label {
        id: emptyLabel
        anchors.centerIn: parent
        visible: false
        text: i18n.tr("No tienes notificaciones.")
        textSize: Label.Large
    }

    Connections {
        target: root

        onNotificationsReady: {
            notifView.loading = false;
            Qt.callLater(function () { loadTimeout.stop(); });
            if (!isPagination) {
                notifModel.clear();
            }
            if (notifications.length === 0 && notifModel.count === 0) {
                emptyLabel.visible = true;
                return;
            }
            for (var i = 0; i < notifications.length; i++) {
                var n = notifications[i];
                var info = describeNotification(n);
                notifModel.append({
                    "iconName": info.icon,
                    "iconColor": info.color,
                    "description": info.text,
                    "statusPreview": info.preview
                });
                notifView.oldestId = "" + n.id;
            }

            // Evita el hueco que deja el gesto de pull-to-refresh
            if (!isPagination) {
                Qt.callLater(function () {
                    listView.returnToBounds();
                });
            }
        }

        onErrorOccurred: {
            notifView.loading = false;
            Qt.callLater(function () { loadTimeout.stop(); });
        }
    }

    // Traduce una notificación de la API a icono + texto legible.
    // Los colores se devuelven como strings hex para que se guarden bien
    // en el ListModel (guardar objetos color da "Unable to assign QJSValue").
    function describeNotification(n) {
        // Textos ya preparados para StyledText (escapados y con emojis)
        var who = n.account
                  ? Fmt.richName(n.account.display_name || n.account.username,
                                 n.account.emojis, notifView.emojiPx)
                  : Fmt.escapeText(i18n.tr("Alguien"));
        var preview = "";
        if (n.status && n.status.content) {
            preview = Fmt.emojify(Fmt.escapeText(stripHtml(n.status.content)),
                                  n.status.emojis, Math.round(units.gu(2)));
        }
        switch (n.type) {
        case "favourite":
            return { "icon": "starred", "color": "#E95420",
                     "text": i18n.tr("%1 marcó tu toot como favorito").arg(who),
                     "preview": preview };
        case "reblog":
            return { "icon": "media-playlist-repeat", "color": "#3EB34F",
                     "text": i18n.tr("%1 impulsó tu toot").arg(who),
                     "preview": preview };
        case "follow":
            return { "icon": "account", "color": "#19B6EE",
                     "text": i18n.tr("%1 te empezó a seguir").arg(who),
                     "preview": "" };
        case "mention":
            return { "icon": "mail-reply", "color": "#19B6EE",
                     "text": i18n.tr("%1 te mencionó").arg(who),
                     "preview": preview };
        case "poll":
            return { "icon": "view-list-symbolic", "color": "#762572",
                     "text": i18n.tr("Una encuesta terminó"),
                     "preview": preview };
        default:
            return { "icon": "notification", "color": "#19B6EE",
                     "text": i18n.tr("%1 interactuó contigo").arg(who),
                     "preview": preview };
        }
    }

    function stripHtml(html) {
        if (!html) return "";
        var text = html;
        text = text.replace(/<\/p>/gi, "\n");
        text = text.replace(/<br\s*\/?>/gi, "\n");
        text = text.replace(/<[^>]+>/g, "");
        text = text.replace(/&amp;/g, "&");
        text = text.replace(/&lt;/g, "<");
        text = text.replace(/&gt;/g, ">");
        text = text.replace(/&quot;/g, '"');
        text = text.replace(/&#39;/g, "'");
        text = text.replace(/&nbsp;/g, " ");
        return text.trim();
    }
}
