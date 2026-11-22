/*
 * Vista de timeline reutilizable, renderizada NATIVA con QML.
 * Según 'mode' carga distintas fuentes:
 *   - "home"    -> timeline de inicio (load_timeline / timeline_loaded)
 *   - "profile" -> toots del usuario (load_profile_statuses / profile_statuses_loaded)
 * Soporta pull-to-refresh, scroll infinito, y las acciones de cada toot.
 */
import QtQuick 2.7
import Ubuntu.Components 1.3
import Ubuntu.Components.Popups 1.3
import "TootFormat.js" as Fmt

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
        // Siempre desde el hilo gráfico (evita el aviso de Qt sobre timers)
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

    // Sube el feed hasta arriba con animación suave.
    // Si ya está arriba, no hace nada (evita saltos molestos).
    function scrollToTop() {
        if (listView.contentY > listView.originY + units.gu(1)) {
            listView.positionViewAtBeginning();
        }
    }

    // Convierte un toot de la API en un elemento del modelo.
    // Todo el trabajo caro (formatear el HTML, separar los adjuntos) se hace
    // aquí, una sola vez, y no cada vez que el delegado aparece en pantalla.
    // Tamaño de los emojis personalizados: un poco más que la letra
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
            // Para aplicar los emojis también a la traducción
            "emojisJson": JSON.stringify(status.emojis || []),
            "createdAt": formatDate(status.created_at),
            "reblogsCount": status.reblogs_count || 0,
            "favouritesCount": status.favourites_count || 0,
            "favourited": status.favourited || false,
            "reblogged": status.reblogged || false,
            // Para el menú de opciones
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
            // Traducción (se rellena bajo demanda)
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

    // Quién puede citar el toot (Mastodon 4.5+). "" si el servidor no lo
    // informa o el toot no es público: entonces no se ofrece la opción.
    function quotePolicyOf(status) {
        var qa = status.quote_approval;
        if (!qa || (status.visibility !== "public" && status.visibility !== "unlisted"))
            return "";
        var auto = qa.automatic || [];
        if (auto.indexOf("public") !== -1) return "public";
        if (auto.indexOf("followers") !== -1) return "followers";
        return "nobody";
    }

    // Copia de los datos de un toot para el menú (los objetos de ListModel
    // cambian si el modelo se modifica mientras el menú está abierto).
    function menuData(i) {
        var m = tootModel.get(i);
        return {
            "statusId": m.statusId, "url": m.url, "isOwn": m.isOwn,
            "bookmarked": m.bookmarked, "pinned": m.pinned, "muted": m.muted,
            "mediaIds": m.mediaIds === "" ? [] : m.mediaIds.split("|"),
            "quotePolicy": m.quotePolicy, "isReblog": m.tootId !== m.statusId
        };
    }

    // Rellena el modelo con una lista de toots recibida de Python.
    function fillModel(toots, isPagination) {
        loading = false;
        // Los timers se tocan siempre desde el hilo gráfico
        Qt.callLater(function () { loadTimeout.stop(); });
        if (!isPagination) {
            tootModel.clear();
        }
        if (toots.length === 0) {
            // Sin más toots antiguos: dejamos de pedir páginas
            if (isPagination) timelineView.oldestId = "";
            if (tootModel.count === 0) emptyLabel.visible = true;
            return;
        }
        var items = [];
        for (var i = 0; i < toots.length; i++) {
            items.push(toModelItem(toots[i]));
        }
        // Un solo append con todo el lote: la lista se recalcula una vez,
        // no una vez por toot.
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
        // Se preparan de antemano los toots de pantalla y media por debajo
        // (y por encima), así sus imágenes ya están cargando antes de verse.
        cacheBuffer: Math.max(units.gu(60), Math.round(height * 1.5))
        // Espacio al final para que el botón flotante no tape el último toot
        bottomMargin: timelineView.showComposeButton ? units.gu(11) : 0

        // Gesto propio de "tirar para refrescar".
        // No usamos PullToRefresh de Lomiri porque deja un hueco muerto en la
        // parte superior cuando el modelo se vacía y se rellena durante el
        // gesto. Aquí solo detectamos el arrastre y el indicador va flotando
        // por encima, así que el contenido nunca se desplaza.
        property real pullThreshold: units.gu(8)

        onDragEnded: {
            if (contentY < originY - pullThreshold && !timelineView.loading) {
                timelineView.refresh();
            }
        }

        // Carga anticipada: pedimos la siguiente página cuando faltan unas
        // dos pantallas para el final, y no al tocar fondo. Así el scroll
        // casi nunca se detiene a esperar.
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
            // "Anclado" solo tiene sentido dentro de un perfil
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
                // Si ya la tenemos, solo alternamos original/traducción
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

    // --- Menú de opciones de un toot (⋮) -----------------------------------
    // Opciones del menú ⋮ de un toot, en el mismo orden que la app oficial.
    // Las de autor (anclar, editar, eliminar…) solo salen en tus toots.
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

    // Indicador de refresco: flota SOBRE la lista, no ocupa espacio en el
    // layout, así que nunca puede dejar un hueco en blanco.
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
        // Visible mientras carga o mientras el usuario tira hacia abajo,
        // pero NO en la carga inicial: ahí ya se muestra el spinner central
        // y saldrían dos indicadores a la vez.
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

    // Botón flotante para redactar (solo en modo home)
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
                // La traducción anterior ya no corresponde al texto nuevo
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
    //
    // Nota sobre toots federados: cuando el toot viene de otra instancia, el
    // campo 'url' puede venir vacío porque nuestro servidor aún no ha copiado
    // el archivo. En ese caso hay que recurrir a 'remote_url' /
    // 'preview_remote_url', o la imagen no se vería nunca.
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
                    // En la lista basta la vista previa (decenas de KB en vez
                    // de varios MB); el visor abre la imagen completa.
                    urls.push(pickUrl(a.preview_url, a.preview_remote_url,
                                      a.url, a.remote_url));
                    full.push(pickUrl(a.url, a.remote_url,
                                      a.preview_url, a.preview_remote_url));
                    videos.push("");
                } else {
                    // video o gifv: mostramos preview, guardamos el video real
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
