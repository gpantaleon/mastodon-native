/*
 * Account switcher.
 * Lists every account the user is logged in with; tapping one makes it
 * the active account. Also lets the user add another account.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import "TootFormat.js" as Fmt

Page {
    id: accountsPage

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Cuentas")
    }

    ListView {
        id: accountList
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: addButton.top
            bottomMargin: units.gu(1)
        }
        clip: true
        model: root.accounts

        delegate: Item {
            width: accountList.width
            height: units.gu(9)

            // Highlight the active account
            Rectangle {
                anchors.fill: parent
                color: theme.palette.normal.base
                opacity: modelData.active ? 0.4 : 0
            }

            Row {
                anchors {
                    fill: parent
                    margins: units.gu(1.5)
                }
                spacing: units.gu(1.5)

                UbuntuShape {
                    id: avatarShape
                    width: units.gu(6)
                    height: units.gu(6)
                    radius: "medium"
                    anchors.verticalCenter: parent.verticalCenter
                    backgroundColor: theme.palette.normal.base
                    sourceFillMode: UbuntuShape.PreserveAspectCrop
                    source: Image {
                        source: modelData.avatar
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - avatarShape.width - tick.width
                           - 2 * parent.spacing
                    spacing: units.gu(0.3)

                    Label {
                        width: parent.width
                        text: Fmt.richName(modelData.display_name || modelData.acct
                                           || modelData.instance,
                                           modelData.emojis, Math.round(units.gu(2.5)))
                        textFormat: Text.StyledText
                        font.weight: Font.DemiBold
                        textSize: Label.Medium
                        elide: Text.ElideRight
                    }
                    // Full handle: the account's own acct has no server part
                    Label {
                        width: parent.width
                        text: "@" + modelData.acct + "@" + modelData.instance
                        textSize: Label.Small
                        color: theme.palette.normal.backgroundSecondaryText
                        elide: Text.ElideRight
                    }
                    Label {
                        width: parent.width
                        visible: !modelData.logged_in
                        text: i18n.tr("La sesión caducó: toca para iniciar sesión de nuevo")
                        textSize: Label.Small
                        color: theme.palette.normal.negative
                        wrapMode: Text.WordWrap
                    }
                }

                Icon {
                    id: tick
                    name: "tick"
                    width: units.gu(2.5)
                    height: units.gu(2.5)
                    anchors.verticalCenter: parent.verticalCenter
                    color: theme.palette.normal.activity
                    opacity: modelData.active && modelData.logged_in ? 1 : 0
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: {
                    if (modelData.active && modelData.logged_in) {
                        pageStack.pop();
                    } else {
                        root.switchAccount(modelData.uid);
                    }
                }
            }
        }
    }

    Button {
        id: addButton
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            margins: units.gu(2)
        }
        text: i18n.tr("Añadir cuenta")
        color: theme.palette.normal.positive
        onClicked: root.addAccount()
    }
}
