// Runs inside Dark Reader's scope, reusing its color parser and HSL conversion.
// Lite preset: Noctalia takes only near-neutral surfaces/text and blue-purple
// accents; brand colours keep Dark Reader's own softer conversion.
function noctaliaColor(rgb, theme, role) {
    const palette = theme.noctalia;
    if (!palette || theme.mode !== 1 || rgb.a === 0) {
        return null;
    }
    const {h, s, l} = rgbToHSL(rgb);
    const neutral = s < 0.12;
    const accent = !neutral && h >= 180 && h <= 300;
    if (!neutral && !accent) {
        return null; // Leave brand and semantic colours to Dark Reader.
    }
    let color;
    if (role === "background") {
        if (!neutral) {
            return null; // Цветные секции и кнопки сайта движок красит сам.
        }
        const surfaces = ["surface", "surface_container_low", "surface_container", "surface_container_high", "surface_container_highest"];
        const position = Math.min(4, (l > 0.5 ? 1 - l : l) * 8);
        const index = Math.floor(position);
        const from = parseColorWithCache(palette[surfaces[index]]);
        const to = parseColorWithCache(palette[surfaces[Math.min(4, index + 1)]]);
        const fraction = position - index;
        color = {
            r: Math.round(from.r + (to.r - from.r) * fraction),
            g: Math.round(from.g + (to.g - from.g) * fraction),
            b: Math.round(from.b + (to.b - from.b) * fraction),
        };
    } else if (accent) {
        color = parseColorWithCache(palette.primary);
    } else {
        const name = role === "border" ? "outline_variant" : l > 0.25 && l < 0.75 ? "on_surface_variant" : "on_surface";
        color = parseColorWithCache(palette[name]);
    }
    return rgbToString({...color, a: rgb.a ?? 1});
}
