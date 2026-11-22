/*
 * Vista de perfil del usuario actual.
 * Muestra cabecera (avatar, nombre, bio, estadísticas) y sus toots debajo.
 * Incluye el botón de cerrar sesión.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import "TootFormat.js" as Fmt

Item {
    id: profileView

    // Sube al tope de los toots del perfil (delegado al TimelineView interno)
    function scrollToTop() {
        if (profileTimeline && profileTimeline.scrollToTop) {
            profileTimeline.scrollToTop();
        }
    }

    Column {
        anchors.fill: parent

        // --- Cabecera del perfil ------------------------------------------
        Rectangle {
            id: profileHeader
            width: parent.width
            height: headerLayout.height + units.gu(3)
            color: theme.palette.normal.background

            Column {
                id: headerLayout
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: units.gu(2)
                }
                spacing: units.gu(1)

                Row {
                    width: parent.width
                    spacing: units.gu(2)

                    UbuntuShape {
                        id: avatarShape
                        width: units.gu(8)
                        height: units.gu(8)
                        radius: "large"
                        backgroundColor: theme.palette.normal.base
                        sourceFillMode: UbuntuShape.PreserveAspectCrop
                        source: Image {
                            source: profileView.avatarUrl
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                        }
                    }

                    Column {
                        width: parent.width - avatarShape.width - units.gu(2)
                        anchors.verticalCenter: avatarShape.verticalCenter
                        spacing: units.gu(0.5)

                        Label {
                            width: parent.width
                            text: profileView.displayName
                            textFormat: Text.StyledText
                            textSize: Label.Large
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }

                        Label {
                            width: parent.width
                            text: profileView.username
                            textSize: Label.Small
                            color: theme.palette.normal.backgroundSecondaryText
                            elide: Text.ElideRight
                        }
                    }
                }

                // Bio
                Label {
                    width: parent.width
                    text: profileView.bio
                    textFormat: Text.StyledText
                    wrapMode: Text.WordWrap
                    textSize: Label.Small
                    visible: text.length > 0
                }

                // Estadísticas
                Row {
                    spacing: units.gu(3)
                    topPadding: units.gu(0.5)

                    Label {
                        text: "<b>" + profileView.statusesCount + "</b> " + i18n.tr("toots")
                        textSize: Label.Small
                    }
                    Label {
                        text: "<b>" + profileView.followingCount + "</b> " + i18n.tr("siguiendo")
                        textSize: Label.Small
                    }
                    Label {
                        text: "<b>" + profileView.followersCount + "</b> " + i18n.tr("seguidores")
                        textSize: Label.Small
                    }
                }

                // Botón cerrar sesión
                Button {
                    text: i18n.tr("Cerrar sesión")
                    onClicked: root.callPython("logout", [])
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: units.dp(1)
                color: theme.palette.normal.base
            }
        }

        // --- Toots del usuario --------------------------------------------
        TimelineView {
            id: profileTimeline
            mode: "profile"
            width: parent.width
            height: parent.height - profileHeader.height
        }
    }

    // Datos del perfil (poblados desde la cuenta del usuario)
    property string displayName: root.currentAccount
        ? Fmt.richName(root.currentAccount.display_name || root.currentAccount.username,
                       root.currentAccount.emojis, Math.round(units.gu(3)))
        : ""
    property string username: root.currentAccount
        ? ("@" + root.currentAccount.acct)
        : ""
    property string avatarUrl: root.currentAccount
        ? (root.currentAccount.avatar_static || root.currentAccount.avatar || "")
        : ""
    property string bio: root.currentAccount
        ? Fmt.richName(stripHtml(root.currentAccount.note || ""),
                       root.currentAccount.emojis, Math.round(units.gu(2)))
        : ""
    property int statusesCount: root.currentAccount
        ? (root.currentAccount.statuses_count || 0) : 0
    property int followingCount: root.currentAccount
        ? (root.currentAccount.following_count || 0) : 0
    property int followersCount: root.currentAccount
        ? (root.currentAccount.followers_count || 0) : 0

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
        return text.trim();
    }
}
