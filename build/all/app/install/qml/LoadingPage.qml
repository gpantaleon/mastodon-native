/*
 * Pantalla de carga inicial. Se muestra mientras Python arranca y comprueba
 * si hay una sesión guardada.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: loadingPage
    header: PageHeader {
        visible: false
    }

    Column {
        anchors.centerIn: parent
        spacing: units.gu(3)

        ActivityIndicator {
            id: spinner
            running: true
            anchors.horizontalCenter: parent.horizontalCenter
        }

        Label {
            text: i18n.tr("Cargando…")
            anchors.horizontalCenter: parent.horizontalCenter
            textSize: Label.Large
        }
    }
}
