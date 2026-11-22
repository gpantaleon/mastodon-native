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
    // Punto de aviso (p. ej. sin conexión). Discreto, no ocupa espacio.
    property bool dot: false
    property color dotColor: "#B34A00"

    Column {
        anchors.centerIn: parent
        width: parent.width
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

            // Punto de aviso (sin conexión), esquina superior derecha
            Rectangle {
                visible: navTab.dot && navTab.badge === 0
                anchors {
                    right: parent.right
                    top: parent.top
                    rightMargin: -units.gu(0.2)
                    topMargin: -units.gu(0.2)
                }
                width: units.gu(1.2)
                height: units.gu(1.2)
                radius: width / 2
                color: navTab.dotColor
                border.width: units.dp(1)
                border.color: theme.palette.normal.background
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
            width: parent.width - units.gu(1)
            anchors.horizontalCenter: parent.horizontalCenter
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            text: navTab.label
            textSize: Label.XSmall
            color: navTab.selected
                   ? theme.palette.normal.activity
                   : theme.palette.normal.backgroundSecondaryText
            font.weight: navTab.selected ? Font.DemiBold : Font.Normal
        }
    }
}
