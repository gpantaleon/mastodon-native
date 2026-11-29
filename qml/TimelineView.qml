/*
 * Reusable timeline view, rendered NATIVELY with QML.
 * Depending on 'mode' it loads different sources:
 *   - "home"    -> home timeline (load_timeline / timeline_loaded)
 *   - "profile" -> user's toots (load_profile_statuses / profile_statuses_loaded)
 * Supports pull-to-refresh, infinite scroll, and per-toot actions.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "TootFormat.js" as Fmt

Item {
    id: timelineView

    // "home", "profile", "account" or "hashtag"
    property string mode: "home"
    property string accountId: ""      // for mode="account"
    property string hashtagName: ""    // for mode="hashtag"
    property string oldestId: ""
    property bool loading: false
    property bool showComposeButton: mode === "home"

    Component.onCompleted: refresh()

    // Safety timeout: if a load doesn't respond within 15s, release the
    // "refresh" indicator so it doesn't get stuck covering the feed.
    Timer {
        id: loadTimeout
        interval: 15000
        onTriggered: {
            if (timelineView.loading) {
                timelineView.loading = false;
            }
        }
    }

    function refresh() {
        if (loading) return;
        loading = true;
        // Always from the GUI thread (avoids Qt's timer warning)
        Qt.callLater(function () { loadTimeout.restart(); });
        emptyLabel.visible = false;
        oldestId = "";
        if (mode === "home") {
            root.callPython("load_timeline", []);
        } else if (mode === "profile") {
            root.callPython("load_profile_statuses", []);
        } else if (mode === "account") {
            root.callPython("load_account_statuses", [accountId]);
        } else if (mode === "hashtag") {
            root.callPython("load_hashtag", [hashtagName]);
        }
    }

    function loadMore() {
        if (loading || oldestId === "") return;
        loading = true;
        if (mode === "home") {
            root.callPython("load_timeline", [oldestId]);
        } else if (mode === "profile") {
            root.callPython("load_profile_statuses", [oldestId]);
        } else if (mode === "account") {
            root.callPython("load_account_statuses", [accountId, oldestId]);
        } else if (mode === "hashtag") {
            root.callPython("load_hashtag", [hashtagName, oldestId]);
        }
    }

    // Scrolls the feed to the top with a smooth animation.
    // Does nothing if already at the top (avoids annoying jumps).
    function scrollToTop() {
        if (listView.contentY > listView.originY + units.gu(1)) {
            listView.positionViewAtBeginning();
        }
    }

    // Converts an API toot into a model item.
    // All the expensive work (formatting HTML, splitting attachments) is done
    // here, once, rather than every time the delegate appears on screen.
    // Custom emoji size: slightly larger than the text
    readonly property int emojiPx: Math.round(units.gu(2.4))

    function toModelItem(t) {
        var status = t.reblog ? t.reblog : t;
        var media = extractMedia(status.media_attachments);
        var ids = [];
        var atts = status.media_attachments || [];
        for (var k = 0; k < atts.length; k++) ids.push("" + atts[k].id);
        return {
            "tootId": "" + t.id,
            "statusId": "" + status.id,
            "accountId": "" + status.account.id,
            "displayName": Fmt.richName(status.account.display_name || status.account.username,
                                        status.account.emojis, emojiPx),
            "username": "@" + status.account.acct,
            "avatarUrl": status.account.avatar_static || status.account.avatar || "",
            "contentText": "",
            "contentHtml": status.content || "",
            "richText": Fmt.processContent(status.content, status.emojis, emojiPx),
            // So emojis can also be applied to the translation
            "emojisJson": JSON.stringify(status.emojis || []),
            "createdAt": formatDate(status.created_at),
            "reblogsCount": status.reblogs_count || 0,
            "favouritesCount": status.favourites_count || 0,
            "favourited": status.favourited || false,
            "reblogged": status.reblogged || false,
            // For the options menu
            "url": status.url || status.uri || "",
            "isOwn": isOwnStatus(status),
            "bookmarked": status.bookmarked || false,
            "pinned": status.pinned || false,
            "muted": status.muted || false,
            "mediaIds": ids.join("|"),
            "quotePolicy": quotePolicyOf(status),
            "mediaUrls": media.urls,
            "mediaFull": media.full,
            "mediaCount": media.count,
            "mediaTypes": media.types,
            "mediaVideos": media.videos,
            // Translation (filled in on demand)
            "language": (status.language || ""),
            "visibility": (status.visibility || "public"),
            "translatedHtml": "",
            "translatedFrom": "",
            "translatedProvider": "",
            "showTranslation": false,
            "translating": false
        };
    }

    function isOwnStatus(status) {
        return !!(root.currentAccount && status.account
                  && ("" + status.account.id) === ("" + root.currentAccount.id));
    }

    // Who can quote the toot (Mastodon 4.5+). "" if the server doesn't
    // report it or the toot isn't public; then the option isn't offered.
    function quotePolicyOf(status) {
        var qa = status.quote_approval;
        if (!qa || (status.visibility !== "public" && status.visibility !== "unlisted"))
            return "";
        var auto = qa.automatic || [];
        if (auto.indexOf("public") !== -1) return "public";
        if (auto.indexOf("followers") !== -1) return "followers";
        return "nobody";
    }

    // Copy of a toot's data for the menu (ListModel objects
    // change if the model is modified while the menu is open).
    function menuData(i) {
        var m = tootModel.get(i);
        return {
            "statusId": m.statusId, "url": m.url, "isOwn": m.isOwn,
            "bookmarked": m.bookmarked, "pinned": m.pinned, "muted": m.muted,
            "mediaIds": m.mediaIds === "" ? [] : m.mediaIds.split("|"),
            "quotePolicy": m.quotePolicy, "isReblog": m.tootId !== m.statusId
        };
    }

    // Fills the model with a list of toots received from Python.
    function fillModel(toots, isPagination) {
        loading = false;
        // Timers are always touched from the GUI thread
        Qt.callLater(function () { loadTimeout.stop(); });
        if (!isPagination) {
            tootModel.clear();
        }
        if (toots.length === 0) {
            // No more older toots: stop requesting pages
            if (isPagination) timelineView.oldestId = "";
            if (tootModel.count === 0) emptyLabel.visible = true;
            return;
        }
        var items = [];
        for (var i = 0; i < toots.length; i++) {
            items.push(toModelItem(toots[i]));
        }
        // A single append with the whole batch: the list is recomputed once,
        // not once per toot.
        tootModel.append(items);
        timelineView.oldestId = "" + toots[toots.length - 1].id;

        if (!isPagination) {
            Qt.callLater(function () {
                listView.returnToBounds();
            });
        }
    }

    ListModel {
        id: tootModel
    }

    ListView {
        id: listView
        anchors.fill: parent
        clip: true
        model: tootModel
        // Toots one and a half screens below (and above) are prepared in
        // advance, so their images are already loading before they're visible.
        cacheBuffer: Math.max(units.gu(60), Math.round(height * 1.5))
        // Space at the end so the floating button doesn't cover the last toot
        bottomMargin: timelineView.showComposeButton ? units.gu(11) : 0

        // Custom "pull to refresh" gesture.
        // We don't use Lomiri's PullToRefresh because it leaves a dead gap at the
        // top when the model is cleared and refilled during the
        // gesture. Here we only detect the drag, and the indicator floats
        // on top, so the content never shifts.
        property real pullThreshold: units.gu(8)

        onDragEnded: {
            if (contentY < originY - pullThreshold && !timelineView.loading) {
                timelineView.refresh();
            }
        }

        // Prefetching: request the next page when about two screens
        // remain, not when hitting the bottom. That way scrolling
        // almost never stalls to wait.
        onContentYChanged: {
            if (!timelineView.loading && timelineView.oldestId !== ""
                    && contentHeight > height
                    && contentY + height > originY + contentHeight - height * 2) {
                timelineView.loadMore();
            }
        }

        onMovementEnded: {
            if (atYEnd && !timelineView.loading) {
                timelineView.loadMore();
            }
        }

        delegate: TootDelegate {
            width: listView.width
            statusId: model.statusId
            accountId: model.accountId
            displayName: model.displayName
            username: model.username
            avatarUrl: model.avatarUrl
            contentText: model.contentText
            contentHtml: model.contentHtml
            richText: model.richText
            createdAt: model.createdAt
            reblogsCount: model.reblogsCount
            favouritesCount: model.favouritesCount
            favourited: model.favourited
            // "Pinned" only makes sense within a profile
            pinned: model.pinned && (timelineView.mode === "profile"
                                     || timelineView.mode === "account")
            reblogged: model.reblogged
            mediaUrls: model.mediaUrls
            mediaFull: model.mediaFull
            mediaCount: model.mediaCount
            mediaTypes: model.mediaTypes
            mediaVideos: model.mediaVideos
            language: model.language
            visibility: model.visibility
            translatedHtml: model.translatedHtml
            translatedFrom: model.translatedFrom
            translatedProvider: model.translatedProvider
            showTranslation: model.showTranslation
            translating: model.translating

            onTranslateRequested: {
                // If we already have it, just toggle original/translation
                if (model.translatedHtml !== "") {
                    tootModel.setProperty(index, "showTranslation",
                                          !model.showTranslation);
                    return;
                }
                tootModel.setProperty(index, "translating", true);
                root.callPython("translate_toot", [statusId, root.deviceLang]);
            }

            onMenuRequested: root.openTootMenu(caller, timelineView.menuEntries(index))

            onFavouriteToggled: root.callPython("toggle_favourite", [statusId, current])
            onReblogToggled: root.callPython("toggle_reblog", [statusId, current])
            onImageTapped: pageStack.push(Qt.resolvedUrl("ImageViewer.qml"),
                { "imageUrl": imageUrl })
            onVideoTapped: pageStack.push(Qt.resolvedUrl("VideoViewer.qml"),
                { "videoUrl": videoUrl })
            onLinkClicked: timelineView.handleLink(url)
            onAuthorTapped: pageStack.push(Qt.resolvedUrl("AccountPage.qml"),
                { "accountId": accountId })
            onReplyRequested: pageStack.push(Qt.resolvedUrl("ComposePage.qml"),
                { "replyToId": statusId, "replyToUser": username,
                  "replyVisibility": model.visibility })
        }
    }

    // --- Toot options menu (⋮) --------------------------------------------
    // Options of a toot's ⋮ menu, in the same order as the official app.
    // Author options (pin, edit, delete…) only appear on your own toots.
    function menuEntries(i) {
        var t = menuData(i);
        var e = [];
        if (t.isOwn && !t.isReblog) {
            e.push({ "icon": "pinned",
                     "text": t.pinned ? i18n.tr("Desanclar del perfil")
                                      : i18n.tr("Anclar en el perfil"),
                     "action": function () {
                         root.callPython("status_menu_action",
                                         [t.statusId, t.pinned ? "unpin" : "pin"]);
                     } });
        }
        e.push({ "icon": "bookmark",
                 "text": t.bookmarked ? i18n.tr("Quitar marcador")
                                      : i18n.tr("Guardar marcador"),
                 "action": function () {
                     root.callPython("status_menu_action",
                         [t.statusId, t.bookmarked ? "unbookmark" : "bookmark"]);
                 } });
        if (t.url !== "") {
            e.push({ "icon": "share", "text": i18n.tr("Compartir"),
                     "action": function () {
                         pageStack.push(Qt.resolvedUrl("SharePage.qml"), { "link": t.url });
                     } });
            e.push({ "icon": "external-link", "text": i18n.tr("Abrir en el navegador"),
                     "action": function () { Qt.openUrlExternally(t.url); } });
            e.push({ "icon": "edit-copy", "text": i18n.tr("Copiar vínculo"),
                     "action": function () {
                         Clipboard.push(t.url);
                         root.infoOccurred(i18n.tr("Vínculo copiado"));
                     } });
        }
        if (t.isOwn) {
            e.push({ "icon": "edit", "text": i18n.tr("Editar"),
                     "action": function () {
                         pageStack.push(Qt.resolvedUrl("ComposePage.qml"), {
                             "editStatusId": t.statusId,
                             "editMediaIds": t.mediaIds
                         });
                     } });
            e.push({ "icon": "delete", "text": i18n.tr("Eliminar"), "destructive": true,
                     "action": function () {
                         PopupUtils.open(deleteDialog, timelineView, { "statusId": t.statusId });
                     } });
            e.push({ "icon": "audio-volume-muted",
                     "text": t.muted ? i18n.tr("Dejar de silenciar conversación")
                                     : i18n.tr("Silenciar conversación"),
                     "action": function () {
                         root.callPython("status_menu_action",
                                         [t.statusId, t.muted ? "unmute" : "mute"]);
                     } });
            if (t.quotePolicy !== "") {
                e.push({ "icon": "lock", "text": i18n.tr("Cambiar quién puede citarte"),
                         "action": function () {
                             PopupUtils.open(quoteDialog, timelineView, {
                                 "statusId": t.statusId, "current": t.quotePolicy
                             });
                         } });
            }
        }
        return e;
    }

    Component {
        id: deleteDialog
        Dialog {
            id: delDlg
            property string statusId: ""
            title: i18n.tr("¿Eliminar este toot?")
            text: i18n.tr("Esta acción no se puede deshacer.")
            Button {
                text: i18n.tr("Eliminar")
                color: theme.palette.normal.negative
                onClicked: {
                    root.callPython("delete_toot", [delDlg.statusId]);
                    PopupUtils.close(delDlg);
                }
            }
            Button {
                text: i18n.tr("Cancelar")
                onClicked: PopupUtils.close(delDlg)
            }
        }
    }

    Component {
        id: quoteDialog
        Dialog {
            id: qDlg
            property string statusId: ""
            property string current: ""
            title: i18n.tr("¿Quién puede citar este toot?")

            Repeater {
                model: [
                    { "value": "public",    "label": i18n.tr("Cualquiera") },
                    { "value": "followers", "label": i18n.tr("Solo seguidores") },
                    { "value": "nobody",    "label": i18n.tr("Solo yo") }
                ]
                delegate: Button {
                    text: (modelData.value === qDlg.current ? "✓ " : "")
                          + modelData.label
                    color: modelData.value === qDlg.current
                           ? theme.palette.normal.positive
                           : theme.palette.normal.base
                    onClicked: {
                        if (modelData.value !== qDlg.current) {
                            root.callPython("set_quote_policy",
                                            [qDlg.statusId, modelData.value]);
                        }
                        PopupUtils.close(qDlg);
                    }
                }
            }
            Button {
                text: i18n.tr("Cancelar")
                onClicked: PopupUtils.close(qDlg)
            }
        }
    }

    // Refresh indicator: floats ABOVE the list and takes no space in the
    // layout, so it can never leave a blank gap.
    Rectangle {
        id: refreshBadge
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: units.gu(1)
        }
        width: units.gu(5)
        height: units.gu(5)
        radius: width / 2
        color: theme.palette.normal.foreground
        border.width: units.dp(1)
        border.color: theme.palette.normal.base
        z: 10
        // Visible while loading or while the user pulls down,
        // but NOT on the initial load: the central spinner is already shown
        // there and two indicators would appear at once.
        opacity: (tootModel.count > 0
                  && (timelineView.loading
                      || listView.contentY < listView.originY - units.gu(2)))
                 ? 1 : 0
        visible: opacity > 0

        Behavior on opacity {
            UbuntuNumberAnimation { duration: 150 }
        }

        ActivityIndicator {
            anchors.centerIn: parent
            running: timelineView.loading
            visible: timelineView.loading
        }

        Icon {
            anchors.centerIn: parent
            name: "view-refresh"
            width: units.gu(2.5)
            height: units.gu(2.5)
            visible: !timelineView.loading
            color: theme.palette.normal.backgroundSecondaryText
        }
    }

    ActivityIndicator {
        running: timelineView.loading && tootModel.count === 0
        anchors.centerIn: parent
    }

    Label {
        id: emptyLabel
        anchors.centerIn: parent
        visible: false
        text: i18n.tr("No hay toots que mostrar.")
        textSize: Label.Large
    }

    // Floating compose button (home mode only)
    Button {
        id: composeFab
        visible: timelineView.showComposeButton
        anchors {
            right: parent.right
            bottom: parent.bottom
            margins: units.gu(3)
            bottomMargin: units.gu(3) + root.toastSpace
        }
        Behavior on anchors.bottomMargin { UbuntuNumberAnimation { duration: 150 } }
        width: units.gu(7)
        height: units.gu(7)
        color: theme.palette.normal.positive
        Icon {
            anchors.centerIn: parent
            name: "add"
            width: units.gu(3.5)
            height: units.gu(3.5)
            color: "white"
        }
        onClicked: pageStack.push(Qt.resolvedUrl("ComposePage.qml"))
    }

    // --- Receive data from Python (depending on mode) ---------------------
    Connections {
        target: root

        onTimelineReady: {
            if (timelineView.mode === "home") {
                timelineView.fillModel(toots, isPagination);
            }
        }

        onProfileStatusesReady: {
            if (timelineView.mode === "profile") {
                timelineView.fillModel(toots, isPagination);
            }
        }

        onAccountStatusesReady: {
            if (timelineView.mode === "account") {
                timelineView.fillModel(toots, isPagination);
            }
        }

        onHashtagReady: {
            if (timelineView.mode === "hashtag") {
                timelineView.fillModel(toots, isPagination);
            }
        }

        onStatusUpdated: {
            var s = status.reblog ? status.reblog : status;
            for (var i = 0; i < tootModel.count; i++) {
                if (tootModel.get(i).statusId === ("" + s.id)) {
                    tootModel.setProperty(i, "favouritesCount", s.favourites_count || 0);
                    tootModel.setProperty(i, "reblogsCount", s.reblogs_count || 0);
                    tootModel.setProperty(i, "favourited", s.favourited || false);
                    tootModel.setProperty(i, "reblogged", s.reblogged || false);
                    tootModel.setProperty(i, "bookmarked", s.bookmarked || false);
                    tootModel.setProperty(i, "pinned", s.pinned || false);
                    tootModel.setProperty(i, "muted", s.muted || false);
                    tootModel.setProperty(i, "quotePolicy", quotePolicyOf(s));
                }
            }
        }

        onTootPosted: {
            if (timelineView.mode !== "home") return;
            tootModel.insert(0, timelineView.toModelItem(status));
            emptyLabel.visible = false;
            listView.positionViewAtBeginning();
        }

        onTootDeleted: {
            for (var i = tootModel.count - 1; i >= 0; i--) {
                if (tootModel.get(i).statusId === statusId) tootModel.remove(i);
            }
            if (tootModel.count === 0) emptyLabel.visible = true;
        }

        onTootEdited: {
            var nuevo = timelineView.toModelItem(status);
            var campos = ["contentHtml", "richText", "language", "mediaUrls",
                          "mediaFull", "mediaCount", "mediaTypes", "mediaVideos",
                          "mediaIds"];
            for (var i = 0; i < tootModel.count; i++) {
                if (tootModel.get(i).statusId !== nuevo.statusId) continue;
                for (var c = 0; c < campos.length; c++) {
                    tootModel.setProperty(i, campos[c], nuevo[campos[c]]);
                }
                // The previous translation no longer matches the new text
                tootModel.setProperty(i, "translatedHtml", "");
                tootModel.setProperty(i, "showTranslation", false);
            }
        }

        onTootTranslated: {
            for (var i = 0; i < tootModel.count; i++) {
                if (tootModel.get(i).statusId === statusId) {
                    var emojis = [];
                    try { emojis = JSON.parse(tootModel.get(i).emojisJson || "[]"); }
                    catch (e) { emojis = []; }
                    tootModel.setProperty(i, "translatedHtml",
                        Fmt.processContent(html, emojis, timelineView.emojiPx));
                    tootModel.setProperty(i, "translatedFrom", fromLang);
                    tootModel.setProperty(i, "translatedProvider", provider);
                    tootModel.setProperty(i, "translating", false);
                    tootModel.setProperty(i, "showTranslation", true);
                }
            }
        }

        onTranslationFailed: {
            for (var i = 0; i < tootModel.count; i++) {
                if (tootModel.get(i).statusId === statusId) {
                    tootModel.setProperty(i, "translating", false);
                }
            }
        }

        onErrorOccurred: {
            timelineView.loading = false;
            Qt.callLater(function () { loadTimeout.stop(); });
        }

        // When a mention is resolved (lookup of the profile URL),
        // open the account that was found.
        onSearchResultsReady: {
            if (timelineView.pendingMentionUrl === "") return;
            timelineView.pendingMentionUrl = "";
            var accounts = results.accounts || [];
            if (accounts.length > 0) {
                pageStack.push(Qt.resolvedUrl("AccountPage.qml"),
                    { "accountId": "" + accounts[0].id });
            }
        }
    }

    // Routes a link tapped in a toot according to its scheme.
    function handleLink(url) {
        if (url.indexOf("hashtag://") === 0) {
            var tag = url.substring("hashtag://".length);
            pageStack.push(Qt.resolvedUrl("HashtagPage.qml"), { "hashtag": tag });
        } else if (url.indexOf("mention://") === 0) {
            var profileUrl = decodeURIComponent(url.substring("mention://".length));
            // Resolve the profile URL to an account via search
            root.callPython("do_search", [profileUrl, "accounts"]);
            // The result is handled below in onSearchResultsReady (mention mode)
            pendingMentionUrl = profileUrl;
        } else {
            // Regular link: open in the system browser
            Qt.openUrlExternally(url);
        }
    }

    property string pendingMentionUrl: ""

    // --- Utilities --------------------------------------------------------
    // Extracts the attachments. We store in parallel:
    //   - urls:  URL to DISPLAY (preview for video, direct image for photo)
    //   - types: "image" | "video" | "gifv" for each attachment
    //   - videos: URL of the actual video (empty "" if the attachment is an image)
    // The three arrays are aligned by index, joined with "|".
    //
    // Note on federated toots: when the toot comes from another instance, the
    // 'url' field may be empty because our server hasn't copied
    // the file yet. In that case we must fall back to 'remote_url' /
    // 'preview_remote_url', or the image would never show.
    function pickUrl() {
        for (var i = 0; i < arguments.length; i++) {
            var v = arguments[i];
            if (v && v !== "null") return v;
        }
        return "";
    }

    function extractMedia(attachments) {
        if (!attachments || attachments.length === 0) {
            return { "urls": "", "full": "", "count": 0, "types": "", "videos": "" };
        }
        var urls = [];
        var full = [];
        var types = [];
        var videos = [];
        for (var i = 0; i < attachments.length; i++) {
            var a = attachments[i];
            if (a.type === "image" || a.type === "gifv" || a.type === "video") {
                if (a.type === "image") {
                    // In the list the preview is enough (tens of KB instead
                    // of several MB); the viewer opens the full image.
                    urls.push(pickUrl(a.preview_url, a.preview_remote_url,
                                      a.url, a.remote_url));
                    full.push(pickUrl(a.url, a.remote_url,
                                      a.preview_url, a.preview_remote_url));
                    videos.push("");
                } else {
                    // video or gifv: show the preview, store the actual video
                    urls.push(pickUrl(a.preview_url, a.preview_remote_url,
                                      a.url, a.remote_url));
                    videos.push(pickUrl(a.url, a.remote_url));
                    full.push(urls[urls.length - 1]);
                }
                types.push(a.type);
            }
        }
        return {
            "urls": urls.join("|"),
            "full": full.join("|"),
            "count": urls.length,
            "types": types.join("|"),
            "videos": videos.join("|")
        };
    }

    function formatDate(iso) {
        if (!iso) return "";
        var d = new Date(iso);
        var now = new Date();
        var diffMs = now - d;
        var diffMin = Math.floor(diffMs / 60000);
        // Relative times, Android app style
        if (diffMin < 1) return i18n.tr("ahora");
        if (diffMin < 60) return i18n.tr("hace %1 min").arg(diffMin);
        var diffH = Math.floor(diffMin / 60);
        if (diffH < 24) return i18n.tr("hace %1 h").arg(diffH);
        var diffD = Math.floor(diffH / 24);
        if (diffD < 7) return i18n.tr("hace %1 d").arg(diffD);
        return Qt.formatDateTime(d, "d MMM yyyy");
    }
}
