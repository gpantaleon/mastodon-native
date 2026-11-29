/*
 * Profile view of the current user.
 * Shows the header (avatar, name, bio, stats) and their toots below.
 * Includes the account switcher and log out buttons.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import "TootFormat.js" as Fmt

Item {
    id: profileView

    // Scroll to the top of the profile's toots (delegated to the inner TimelineView)
    function scrollToTop() {
        if (profileTimeline && profileTimeline.scrollToTop) {
            profileTimeline.scrollToTop();
        }
    }

    Column {
        anchors.fill: parent

        // --- Profile header ------------------------------------------------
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

                // Stats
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

                // Switch/add accounts, and log out of this one (if other
                // accounts remain, the app switches to one of them)
                Row {
                    spacing: units.gu(1)

                    Button {
                        text: i18n.tr("Cuentas")
                        onClicked: root.openAccounts()
                    }

                    Button {
                        text: i18n.tr("Cerrar sesión")
                        onClicked: root.callPython("logout", [])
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

        // --- User's toots --------------------------------------------------
        TimelineView {
            id: profileTimeline
            mode: "profile"
            width: parent.width
            height: parent.height - profileHeader.height
        }
    }

    // Profile data (populated from the user's account)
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
