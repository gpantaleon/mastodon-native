.pragma library
/*
 * Formatting of toot content.
 *
 * Runs ONCE per toot, when it's added to the model, not every time its
 * delegate is created while scrolling. The result is Qt "StyledText":
 * a subset of HTML (a, br, b, i, u, strong, em) that renders much
 * faster than RichText, because it doesn't create a full text document
 * for every toot.
 *
 * Each link type gets its own scheme, which the view interprets:
 *   - hashtag://NAME     -> open the hashtag timeline
 *   - mention://URL      -> open the profile (resolving the URL)
 *   - http(s)://...      -> open in the browser
 */

function decodeEntities(text) {
    return text
        .replace(/&#(x?)([0-9a-f]+);/gi, function (m, hex, n) {
            var code = parseInt(n, hex ? 16 : 10);
            // <, > and & stay escaped so no fake tags are created
            if (isNaN(code) || code === 38 || code === 60 || code === 62) return m;
            return String.fromCodePoint ? String.fromCodePoint(code)
                                        : String.fromCharCode(code);
        })
        .replace(/&apos;/g, "'");
}

// --- Custom emojis -----------------------------------------------------------
// Each server has its own emojis (":fedora:", ":blobcat:"…). The API
// delivers them separately, as a list [{shortcode, url, static_url}], and
// the text only contains ":shortcode:". We replace them with <img>, which
// StyledText can render (even if the image comes from the internet).

function emojiMap(emojis) {
    var map = {};
    if (!emojis) return map;
    for (var i = 0; i < emojis.length; i++) {
        var e = emojis[i];
        if (e && e.shortcode) {
            // static_url: not animated (animated GIFs don't move in Text)
            map[e.shortcode] = e.static_url || e.url || "";
        }
    }
    return map;
}

// Replace :shortcode: with <img> only in text, never inside tags
function emojify(styled, emojis, size) {
    if (!styled || !emojis || emojis.length === 0) return styled || "";
    var map = emojiMap(emojis);
    var px = Math.round(size || 20);
    return styled.split(/(<[^>]*>)/).map(function (part) {
        if (part.charAt(0) === "<") return part;
        return part.replace(/:([A-Za-z0-9_]+):/g, function (m, code) {
            var src = map[code];
            if (!src) return m;
            return '<img src="' + src.replace(/"/g, "%22") + '" width="' + px
                   + '" height="' + px + '" align="middle">';
        });
    }).join("");
}

function escapeText(s) {
    return (s || "").replace(/&/g, "&amp;").replace(/</g, "&lt;")
                    .replace(/>/g, "&gt;").replace(/\n/g, "<br>");
}

// Display name (or other plain text) ready for StyledText, with emojis
function richName(name, emojis, size) {
    return emojify(escapeText(name), emojis, size);
}

// For places that don't support images (titles): strip known
// :shortcode:s and keep the rest of the name
function plainName(name, emojis) {
    var map = emojiMap(emojis);
    var out = (name || "").replace(/:([A-Za-z0-9_]+):/g, function (m, code) {
        return map[code] !== undefined ? "" : m;
    });
    return out.replace(/\s+/g, " ").trim() || (name || "");
}

function processContent(html, emojis, size) {
    if (!html) return "";
    var out = html;

    // 1. Hashtags: <a href="..." class="mention hashtag">#<span>TAG</span></a>
    out = out.replace(
        /<a[^>]*class="[^"]*hashtag[^"]*"[^>]*>#?<span>([^<]+)<\/span><\/a>/gi,
        function (match, tag) {
            return '<a href="hashtag://' + tag + '">#' + tag + '</a>';
        });

    // 2. Mentions: <a href="URL" class="...mention...">@<span>USER</span></a>
    out = out.replace(
        /<a href="([^"]+)"[^>]*class="[^"]*mention[^"]*"[^>]*>@?<span>([^<]+)<\/span><\/a>/gi,
        function (match, url, user) {
            return '<a href="mention://' + encodeURIComponent(url) + '">@' + user + '</a>';
        });

    // 3. Regular links: Mastodon splits the URL into "invisible" and
    //    "ellipsis" spans; keep only the readable part.
    out = out.replace(/<span class="invisible">[^<]*<\/span>/gi, "");
    out = out.replace(/<span class="ellipsis">([^<]*)<\/span>/gi, "$1…");

    // 4. Block structure -> line breaks
    out = out.replace(/<\/p>/gi, "<br><br>");
    out = out.replace(/<\/blockquote>|<\/pre>|<\/ul>|<\/ol>/gi, "<br>");
    out = out.replace(/<li[^>]*>/gi, "• ");
    out = out.replace(/<\/li>/gi, "<br>");

    // 5. Regular links: strip extra attributes (class, rel, target)
    out = out.replace(/<a\s+[^>]*href="([^"]*)"[^>]*>/gi, '<a href="$1">');

    // 6. Drop any tag StyledText doesn't understand
    out = out.replace(/<(?!\/?(a|br|b|i|u|strong|em)[\s>\/])[^>]*>/gi, "");

    // 7. No trailing line breaks
    out = out.replace(/(\s*<br\s*\/?>\s*)+$/i, "");

    // 8. Server custom emojis
    return emojify(decodeEntities(out), emojis, size);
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
    text = text.replace(/&nbsp;/g, " ");
    return decodeEntities(text).trim();
}
