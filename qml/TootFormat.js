.pragma library
/*
 * Formateo del contenido de los toots.
 *
 * Se ejecuta UNA vez por toot, al meterlo en el modelo, y no cada vez que
 * su delegado se crea al hacer scroll. El resultado es "StyledText" de Qt:
 * un subconjunto de HTML (a, br, b, i, u, strong, em) que se dibuja mucho
 * más rápido que RichText, porque no crea un documento de texto completo
 * por cada toot.
 *
 * Cada tipo de enlace recibe un esquema propio que la vista interpreta:
 *   - hashtag://NOMBRE   -> abrir el timeline del hashtag
 *   - mention://URL      -> abrir el perfil (resolviendo la URL)
 *   - http(s)://...      -> abrir en el navegador
 */

function decodeEntities(text) {
    return text
        .replace(/&#(x?)([0-9a-f]+);/gi, function (m, hex, n) {
            var code = parseInt(n, hex ? 16 : 10);
            // <, > y & se dejan escapados para no crear etiquetas falsas
            if (isNaN(code) || code === 38 || code === 60 || code === 62) return m;
            return String.fromCodePoint ? String.fromCodePoint(code)
                                        : String.fromCharCode(code);
        })
        .replace(/&apos;/g, "'");
}

// --- Emojis personalizados ---------------------------------------------------
// Cada servidor tiene sus propios emojis (":fedora:", ":blobcat:"…). La API
// los entrega aparte, en una lista [{shortcode, url, static_url}], y en el
// texto solo aparece ":shortcode:". Los cambiamos por <img>, que StyledText
// sabe dibujar (también si la imagen viene de internet).

function emojiMap(emojis) {
    var map = {};
    if (!emojis) return map;
    for (var i = 0; i < emojis.length; i++) {
        var e = emojis[i];
        if (e && e.shortcode) {
            // static_url: sin animación (los GIF animados no se mueven en Text)
            map[e.shortcode] = e.static_url || e.url || "";
        }
    }
    return map;
}

// Reemplaza :shortcode: por <img> solo en el texto, nunca dentro de etiquetas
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

// Nombre para mostrar (u otro texto plano) listo para StyledText, con emojis
function richName(name, emojis, size) {
    return emojify(escapeText(name), emojis, size);
}

// Para sitios que no admiten imágenes (títulos): quita los :shortcode:
// conocidos y deja el resto del nombre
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

    // 2. Menciones: <a href="URL" class="...mention...">@<span>USER</span></a>
    out = out.replace(
        /<a href="([^"]+)"[^>]*class="[^"]*mention[^"]*"[^>]*>@?<span>([^<]+)<\/span><\/a>/gi,
        function (match, url, user) {
            return '<a href="mention://' + encodeURIComponent(url) + '">@' + user + '</a>';
        });

    // 3. Enlaces normales: Mastodon parte la URL en spans "invisible" y
    //    "ellipsis"; dejamos solo la parte legible.
    out = out.replace(/<span class="invisible">[^<]*<\/span>/gi, "");
    out = out.replace(/<span class="ellipsis">([^<]*)<\/span>/gi, "$1…");

    // 4. Estructura de bloques -> saltos de línea
    out = out.replace(/<\/p>/gi, "<br><br>");
    out = out.replace(/<\/blockquote>|<\/pre>|<\/ul>|<\/ol>/gi, "<br>");
    out = out.replace(/<li[^>]*>/gi, "• ");
    out = out.replace(/<\/li>/gi, "<br>");

    // 5. Los enlaces normales: quitamos atributos extra (class, rel, target)
    out = out.replace(/<a\s+[^>]*href="([^"]*)"[^>]*>/gi, '<a href="$1">');

    // 6. Fuera cualquier etiqueta que StyledText no entienda
    out = out.replace(/<(?!\/?(a|br|b|i|u|strong|em)[\s>\/])[^>]*>/gi, "");

    // 7. Sin saltos sobrantes al final
    out = out.replace(/(\s*<br\s*\/?>\s*)+$/i, "");

    // 8. Emojis personalizados del servidor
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
