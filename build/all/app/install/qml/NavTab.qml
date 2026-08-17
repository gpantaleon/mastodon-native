/*
 * Un botón de la barra de navegación inferior.
 * Muestra icono + etiqueta, resalta si está seleccionado, y opcionalmente
 * un badge numérico (para notificaciones).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

AbstractButton {
    id: navTab

    property string iconName: ""
    property string label: ""
    property bool selected: false
    property int badge: 0

    Column {
        anchors.centerIn: parent
        spacing: units.gu(0.5)

        Item {
            width: units.gu(3)
            height: units.gu(3)
            anchors.horizontalCenter: parent.horizontalCenter

            Icon {
                id: icon
                anchors.fill: parent
                name: navTab.iconName
                color: navTab.selected
                       ? theme.palette.normal.activity
                       : theme.palette.normal.backgroundSecondaryText
            }

            // Badge numérico (esquina superior derecha del icono)
            Rectangle {
                visible: navTab.badge > 0
                anchors {
                    right: parent.right
                    top: parent.top
                    rightMargin: -units.gu(0.5)
                    topMargin: -units.gu(0.5)
                }
                width: Math.max(units.gu(2), badgeLabel.paintedWidth + units.gu(0.8))
                height: units.gu(2)
                radius: height / 2
                color: theme.palette.normal.negative

                Label {
                    id: badgeLabel
                    anchors.centerIn: parent
                    text: navTab.badge > 99 ? "99+" : navTab.badge
                    textSize: Label.XSmall
                    color: "white"
                    font.weight: Font.DemiBold
                }
            }
        }

        Label {
            anchors.horizontalCenter: parent.horizontalCenter
            text: navTab.label
            textSize: Label.XSmall
            color: navTab.selected
                   ? theme.palette.normal.activity
                   : theme.palette.normal.backgroundSecondaryText
            font.weight: navTab.selected ? Font.DemiBold : Font.Normal
        }
    }
}
