/*
 * Página de perfil de una cuenta ajena (abierta desde búsqueda).
 * Muestra cabecera (avatar, nombre, bio, stats) y sus toots.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import "TootFormat.js" as Fmt

Page {
    id: accountPage

    property string accountId: ""
    property var account: null
    // Estado de la relación con esta cuenta
    property bool following: false
    property bool isSelf: false
    property bool relationshipLoaded: false
    property bool followBusy: false

    header: PageHeader {
        id: pageHeader
        // El título no admite imágenes: se quitan los :emojis: del nombre
        title: accountPage.account
               ? Fmt.plainName(accountPage.account.display_name || accountPage.account.username,
                               accountPage.account.emojis)
               : i18n.tr("Perfil")
    }

    Component.onCompleted: {
        root.callPython("load_account_profile", [accountId]);
        root.callPython("load_relationship", [accountId]);
        // Los toots los pide el AccountTimeline cuando esté listo
    }

    Column {
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }

        // Cabecera del perfil
        Rectangle {
            id: profileHeader
            width: parent.width
            height: headerLayout.height + units.gu(3)
            color: theme.palette.normal.background
            visible: accountPage.account !== null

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
                            source: accountPage.account
                                    ? (accountPage.account.avatar_static
                                       || accountPage.account.avatar || "")
                                    : ""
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
                            text: accountPage.account
                                  ? Fmt.richName(accountPage.account.display_name
                                                 || accountPage.account.username,
                                                 accountPage.account.emojis,
                                                 Math.round(units.gu(3)))
                                  : ""
                            textFormat: Text.StyledText
                            textSize: Label.Large
                            font.weight: Font.DemiBold
                            elide: Text.ElideRight
                        }
                        Label {
                            width: parent.width
                            text: accountPage.account
                                  ? ("@" + accountPage.account.acct) : ""
                            textSize: Label.Small
                            color: theme.palette.normal.backgroundSecondaryText
                            elide: Text.ElideRight
                        }
                    }
                }

                Label {
                    width: parent.width
                    text: accountPage.account
                          ? Fmt.richName(stripHtml(accountPage.account.note || ""),
                                         accountPage.account.emojis,
                                         Math.round(units.gu(2))) : ""
                    textFormat: Text.StyledText
                    wrapMode: Text.WordWrap
                    textSize: Label.Small
                    visible: text.length > 0
                }

                Row {
                    spacing: units.gu(3)
                    topPadding: units.gu(0.5)
                    Label {
                        text: "<b>" + (accountPage.account
                              ? accountPage.account.statuses_count : 0)
                              + "</b> " + i18n.tr("toots")
                        textSize: Label.Small
                    }
                    Label {
                        text: "<b>" + (accountPage.account
                              ? accountPage.account.following_count : 0)
                              + "</b> " + i18n.tr("siguiendo")
                        textSize: Label.Small
                    }
                    Label {
                        text: "<b>" + (accountPage.account
                              ? accountPage.account.followers_count : 0)
                              + "</b> " + i18n.tr("seguidores")
                        textSize: Label.Small
                    }
                }

                // Botón Seguir / Dejar de seguir
                // No se muestra en tu propio perfil.
                Row {
                    spacing: units.gu(1)
                    topPadding: units.gu(1)
                    visible: accountPage.relationshipLoaded && !accountPage.isSelf

                    Button {
                        text: accountPage.following
                              ? i18n.tr("Dejar de seguir")
                              : i18n.tr("Seguir")
                        color: accountPage.following
                               ? theme.palette.normal.base
                               : theme.palette.normal.positive
                        enabled: !accountPage.followBusy
                        onClicked: {
                            accountPage.followBusy = true;
                            root.callPython("toggle_follow",
                                [accountPage.accountId, accountPage.following]);
                        }
                    }

                    ActivityIndicator {
                        running: accountPage.followBusy
                        anchors.verticalCenter: parent.verticalCenter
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

        // Toots de la cuenta (usa TimelineView en modo "account")
        TimelineView {
            id: accountTimeline
            mode: "account"
            accountId: accountPage.accountId
            width: parent.width
            height: parent.height - (profileHeader.visible ? profileHeader.height : 0)
        }
    }

    Connections {
        target: root
        onAccountProfileReady: {
            accountPage.account = account;
        }

        // Estado de seguimiento (al cargar y tras pulsar el botón)
        onRelationshipReady: {
            // Solo nos interesa la relación de ESTA cuenta
            if (("" + relationship.id) !== ("" + accountPage.accountId)) return;
            accountPage.following = relationship.following || false;
            accountPage.isSelf = relationship.is_self || false;
            accountPage.relationshipLoaded = true;
            accountPage.followBusy = false;
        }

        onErrorOccurred: {
            accountPage.followBusy = false;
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
        return text.trim();
    }
}
