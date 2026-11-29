/*
 * Main page with bottom navigation bar.
 * Hosts three sections: Home, Notifications and Profile.
 * Resembles the bottom bar of the official Mastodon app.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Page {
    id: mainPage
    header: PageHeader { visible: false }

    property int currentTab: 0     // 0=Home, 1=Notifications, 2=Profile
    property int notificationBadge: 0
    // Main.qml uses this to place notices above the bottom bar
    readonly property real bottomInset: navBar.height

    // --- Section container -----------------------------------------------
    // One Loader per section, kept alive with visible/active
    // so scroll position isn't lost when switching tabs.
    Item {
        id: content
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            bottom: navBar.top
        }

        // Home section (home timeline)
        Loader {
            id: homeLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 0
            active: true
            source: "TimelineView.qml"
            onLoaded: item.mode = "home"
        }

        // Notifications section
        Loader {
            id: notifLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 1
            // Loaded the first time the tab is opened
            active: mainPage.currentTab === 1 || loadedOnce
            property bool loadedOnce: false
            source: "NotificationsView.qml"
        }

        // Explore section (search)
        Loader {
            id: searchLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 2
            active: mainPage.currentTab === 2 || loadedOnce
            property bool loadedOnce: false
            source: "SearchView.qml"
        }

        // Profile section
        Loader {
            id: profileLoader
            anchors.fill: parent
            visible: mainPage.currentTab === 3
            active: mainPage.currentTab === 3 || loadedOnce
            property bool loadedOnce: false
            source: "ProfileView.qml"
        }
    }

    // Mark tabs as loaded when first opened
    onCurrentTabChanged: {
        if (currentTab === 1) notifLoader.loadedOnce = true;
        if (currentTab === 2) searchLoader.loadedOnce = true;
        if (currentTab === 3) profileLoader.loadedOnce = true;
        // Clear the badge when opening notifications
        if (currentTab === 1) notificationBadge = 0;
    }

    // --- Bottom navigation bar --------------------------------------------
    Rectangle {
        id: navBar
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        height: units.gu(7)
        color: theme.palette.normal.background

        // Top separator line
        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: units.dp(1)
            color: theme.palette.normal.base
        }

        Row {
            anchors.fill: parent

            // --- Home tab ---
            NavTab {
                width: parent.width / 4
                height: parent.height
                iconName: "home"
                label: i18n.tr("Inicio")
                selected: mainPage.currentTab === 0
                // Subtle hint that we're still offline
                dot: root.offline || root.pendingCount > 0
                dotColor: root.offline ? "#B34A00" : "#3A6EA5"
                onClicked: {
                    if (mainPage.currentTab === 0) {
                        if (homeLoader.item) homeLoader.item.scrollToTop();
                        // If offline, remind the user of the state
                        if (root.offline || root.pendingCount > 0) {
                            root.offlineBarShown = true;
                        }
                    } else {
                        mainPage.currentTab = 0;
                    }
                }
            }

            // --- Explore tab (search) ---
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

            // --- Notifications tab ---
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

            // --- Profile tab ---
            NavTab {
                width: parent.width / 4
                height: parent.height
                iconName: "account"
                label: i18n.tr("Perfil")
                selected: mainPage.currentTab === 3
                // Long press: switch accounts from anywhere, as in the
                // official app
                onPressAndHold: root.openAccounts()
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
