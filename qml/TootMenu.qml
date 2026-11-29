/*
 * Dropdown menu of toot options, styled like the official app:
 * a compact card that appears next to the ⋮ button, with icon and text
 * left-aligned. It fills the whole window so it can be closed by
 * tapping outside.
 *
 * Usage: tootMenu.open(button, [{ text, icon, destructive, checked, action }, ...])
 * An entry with "header": true is a section title (not tappable).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Item {
    id: menuRoot

    property var entries: []
    property bool opened: false

    visible: opened || card.opacity > 0
    z: 1500

    function open(caller, items) {
        entries = items;
        // Button coordinates within the window
        var p = caller.mapToItem(menuRoot, 0, 0);
        var margin = units.gu(1);
        var h = units.gu(1);
        for (var i = 0; i < items.length; i++) h += entryHeight(items[i]);
        // Aligned to the button's right edge
        card.x = Math.max(margin,
                          Math.min(p.x + caller.width - card.width,
                                   menuRoot.width - card.width - margin));
        // Below the button if it fits; otherwise above
        var below = p.y + caller.height;
        var y = (below + h + margin <= menuRoot.height) ? below : p.y - h;
        card.y = Math.max(margin, Math.min(y, menuRoot.height - h - margin));
        card.transformOrigin = (y === below) ? Item.TopRight : Item.BottomRight;
        opened = true;
    }

    function entryHeight(e) {
        return (e && e.header) ? units.gu(4.5) : units.gu(6);
    }

    function close() {
        opened = false;
    }

    // Background: dims slightly and closes on outside tap
    Rectangle {
        anchors.fill: parent
        color: "black"
        opacity: menuRoot.opened ? 0.25 : 0
        Behavior on opacity { UbuntuNumberAnimation { duration: 150 } }
        MouseArea {
            anchors.fill: parent
            enabled: menuRoot.opened
            onClicked: menuRoot.close()
        }
    }

    // Soft shadow (two layers, no extra graphical effects)
    Rectangle {
        x: card.x; y: card.y + units.dp(3)
        width: card.width; height: card.height
        radius: card.radius
        color: "#30000000"
        opacity: card.opacity
        scale: card.scale
        transformOrigin: card.transformOrigin
    }

    Rectangle {
        id: card
        objectName: "tootMenuCard"
        width: Math.min(units.gu(34), menuRoot.width - units.gu(4))
        height: list.height + units.gu(1)
        radius: units.gu(1.5)
        color: theme.palette.normal.overlay
        border.width: units.dp(1)
        border.color: theme.palette.normal.base
        clip: true

        opacity: menuRoot.opened ? 1 : 0
        scale: menuRoot.opened ? 1 : 0.92
        Behavior on opacity { UbuntuNumberAnimation { duration: 150 } }
        Behavior on scale { UbuntuNumberAnimation { duration: 150 } }

        // Prevents a tap inside the card from closing it
        MouseArea { anchors.fill: parent }

        Column {
            id: list
            y: units.gu(0.5)
            width: parent.width

            // The model is just the number of options. If the array were passed
            // directly, Qt would convert it to a list of maps and the
            // 'action' functions would be lost (tapping would do nothing).
            // Reading menuRoot.entries[index] from JS preserves them.
            Repeater {
                model: menuRoot.entries.length

                delegate: AbstractButton {
                    id: entry
                    width: list.width
                    property var entryData: menuRoot.entries[index] || ({})
                    property bool isHeader: entry.entryData.header === true
                    height: menuRoot.entryHeight(entry.entryData)
                    enabled: !isHeader

                    property color tint: entry.entryData.destructive
                                         ? theme.palette.normal.negative
                                         : theme.palette.normal.overlayText

                    Rectangle {
                        anchors.fill: parent
                        color: theme.palette.highlighted.overlay
                        visible: entry.pressed
                    }

                    // Section title
                    Label {
                        visible: entry.isHeader
                        anchors {
                            left: parent.left
                            leftMargin: units.gu(2)
                            right: parent.right
                            rightMargin: units.gu(2)
                            bottom: parent.bottom
                            bottomMargin: units.gu(0.75)
                        }
                        text: entry.entryData.text || ""
                        textSize: Label.Small
                        font.weight: Font.DemiBold
                        color: theme.palette.normal.overlaySecondaryText
                        elide: Text.ElideRight
                    }

                    Icon {
                        visible: !entry.isHeader
                        id: entryIcon
                        anchors {
                            left: parent.left
                            leftMargin: units.gu(2)
                            verticalCenter: parent.verticalCenter
                        }
                        width: units.gu(2.5)
                        height: units.gu(2.5)
                        name: entry.entryData.icon || ""
                        color: entry.tint
                    }

                    Label {
                        visible: !entry.isHeader
                        anchors {
                            left: entryIcon.right
                            leftMargin: units.gu(2)
                            right: checkMark.left
                            rightMargin: units.gu(1)
                            verticalCenter: parent.verticalCenter
                        }
                        text: entry.entryData.text || ""
                        color: entry.tint
                        elide: Text.ElideRight
                    }

                    // Selected option
                    Label {
                        id: checkMark
                        anchors {
                            right: parent.right
                            rightMargin: units.gu(2)
                            verticalCenter: parent.verticalCenter
                        }
                        text: "✓"
                        visible: entry.entryData.checked === true
                        color: theme.palette.normal.activity
                        font.weight: Font.Bold
                    }

                    onClicked: {
                        var action = menuRoot.entries[index].action;
                        menuRoot.close();
                        if (action) action();
                    }
                }
            }
        }
    }
}
