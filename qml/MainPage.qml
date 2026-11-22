/*
 * Página principal con barra de navegación inferior.
 * Aloja tres secciones: Inicio, Notificaciones y Perfil.
 * Se parece a la barra inferior de la app oficial de Mastodon.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: mainPage
    header: PageHeader { visible: false }

    property int currentTab: 0     // 0=Inicio, 1=Notificaciones, 2=Perfil
    property int notificationBadge: 0
    // Main.qml lo usa para colocar los avisos encima de la barra inferior
    readonly property real bottomInset: navBar.height

    // --- Contenedor de las secciones --------------------------------------
    // Usamos un Loader por sección y las mantenemos vivas con visible/active
    // para no perder el scroll al cambiar de pestaña.
    Item {
        id: content
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            bottom: navBar.top
        }

        // Sección Inicio (timeline home)
        Loader {
            id: homeLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 0
            active: true
            source: "TimelineView.qml"
            onLoaded: item.mode = "home"
        }

        // Sección Notificaciones
        Loader {
            id: notifLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 1
            // Se carga la primera vez que se entra a la pestaña
            active: mainPage.currentTab === 1 || loadedOnce
            property bool loadedOnce: false
            source: "NotificationsView.qml"
        }

        // Sección Explorar (búsqueda)
        Loader {
            id: searchLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 2
            active: mainPage.currentTab === 2 || loadedOnce
            property bool loadedOnce: false
            source: "SearchView.qml"
        }

        // Sección Perfil
        Loader {
            id: profileLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 3
            active: mainPage.currentTab === 3 || loadedOnce
            property bool loadedOnce: false
            source: "ProfileView.qml"
        }
    }

    // Marca las pestañas como cargadas al entrar por primera vez
    onCurrentTabChanged: {
        if (currentTab === 1) notifLoader.loadedOnce = true;
        if (currentTab === 2) searchLoader.loadedOnce = true;
        if (currentTab === 3) profileLoader.loadedOnce = true;
        // Al entrar a notificaciones, limpiamos el badge
        if (currentTab === 1) notificationBadge = 0;
    }

    // --- Barra de navegación inferior -------------------------------------
    Rectangle {
        id: navBar
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        height: units.gu(7)
        color: theme.palette.normal.background

        // Línea separadora superior
        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: units.dp(1)
            color: theme.palette.normal.base
        }

        Row {
            anchors.fill: parent

            // --- Pestaña Inicio ---
            NavTab {
                width: parent.width / 4
                height: parent.height
                iconName: "home"
                label: i18n.tr("Inicio")
                selected: mainPage.currentTab === 0
                // Aviso discreto de que seguimos sin conexión
                dot: root.offline || root.pendingCount > 0
                dotColor: root.offline ? "#B34A00" : "#3A6EA5"
                onClicked: {
                    if (mainPage.currentTab === 0) {
                        if (homeLoader.item) homeLoader.item.scrollToTop();
                        // Si estamos sin red, recordamos el estado al usuario
                        if (root.offline || root.pendingCount > 0) {
                            root.offlineBarShown = true;
                        }
                    } else {
                        mainPage.currentTab = 0;
                    }
                }
            }

            // --- Pestaña Explorar (búsqueda) ---
            NavTab {
                width: parent.width / 4
                height: parent.height
                iconName: "find"
                label: i18n.tr("Explorar")
                selected: mainPage.currentTab === 2
                onClicked: {
                    if (mainPage.currentTab === 2) {
                        if (searchLoader.item && searchLoader.item.focusSearch)
                            searchLoader.item.focusSearch();
                    } else {
                        mainPage.currentTab = 2;
                    }
                }
            }

            // --- Pestaña Notificaciones ---
            NavTab {
                width: parent.width / 4
                height: parent.height
                iconName: "notification"
                label: i18n.tr("Notificaciones")
                selected: mainPage.currentTab === 1
                badge: mainPage.notificationBadge
                onClicked: {
                    if (mainPage.currentTab === 1) {
                        if (notifLoader.item) notifLoader.item.scrollToTop();
                    } else {
                        mainPage.currentTab = 1;
                    }
                }
            }

            // --- Pestaña Perfil ---
            NavTab {
                width: parent.width / 4
                height: parent.height
                iconName: "account"
                label: i18n.tr("Perfil")
                selected: mainPage.currentTab === 3
                onClicked: {
                    if (mainPage.currentTab === 3) {
                        if (profileLoader.item && profileLoader.item.scrollToTop)
                            profileLoader.item.scrollToTop();
                    } else {
                        mainPage.currentTab = 3;
                    }
                }
            }
        }
    }
}
