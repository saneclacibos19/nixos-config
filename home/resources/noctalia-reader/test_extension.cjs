const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

async function main() {
    const upstream = fs.readFileSync(path.join(process.argv[2], "inject/index.js"), "utf8");
    const helpers = upstream.slice(upstream.indexOf("    function rgbToHSL("), upstream.indexOf("    function rgbToHexString("));
    assert(helpers.includes("function rgbToString"));
    const parseHex = (hex) => ({r: parseInt(hex.slice(1, 3), 16), g: parseInt(hex.slice(3, 5), 16), b: parseInt(hex.slice(5, 7), 16)});
    const context = vm.createContext({parseColorWithCache: parseHex});
    vm.runInContext(helpers + fs.readFileSync(path.join(__dirname, "colors.js"), "utf8"), context);
    const colors = {
        surface: "#101020", on_surface: "#eeeeff", on_surface_variant: "#bbbbee",
        surface_container_low: "#181830", surface_container: "#202040",
        surface_container_high: "#282850", surface_container_highest: "#303060",
        primary: "#aaaaff", on_primary: "#101020", primary_container: "#303080",
        outline: "#8080aa", outline_variant: "#404060",
    };
    const theme = {mode: 1, noctalia: colors};
    const map = (rgb, role, value = theme) => context.noctaliaColor(rgb, value, role);
    assert.equal(map({r: 255, g: 255, b: 255}, "background"), "rgb(16, 16, 32)");
    assert.equal(map({r: 0, g: 0, b: 0}, "background"), "rgb(16, 16, 32)");
    assert.equal(map({r: 128, g: 128, b: 128}, "background"), "rgb(48, 48, 96)");
    assert.equal(map({r: 0, g: 0, b: 0}, "text"), "rgb(238, 238, 255)");
    assert.equal(map({r: 128, g: 128, b: 128}, "text"), "rgb(187, 187, 238)");
    assert.equal(map({r: 0, g: 80, b: 255}, "text"), "rgb(170, 170, 255)");
    assert.equal(map({r: 0, g: 80, b: 255}, "background"), null, "brand-coloured surfaces stay with upstream");
    assert.equal(map({r: 120, g: 140, b: 170}, "background"), null, "muted brand tints are not neutral");
    assert.equal(map({r: 20, g: 20, b: 22}, "background"), "rgb(21, 21, 43)", "dark chrome counts as a neutral surface");
    assert.equal(map({r: 128, g: 128, b: 128, a: 0.3}, "border"), "rgba(64, 64, 96, 0.3)");
    for (const rgb of [{r: 255, g: 0, b: 0}, {r: 0, g: 160, b: 0}, {r: 255, g: 200, b: 0}]) {
        assert.equal(map(rgb, "background"), null, "semantic colors stay with upstream");
    }
    assert.equal(map({r: 0, g: 0, b: 0}, "text", {mode: 0, noctalia: colors}), null);
    assert.equal(map({r: 0, g: 0, b: 0}, "text", {mode: 1}), null);
    assert.equal(map({r: 0, g: 0, b: 0, a: 0}, "background"), null);

    const emitted = vm.createContext({theme, neutralBackgroundColor: "#101020", neutralTextColor: "#eeeeff", selectionColors: null});
    const variables = upstream.slice(upstream.indexOf("        const variableStyleContent = ["), upstream.indexOf("        const variableSheet ="));
    vm.runInContext("var _a, _b;\n" + variables + "globalThis.css = variableStyleContent;", emitted);
    assert(emitted.css.includes(`--noctalia-primary: ${colors.primary} !important;`), "dynamic stylesheet must expose live accent tokens");
    const cache = upstream.slice(upstream.indexOf("    const rgbCacheKeys ="), upstream.indexOf("    function modifyColorWithCache("));
    vm.runInContext(cache, emitted);
    assert.notEqual(emitted.getCacheId({r: 0, g: 0, b: 0}, theme), emitted.getCacheId({r: 0, g: 0, b: 0}, {...theme, noctalia: {...colors, primary: "#aabbcc"}}), "accent-only changes must invalidate the color cache");

    let updates = 0;
    let saved = null;
    let retries = [];
    let port;
    const bridge = vm.createContext({
        console,
        setTimeout: (callback, delay) => retries.push({callback, delay}),
        TabManager: {sendMessage: () => updates++},
        browser: {
            storage: {local: {get: async () => ({noctaliaPalette: colors}), set: async (value) => saved = value}},
            runtime: {connectNative: (name) => {
                assert.equal(name, "noctalia_reader");
                port = {onMessage: {addListener: (f) => port.receive = f}, onDisconnect: {addListener: (f) => port.close = f}};
                return port;
            }},
        },
    });
    vm.runInContext(fs.readFileSync(path.join(__dirname, "background.js"), "utf8"), bridge);
    await bridge.startNoctalia();
    assert.equal(updates, 1, "cached palette applied before native host responds");
    assert.equal(bridge.noctaliaTheme().darkSchemeBackgroundColor, colors.surface);
    assert.equal(bridge.noctaliaTheme().brightness, 95, "lite preset softens brightness");
    assert.equal(bridge.noctaliaTheme().contrast, 90, "lite preset softens contrast");
    assert.equal(bridge.noctaliaTheme().selectionColor, colors.primary);
    await port.receive({colors: {surface: "#123456"}});
    assert.equal(updates, 1, "incomplete palette ignored");
    await port.receive({colors: {...colors, primary: "red; background:url(https://example.invalid)"}});
    assert.equal(updates, 1, "non-hex values ignored");
    await port.receive({colors: {...colors, primary: "#aabbcc"}});
    assert.equal(updates, 2);
    assert.equal(saved.noctaliaPalette.primary, "#aabbcc");
    await port.receive({colors: {...colors, primary: "#aabbcc"}});
    assert.equal(updates, 2, "unchanged palettes do not recolor all tabs");
    port.close();
    assert.equal(retries[0].delay, 1000);
    retries[0].callback();
    port.close();
    assert.equal(retries[1].delay, 2000);
    assert.equal(bridge.noctaliaTheme().noctalia.primary, "#aabbcc", "disconnect retains last good palette");

    const background = fs.readFileSync(path.join(process.argv[2], "background/index.js"), "utf8");
    const settings = {enabledByDefault: true, detectDarkTheme: false, enabledFor: [], disabledFor: []};
    const site = vm.createContext({
        isLocalFile: () => false, isPDF: () => false,
        isInListOptimized: (url, list) => list.includes("example.com"),
        UserStorage: {settings}, ConfigManager: {isURLInDarkList: () => true},
        getURLHostOrProtocol: () => "example.com",
        _a: {
            getActiveTabInfo: async () => ({url: "https://example.com"}),
            changeSettings: (value) => Object.assign(settings, value),
        },
    });
    vm.runInContext(background.slice(background.indexOf("    function isURLEnabled("), background.indexOf("    function isLocalFile(")), site);
    const enabled = () => site.isURLEnabled("https://example.com", settings, {isProtected: false, isInDarkList: true, isDarkThemeDetected: true});
    assert.equal(enabled(), true, "native dark sites must also receive Noctalia colors");
    const toggle = background.slice(background.indexOf("        static async toggleActiveTab()"), background.indexOf("        static onAppToggle()"));
    vm.runInContext("globalThis.Toggle = class {" + toggle + "}", site);
    await site.Toggle.toggleActiveTab();
    assert.equal(enabled(), false, "per-site toggle must disable native dark sites too");
    await site.Toggle.toggleActiveTab();
    assert.equal(enabled(), true, "per-site toggle restores recoloring");
    console.log("Noctalia color mapping and native bridge tests passed");
}

main().catch((error) => { console.error(error); process.exitCode = 1; });
