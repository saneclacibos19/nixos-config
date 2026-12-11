// Only the background page connects to the host; web pages cannot request files.
let noctaliaPalette = null;
const noctaliaColorNames = [
    "surface", "on_surface", "on_surface_variant", "surface_container_low",
    "surface_container", "surface_container_high", "surface_container_highest",
    "primary", "on_primary", "primary_container", "outline", "outline_variant",
];

function validNoctaliaPalette(colors) {
    return colors && typeof colors === "object" && noctaliaColorNames.every(
        (name) => typeof colors[name] === "string" && /^#[0-9a-f]{6}$/i.test(colors[name])
    );
}

function noctaliaTheme() {
    if (!noctaliaPalette) {
        return {};
    }
    return {
        mode: 1,
        // Lite preset: цветные элементы сайта движок красит сам, но мягче.
        brightness: 95,
        contrast: 90,
        darkSchemeBackgroundColor: noctaliaPalette.surface,
        darkSchemeTextColor: noctaliaPalette.on_surface,
        selectionColor: noctaliaPalette.primary,
        scrollbarColor: noctaliaPalette.outline,
        noctalia: noctaliaPalette,
    };
}

async function applyNoctaliaPalette(colors) {
    if (!validNoctaliaPalette(colors)) {
        return;
    }
    const palette = Object.fromEntries(noctaliaColorNames.map((name) => [name, colors[name].toLowerCase()]));
    if (JSON.stringify(palette) === JSON.stringify(noctaliaPalette)) {
        return;
    }
    noctaliaPalette = palette;
    TabManager.sendMessage();
    try {
        await browser.storage.local.set({noctaliaPalette: palette});
    } catch (error) {
        console.warn("Noctalia Reader: could not cache palette", error);
    }
}

async function startNoctalia() {
    try {
        const cached = await browser.storage.local.get("noctaliaPalette");
        await applyNoctaliaPalette(cached.noctaliaPalette);
    } catch (error) {
        console.warn("Noctalia Reader: could not read cached palette", error);
    }
    let retryDelay = 1000;
    function reconnect() {
        setTimeout(connect, retryDelay);
        retryDelay = Math.min(retryDelay * 2, 60000);
    }
    function connect() {
        try {
            const port = browser.runtime.connectNative("noctalia_reader");
            port.onMessage.addListener(async (message) => {
                if (validNoctaliaPalette(message?.colors)) {
                    retryDelay = 1000;
                    await applyNoctaliaPalette(message.colors);
                }
            });
            port.onDisconnect.addListener(() => {
                const error = browser.runtime.lastError;
                if (error) {
                    console.warn("Noctalia Reader: native host disconnected", error.message);
                }
                reconnect();
            });
        } catch (error) {
            console.warn("Noctalia Reader: native host unavailable", error);
            reconnect();
        }
    }
    connect();
}
