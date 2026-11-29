/*
 * Initial loading screen. Shown while Python starts up and checks
 * whether there is a saved session.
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
