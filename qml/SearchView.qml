/*
 * Search view ("Explore").
 * Text field at the top; results grouped into Accounts, Hashtags and Toots.
 * - Tapping an account opens its profile (AccountPage).
 * - Tapping a hashtag opens its timeline (HashtagPage).
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import "TootFormat.js" as Fmt

Item {
    id: searchView

    property bool searching: false

    // Called from the bar when you're already in Explore (focuses the field)
    function focusSearch() {
        searchField.forceActiveFocus();
    }

    // Search field
    Rectangle {
        id: searchBar
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
        }
        height: units.gu(7)
        color: theme.palette.normal.background

        TextField {
            id: searchField
            anchors {
                verticalCenter: parent.verticalCenter
                left: parent.left
                right: parent.right
                margins: units.gu(2)
            }
            placeholderText: i18n.tr("Buscar personas, hashtags, toots…")
            inputMethodHints: Qt.ImhNoAutoUppercase
            onAccepted: searchView.runSearch()
        }

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: units.dp(1)
            color: theme.palette.normal.base
        }
    }

    function runSearch() {
        if (searchField.text.trim().length === 0) return;
        searching = true;
        accountsModel.clear();
        hashtagsModel.clear();
        statusesModel.clear();
        root.callPython("do_search", [searchField.text, ""]);
    }

    // Separate models per type
    ListModel { id: accountsModel }
    ListModel { id: hashtagsModel }
    ListModel { id: statusesModel }

    Flickable {
        id: resultsFlick
        anchors {
            top: searchBar.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        contentHeight: resultsColumn.height
        clip: true

        Column {
            id: resultsColumn
            width: parent.width

            // Loading indicator
            ActivityIndicator {
                running: searchView.searching
                visible: searchView.searching
                anchors.horizontalCenter: parent.horizontalCenter
                height: running ? units.gu(6) : 0
            }

            // --- Accounts ---
            Rectangle {
                width: parent.width
                height: accountsModel.count > 0 ? units.gu(4) : 0
                visible: accountsModel.count > 0
                color: theme.palette.normal.foreground
                Label {
                    anchors {
                        verticalCenter: parent.verticalCenter
                        left: parent.left
                        leftMargin: units.gu(2)
                    }
                    text: i18n.tr("Personas")
                    font.weight: Font.DemiBold
                    textSize: Label.Small
                    color: theme.palette.normal.backgroundSecondaryText
                }
            }
            Repeater {
                model: accountsModel
                delegate: Item {
                    width: resultsColumn.width
                    height: units.gu(9)
                    Row {
                        anchors {
                            fill: parent
                            margins: units.gu(1.5)
                        }
                        spacing: units.gu(1.5)

                        UbuntuShape {
                            width: units.gu(6)
                            height: units.gu(6)
                            radius: "medium"
                            anchors.verticalCenter: parent.verticalCenter
                            backgroundColor: theme.palette.normal.base
                            sourceFillMode: UbuntuShape.PreserveAspectCrop
                            source: Image {
                                source: model.avatarUrl
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                            }
                        }

                        Column {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - units.gu(7.5)
                            spacing: units.gu(0.3)
                            Label {
                                text: model.displayName
                                textFormat: Text.StyledText
                                font.weight: Font.DemiBold
                                textSize: Label.Medium
                                elide: Text.ElideRight
                                width: parent.width
                            }
                            Label {
                                text: model.username
                                textSize: Label.Small
                                color: theme.palette.normal.backgroundSecondaryText
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: pageStack.push(Qt.resolvedUrl("AccountPage.qml"),
                            { "accountId": model.accountId })
                    }
                }
            }

            // --- Hashtags ---
            Rectangle {
                width: parent.width
                height: hashtagsModel.count > 0 ? units.gu(4) : 0
                visible: hashtagsModel.count > 0
                color: theme.palette.normal.foreground
                Label {
                    anchors {
                        verticalCenter: parent.verticalCenter
                        left: parent.left
                        leftMargin: units.gu(2)
                    }
                    text: i18n.tr("Hashtags")
                    font.weight: Font.DemiBold
                    textSize: Label.Small
                    color: theme.palette.normal.backgroundSecondaryText
                }
            }
            Repeater {
                model: hashtagsModel
                delegate: Item {
                    width: resultsColumn.width
                    height: units.gu(6)
                    Row {
                        anchors {
                            fill: parent
                            margins: units.gu(2)
                        }
                        spacing: units.gu(1)
                        Icon {
                            name: "lang-chewing"
                            width: units.gu(2.5)
                            height: units.gu(2.5)
                            anchors.verticalCenter: parent.verticalCenter
                            color: theme.palette.normal.activity
                        }
                        Label {
                            text: "#" + model.name
                            textSize: Label.Medium
                            font.weight: Font.DemiBold
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: pageStack.push(Qt.resolvedUrl("HashtagPage.qml"),
                            { "hashtag": model.name })
                    }
                }
            }

            // --- Toots ---
            Rectangle {
                width: parent.width
                height: statusesModel.count > 0 ? units.gu(4) : 0
                visible: statusesModel.count > 0
                color: theme.palette.normal.foreground
                Label {
                    anchors {
                        verticalCenter: parent.verticalCenter
                        left: parent.left
                        leftMargin: units.gu(2)
                    }
                    text: i18n.tr("Toots")
                    font.weight: Font.DemiBold
                    textSize: Label.Small
                    color: theme.palette.normal.backgroundSecondaryText
                }
            }
            Repeater {
                model: statusesModel
                delegate: Item {
                    width: resultsColumn.width
                    height: tootCol.height + units.gu(2)
                    Column {
                        id: tootCol
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: units.gu(1.5)
                        }
                        spacing: units.gu(0.5)
                        Label {
                            text: model.author
                            font.weight: Font.DemiBold
                            textSize: Label.Small
                            width: parent.width
                            elide: Text.ElideRight
                        }
                        Label {
                            text: model.preview
                            wrapMode: Text.WordWrap
                            textSize: Label.Small
                            width: parent.width
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }
                    }
                }
            }

            // Message when there are no results
            Item {
                width: 1
                height: units.gu(4)
                visible: noResultsLabel.visible
            }

            Label {
                id: noResultsLabel
                visible: !searchView.searching
                         && accountsModel.count === 0
                         && hashtagsModel.count === 0
                         && statusesModel.count === 0
                         && searchField.text.trim().length > 0
                text: i18n.tr("Sin resultados.")
                anchors.horizontalCenter: parent.horizontalCenter
                color: theme.palette.normal.backgroundSecondaryText
            }
        }
    }

    // --- Receive results from Python --------------------------------------
    Connections {
        target: root

        onSearchResultsReady: {
            searchView.searching = false;
            accountsModel.clear();
            hashtagsModel.clear();
            statusesModel.clear();

            var accounts = results.accounts || [];
            for (var i = 0; i < accounts.length; i++) {
                var a = accounts[i];
                accountsModel.append({
                    "accountId": "" + a.id,
                    "displayName": Fmt.richName(a.display_name || a.username,
                                                a.emojis, Math.round(units.gu(2.4))),
                    "username": "@" + a.acct,
                    "avatarUrl": a.avatar_static || a.avatar || ""
                });
            }

            var tags = results.hashtags || [];
            for (var j = 0; j < tags.length; j++) {
                hashtagsModel.append({ "name": tags[j].name });
            }

            var statuses = results.statuses || [];
            for (var k = 0; k < statuses.length; k++) {
                var s = statuses[k];
                statusesModel.append({
                    "author": Fmt.plainName(s.account.display_name || s.account.username,
                                            s.account.emojis)
                              + " @" + s.account.acct,
                    "preview": stripHtml(s.content)
                });
            }
        }

        onErrorOccurred: {
            searchView.searching = false;
        }
    }

    function stripHtml(html) {
        if (!html) return "";
        var text = html;
        text = text.replace(/<\/p>/gi, "\n");
        text = text.replace(/<br\s*\/?>/gi, "\n");
        text = text.replace(/<[^>]+>/g, "");
        text = text.replace(/&amp;/g, "&");
        text = text.replace(/&lt;/g, "<");
        text = text.replace(/&gt;/g, ">");
        text = text.replace(/&quot;/g, '"');
        text = text.replace(/&#39;/g, "'");
        text = text.replace(/&nbsp;/g, " ");
        return text.trim();
    }
}
