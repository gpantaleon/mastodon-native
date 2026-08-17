/*
 * Vista de timeline reutilizable, renderizada NATIVA con QML.
 * Según 'mode' carga distintas fuentes:
 *   - "home"    -> timeline de inicio (load_timeline / timeline_loaded)
 *   - "profile" -> toots del usuario (load_profile_statuses / profile_statuses_loaded)
 * Soporta pull-to-refresh, scroll infinito, y las acciones de cada toot.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3

Item {
    id: timelineView

    // "home", "profile", "account" o "hashtag"
    property string mode: "home"
    property string accountId: ""      // para mode="account"
    property string hashtagName: ""    // para mode="hashtag"
    property string oldestId: ""
    property bool loading: false
    property bool showComposeButton: mode === "home"

    Component.onCompleted: refresh()

    // Timeout de seguridad: si una carga no responde en 15s, liberamos el
    // indicador de "actualizar" para que no se quede colgado invadiendo el feed.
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
        loadTimeout.restart();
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

    // Sube el feed hasta arriba con animación suave.
    // Si ya está arriba, no hace nada (evita saltos molestos).
    function scrollToTop() {
        if (listView.contentY > listView.originY + units.gu(1)) {
            listView.positionViewAtBeginning();
        }
    }

    // Rellena el modelo con una lista de toots recibida de Python.
    function fillModel(toots, isPagination) {
        loading = false;
        loadTimeout.stop();
        if (!isPagination) {
            tootModel.clear();
        }
        if (toots.length === 0 && tootModel.count === 0) {
            emptyLabel.visible = true;
            return;
        }
        for (var i = 0; i < toots.length; i++) {
            var t = toots[i];
            var status = t.reblog ? t.reblog : t;
            var media = extractMedia(status.media_attachments);
            tootModel.append({
                "tootId": "" + t.id,
                "statusId": "" + status.id,
                "displayName": status.account.display_name || status.account.username,
                "username": "@" + status.account.acct,
                "avatarUrl": status.account.avatar_static || status.account.avatar || "",
                "contentText": stripHtml(status.content),
                "contentHtml": status.content || "",
                "createdAt": formatDate(status.created_at),
                "reblogsCount": status.reblogs_count || 0,
                "favouritesCount": status.favourites_count || 0,
                "favourited": status.favourited || false,
                "reblogged": status.reblogged || false,
                "mediaUrls": media.urls,
                "mediaCount": media.count,
                "mediaTypes": media.types,
                "mediaVideos": media.videos
            });
            timelineView.oldestId = "" + t.id;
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
        cacheBuffer: units.gu(100)

        PullToRefresh {
            refreshing: timelineView.loading
            onRefresh: timelineView.refresh()
        }

        onMovementEnded: {
            if (atYEnd && !timelineView.loading) {
                timelineView.loadMore();
            }
        }

        delegate: TootDelegate {
            width: listView.width
            statusId: model.statusId
            displayName: model.displayName
            username: model.username
            avatarUrl: model.avatarUrl
            contentText: model.contentText
            contentHtml: model.contentHtml
            createdAt: model.createdAt
            reblogsCount: model.reblogsCount
            favouritesCount: model.favouritesCount
            favourited: model.favourited
            reblogged: model.reblogged
            mediaUrls: model.mediaUrls
            mediaCount: model.mediaCount
            mediaTypes: model.mediaTypes
            mediaVideos: model.mediaVideos

            onFavouriteToggled: root.callPython("toggle_favourite", [statusId, current])
            onReblogToggled: root.callPython("toggle_reblog", [statusId, current])
            onImageTapped: pageStack.push(Qt.resolvedUrl("ImageViewer.qml"),
                { "imageUrl": imageUrl })
            onVideoTapped: pageStack.push(Qt.resolvedUrl("VideoViewer.qml"),
                { "videoUrl": videoUrl })
            onLinkClicked: timelineView.handleLink(url)
            onReplyRequested: pageStack.push(Qt.resolvedUrl("ComposePage.qml"),
                { "replyToId": statusId, "replyToUser": username })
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

    // Botón flotante para redactar (solo en modo home)
    Button {
        id: composeFab
        visible: timelineView.showComposeButton
        anchors {
            right: parent.right
            bottom: parent.bottom
            margins: units.gu(3)
        }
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

    // --- Recibe datos desde Python (según el modo) ------------------------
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
                    break;
                }
            }
        }

        onTootPosted: {
            if (timelineView.mode !== "home") return;
            var s = status;
            var media = extractMedia(s.media_attachments);
            tootModel.insert(0, {
                "tootId": "" + s.id,
                "statusId": "" + s.id,
                "displayName": s.account.display_name || s.account.username,
                "username": "@" + s.account.acct,
                "avatarUrl": s.account.avatar_static || s.account.avatar || "",
                "contentText": stripHtml(s.content),
                "contentHtml": s.content || "",
                "createdAt": formatDate(s.created_at),
                "reblogsCount": s.reblogs_count || 0,
                "favouritesCount": s.favourites_count || 0,
                "favourited": s.favourited || false,
                "reblogged": s.reblogged || false,
                "mediaUrls": media.urls,
                "mediaCount": media.count,
                "mediaTypes": media.types,
                "mediaVideos": media.videos
            });
            emptyLabel.visible = false;
            listView.positionViewAtBeginning();
        }

        onErrorOccurred: {
            timelineView.loading = false;
            loadTimeout.stop();
        }

        // Cuando se resuelve una mención (búsqueda de la URL del perfil),
        // abrimos la cuenta encontrada.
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

    // Enruta un enlace tocado en un toot según su esquema.
    function handleLink(url) {
        if (url.indexOf("hashtag://") === 0) {
            var tag = url.substring("hashtag://".length);
            pageStack.push(Qt.resolvedUrl("HashtagPage.qml"), { "hashtag": tag });
        } else if (url.indexOf("mention://") === 0) {
            var profileUrl = decodeURIComponent(url.substring("mention://".length));
            // Resolvemos la URL del perfil a una cuenta vía búsqueda
            root.callPython("do_search", [profileUrl, "accounts"]);
            // El resultado se maneja abajo en onSearchResultsReady (modo mención)
            pendingMentionUrl = profileUrl;
        } else {
            // Enlace normal: abrir en el navegador del sistema
            Qt.openUrlExternally(url);
        }
    }

    property string pendingMentionUrl: ""

    // --- Utilidades -------------------------------------------------------
    // Extrae los adjuntos. Guardamos en paralelo:
    //   - urls:  URL a MOSTRAR (preview para video, imagen directa para foto)
    //   - types: "image" | "video" | "gifv" por cada adjunto
    //   - videos: URL del video real (vacío "" si el adjunto es imagen)
    // Los tres arrays van sincronizados por índice, unidos con "|".
    function extractMedia(attachments) {
        if (!attachments || attachments.length === 0) {
            return { "urls": "", "count": 0, "types": "", "videos": "" };
        }
        var urls = [];
        var types = [];
        var videos = [];
        for (var i = 0; i < attachments.length; i++) {
            var a = attachments[i];
            if (a.type === "image" || a.type === "gifv" || a.type === "video") {
                if (a.type === "image") {
                    urls.push(a.url || a.preview_url);
                    videos.push("");
                } else {
                    // video o gifv: mostramos preview, guardamos el video real
                    urls.push(a.preview_url || a.url);
                    videos.push(a.url || "");
                }
                types.push(a.type);
            }
        }
        return {
            "urls": urls.join("|"),
            "count": urls.length,
            "types": types.join("|"),
            "videos": videos.join("|")
        };
    }

    function stripHtml(html) {
        if (!html) return "";
        var text = html;
        text = text.replace(/<\/p>/gi, "\n\n");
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

    function formatDate(iso) {
        if (!iso) return "";
        var d = new Date(iso);
        var now = new Date();
        var diffMs = now - d;
        var diffMin = Math.floor(diffMs / 60000);
        // Tiempos relativos estilo app de Android
        if (diffMin < 1) return i18n.tr("ahora");
        if (diffMin < 60) return i18n.tr("hace %1 min").arg(diffMin);
        var diffH = Math.floor(diffMin / 60);
        if (diffH < 24) return i18n.tr("hace %1 h").arg(diffH);
        var diffD = Math.floor(diffH / 24);
        if (diffD < 7) return i18n.tr("hace %1 d").arg(diffD);
        return Qt.formatDateTime(d, "d MMM yyyy");
    }
}
