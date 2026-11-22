/*
 * Menú desplegable de opciones de un toot, al estilo de la app oficial:
 * una tarjeta compacta que sale junto al botón ⋮, con icono y texto
 * alineados a la izquierda. Ocupa la ventana completa para poder cerrarse
 * tocando fuera.
 *
 * Uso: tootMenu.open(botón, [{ text, icon, destructive, checked, action }, ...])
 * Una entrada con "header": true es un título de sección (no se puede tocar).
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
        // Coordenadas del botón dentro de la ventana
        var p = caller.mapToItem(menuRoot, 0, 0);
        var margin = units.gu(1);
        var h = units.gu(1);
        for (var i = 0; i < items.length; i++) h += entryHeight(items[i]);
        // Alineado al borde derecho del botón
        card.x = Math.max(margin,
                          Math.min(p.x + caller.width - card.width,
                                   menuRoot.width - card.width - margin));
        // Debajo del botón si cabe; si no, encima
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

    // Fondo: oscurece un poco y cierra al tocar fuera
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

    // Sombra suave (dos capas, sin efectos gráficos extra)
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

        // Evita que un toque dentro de la tarjeta la cierre
        MouseArea { anchors.fill: parent }

        Column {
            id: list
            y: units.gu(0.5)
            width: parent.width

            // El modelo es solo el número de opciones. Si se pasara el
            // arreglo directamente, Qt lo convertiría a una lista de mapas y
            // las funciones 'action' se perderían (el toque no haría nada).
            // Leyendo menuRoot.entries[index] desde JS se conservan.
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

                    // Título de sección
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

                    // Opción seleccionada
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
