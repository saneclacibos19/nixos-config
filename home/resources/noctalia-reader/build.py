"""Patch only known anchors of the hash-pinned AMO release, then zip deterministically."""

import json
from pathlib import Path
import sys
import zipfile


HERE = Path(__file__).parent
EXTENSION_ID = "noctalia-reader@local"


def replace_once(text, old, new):
    if text.count(old) != 1:
        raise ValueError(f"Upstream patch anchor changed: {old[:100]!r}")
    return text.replace(old, new, 1)


def patch_colors(text):
    for name, role in [("Background", "background"), ("Foreground", "text"), ("Border", "border")]:
        anchor = f"    function _modify{name}Color(rgb, theme) {{\n"
        text = replace_once(text, anchor, anchor + f'''        const noctalia = noctaliaColor(rgb, theme, "{role}");
        if (noctalia !== null) {{
            return noctalia;
        }}
''')
    text = replace_once(text, "        return resultId;\n", "        return resultId + JSON.stringify(theme.noctalia || null);\n")
    return replace_once(text, "    function getBgPole(theme) {", (HERE / "colors.js").read_text() + "\n    function getBgPole(theme) {")


def build(source, output):
    manifest_path = source / "manifest.json"
    manifest = json.loads(manifest_path.read_text())
    if manifest["version"] != "4.9.134":
        raise ValueError("Unreviewed upstream version")
    manifest.update(name="Noctalia Reader", version="4.9.134.2", description="Dark Reader with the system Noctalia palette (local modification).")
    manifest["permissions"].append("nativeMessaging")
    manifest["browser_specific_settings"]["gecko"]["id"] = EXTENSION_ID
    manifest["browser_specific_settings"]["gecko"].pop("update_url", None)
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")

    for name in ["background/index.js", "inject/index.js"]:
        path = source / name
        text = patch_colors(path.read_text())
        if name.startswith("background/"):
            for old, new in [
                ("        fetchNews: true,", "        fetchNews: false,"),
                ("        syncSettings: true,", "        syncSettings: false,"),
                ("        detectDarkTheme: true", "        detectDarkTheme: false"),
                ("\n            isInDarkList ||\n", "\n            (isInDarkList && userSettings.detectDarkTheme) ||\n"),
                ("\n                isInDarkList ||\n", "\n                (isInDarkList && settings.detectDarkTheme) ||\n"),
                ("            const detectorHints = settings.detectDarkTheme", "            theme = {...theme, ...noctaliaTheme()};\n            const detectorHints = settings.detectDarkTheme"),
                ("    Extension.start();", (HERE / "background.js").read_text() + "\n    Extension.start().then(startNoctalia);"),
                ('''    {
        chrome.runtime.onInstalled.addListener(({reason}) => {
            if (reason === "install") {
                chrome.tabs.create({url: getHelpURL()});
            }
        });
        chrome.runtime.setUninstallURL(UNINSTALL_URL);
    }''', "    // Local integration: no welcome tab or uninstall tracking URL."),
            ]:
                text = replace_once(text, old, new)
        else:
            anchor = "        const variableStyleContent = [\n            `:root {`,"
            text = replace_once(text, anchor, anchor + '''
            ...Object.entries(theme.noctalia || {}).map(
                ([name, value]) => `--noctalia-${name}: ${value} !important;`
            ),''')
        path.write_text(text)

    (source / "LICENSE-DarkReader").write_bytes((HERE / "LICENSE-DarkReader").read_bytes())
    output.parent.mkdir(parents=True, exist_ok=True)
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(source.rglob("*")):
            relative = path.relative_to(source)
            if path.is_file() and relative.parts[0] != "META-INF":
                info = zipfile.ZipInfo(relative.as_posix(), (1980, 1, 1, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                archive.writestr(info, path.read_bytes())


if __name__ == "__main__":
    build(Path(sys.argv[1]), Path(sys.argv[2]))
