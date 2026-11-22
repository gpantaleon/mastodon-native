/*
 * Página para elegir imágenes desde otras apps (Galería, Archivos…)
 * mediante Content Hub. Emite imagesPicked(urls) y se cierra sola.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: pickerPage

    header: PageHeader {
        id: pageHeader
        title: i18n.tr("Elegir imagen")
    }

    // Intentamos primero Lomiri.Content (24.04) y, si ese módulo no existe
    // en el dispositivo, caemos a Ubuntu.Content (20.04).
    Loader {
        id: pickerLoader
        anchors {
            top: pageHeader.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        source: "ContentPickerLomiri.qml"
        onStatusChanged: {
            if (status === Loader.Error
                    && String(source).indexOf("Lomiri") !== -1) {
                source = "ContentPickerUbuntu.qml";
            }
        }
    }

    Connections {
        target: pickerLoader.item
        onPicked: {
            // Avisamos por una señal global (ComposePage la escucha) en vez de
            // depender del valor que devuelve pageStack.push(), que no está
            // garantizado en todas las versiones de Ubuntu.Components.
            pageStack.pop();
            root.imagesPicked(urls);
        }
        onCanceled: pageStack.pop()
    }

    Label {
        anchors.centerIn: parent
        visible: pickerLoader.status === Loader.Error
        width: parent.width - units.gu(4)
        wrapMode: Text.WordWrap
        horizontalAlignment: Text.AlignHCenter
        text: i18n.tr("No se pudo abrir el selector de imágenes.")
    }
}
