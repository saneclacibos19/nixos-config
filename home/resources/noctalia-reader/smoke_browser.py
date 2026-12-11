import base64
import http.server
import json
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time


class Marionette:
    def __init__(self, port):
        self.socket = socket.create_connection(("127.0.0.1", port), timeout=30)
        self.socket.settimeout(30)
        self.sequence = 0
        self.read()

    def read(self):
        prefix = b""
        while not prefix.endswith(b":"):
            chunk = self.socket.recv(1)
            if not chunk:
                raise RuntimeError("Marionette disconnected")
            prefix += chunk
        length = int(prefix[:-1])
        data = b""
        while len(data) < length:
            data += self.socket.recv(length - len(data))
        return json.loads(data)

    def command(self, name, parameters=None):
        self.sequence += 1
        data = json.dumps([0, self.sequence, name, parameters or {}]).encode()
        self.socket.sendall(str(len(data)).encode() + b":" + data)
        message = self.read()
        if message[2]:
            raise RuntimeError(f"{name}: {message[2]}")
        result = message[3]
        return result.get("value", result) if isinstance(result, dict) else result

    def js(self, script, args=None):
        return self.command("WebDriver:ExecuteScript", {"script": script, "args": args or [], "newSandbox": True, "sandbox": "default", "line": 1, "filename": "noctalia-test"})


def wait_for(callback, seconds=20):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        result = callback()
        if result:
            return result
        time.sleep(0.2)
    raise AssertionError("Condition timed out")


def check_browser_chrome(browser, colors, root):
    def rgb(name):
        return "rgb(" + ", ".join(str(int(colors[name][i:i + 2], 16)) for i in [1, 3, 5]) + ")"

    browser.js("window.focus(); window.gURLBar.focus();")
    actual = browser.js("""
        const menu = document.querySelector('#contentAreaContextMenu');
        const part = menu.shadowRoot.querySelector('[part~="content"]');
        const w = [...Services.wm.getEnumerator(null)].find(w => w.document.documentURI.includes('places.xhtml'));
        const doc = w.document;
        const list = doc.querySelector('#downloadsListBox');
        list.focus();
        const row = doc.createXULElement('richlistitem');
        row.setAttribute('selected', 'true');
        row.setAttribute('current', 'true');
        const label = doc.createXULElement('label');
        label.setAttribute('value', 'Noctalia test download');
        row.append(label);
        list.append(row);
        const style = selector => w.getComputedStyle(doc.querySelector(selector));
        return {
            urlbarFocus: getComputedStyle(document.querySelector('.urlbar-background')).backgroundColor,
            urlbarText: getComputedStyle(document.querySelector('#urlbar-input')).color,
            urlbarSelection: getComputedStyle(document.querySelector('#urlbar-input'), '::selection').backgroundColor,
            menuBackground: getComputedStyle(part).backgroundColor,
            menuText: getComputedStyle(part).color,
            tooltipAppearance: getComputedStyle(document.querySelector('#aHTMLTooltip')).appearance,
            downloadsAppearance: w.getComputedStyle(list).appearance,
            downloadsBackground: w.getComputedStyle(list).backgroundColor,
            downloadsSelection: w.getComputedStyle(row).backgroundColor,
            downloadsOutline: w.getComputedStyle(row).outlineColor,
            librarySplitter: style('#placesView > splitter').backgroundColor,
            libraryHeaderBackground: style('#placesContentTitle').backgroundColor,
            libraryHeaderText: style('#placesContentTitle').color,
        };
    """)
    print("Browser chrome regression checks:", actual, flush=True)
    main = browser.command("WebDriver:GetWindowHandle")
    for handle in browser.command("WebDriver:GetWindowHandles"):
        if handle != main:
            browser.command("WebDriver:SwitchToWindow", {"handle": handle, "focus": True})
            if browser.js("return document.documentURI.includes('places.xhtml')"):
                shot = browser.command("WebDriver:TakeScreenshot", {"id": None, "full": True})
                (root / "downloads.png").write_bytes(base64.b64decode(shot))
                browser.js("window.PlacesOrganizer.selectLeftPaneBuiltIn('History');")
                wait_for(lambda: browser.js("return !document.querySelector('#placeContent').hidden"))
                shot = browser.command("WebDriver:TakeScreenshot", {"id": None, "full": True})
                (root / "history.png").write_bytes(base64.b64decode(shot))
    browser.command("WebDriver:SwitchToWindow", {"handle": main, "focus": True})
    expected = {
        "urlbarFocus": rgb("surface_container_highest"),
        "urlbarText": rgb("on_surface"), "urlbarSelection": rgb("primary"),
        "menuBackground": rgb("surface"), "menuText": rgb("on_surface"),
        "tooltipAppearance": "none", "downloadsAppearance": "none",
        "downloadsBackground": rgb("surface"),
        "downloadsSelection": rgb("primary_container"),
        "downloadsOutline": rgb("primary"),
        "librarySplitter": rgb("outline_variant"),
        "libraryHeaderBackground": rgb("surface_variant"),
        "libraryHeaderText": rgb("on_surface_variant"),
    }
    failures = {name: {"actual": actual[name], "expected": value} for name, value in expected.items() if actual[name] != value}
    assert not failures, json.dumps(failures, indent=2)


def main():
    bundle = Path(sys.argv[1])
    extension = Path(sys.argv[2])
    root = Path(tempfile.mkdtemp(prefix="noctalia-browser-", dir="/tmp/opencode"))
    print("Artifacts:", root, flush=True)
    home = root / "home"
    profile = home / ".config/zen/1.default"
    chrome = profile / "chrome"
    chrome.mkdir(parents=True)
    palette_css = (Path.home() / ".config/zen/1.default/chrome/noctalia-content.css").read_text()
    colors = dict(re.findall(r"--noctalia-([a-z_]+):\s*(#[0-9a-fA-F]{6});", palette_css))
    for template, output in [("chrome.css.in", "noctalia.css"), ("content.css.in", "noctalia-content.css")]:
        text = re.sub(r"\{\{colors\.([a-z_]+)\.default\.hex\}\}", lambda m: colors[m[1]], (bundle / template).read_text())
        assert "{{colors." not in text
        (chrome / output).write_text(text)
    for output, generated in [("userChrome.css", "noctalia.css"), ("userContent.css", "noctalia-content.css")]:
        (chrome / output).write_text(f'@import url("{(chrome / generated).as_uri()}");')
    registry = home / ".mozilla/native-messaging-hosts"
    registry.mkdir(parents=True)
    shutil.copyfile(bundle / "noctalia_reader.json", registry / "noctalia_reader.json")
    with socket.socket() as available:
        available.bind(("127.0.0.1", 0))
        port = available.getsockname()[1]
    prefs = {
        "marionette.port": port,
        "marionette.log.level": "Info",
        "toolkit.legacyUserProfileCustomizations.stylesheets": True,
        "xpinstall.signatures.required": False,
        "browser.shell.checkDefaultBrowser": False,
        "browser.startup.homepage_override.mstone": "ignore",
        "browser.startup.page": 0,
        "browser.sessionstore.resume_from_crash": False,
        "privacy.resistFingerprinting": False,
        "ui.systemUsesDarkTheme": 1,
        "browser.theme.toolbar-theme": 0,
        "browser.theme.content-theme": 0,
        "dom.security.https_only_mode": False,
    }
    (profile / "user.js").write_text("\n".join(f'user_pref({json.dumps(k)}, {json.dumps(v)});' for k, v in prefs.items()))
    pages = root / "pages"
    pages.mkdir()
    (pages / "index.html").write_text('''<!doctype html><meta charset="utf-8"><link rel="icon" href="data:,"><title>Noctalia test</title>
<style>body{background:white;color:black;font:18px sans-serif;padding:30px}article{background:#eee;padding:30px}a{color:blue}button{background:#2455dd;color:white;border:0;padding:15px}input{background:#eee;color:black;padding:10px}.error{color:red}</style>
<h1>Noctalia Reader</h1><article>Surface <a href="#">Accent link</a> <button>Action</button> <input placeholder="Search"><p class="error">Error</p></article>''')
    handler = lambda *args, **kwargs: http.server.SimpleHTTPRequestHandler(*args, directory=str(pages), **kwargs)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    log = (root / "browser.log").open("w")
    process = subprocess.Popen([shutil.which("zen-beta"), "--headless", "--no-remote", "--profile", str(profile), "--marionette", "--remote-allow-system-access", "about:blank"], env={**os.environ, "HOME": str(home), "MOZ_HEADLESS": "1", "MOZ_REMOTE_ALLOW_SYSTEM_ACCESS": "1"}, stdout=log, stderr=subprocess.STDOUT)
    try:
        def ready():
            if process.poll() is not None:
                raise RuntimeError((root / "browser.log").read_text())
            try:
                with socket.create_connection(("127.0.0.1", port), timeout=0.2):
                    return True
            except OSError:
                return False
        wait_for(ready)
        browser = Marionette(port)
        print("Session:", browser.command("WebDriver:NewSession", {"capabilities": {"acceptInsecureCerts": True}}), flush=True)
        print("Install:", browser.command("Addon:Install", {"path": str(extension), "temporary": False}), flush=True)
        browser.command("Marionette:SetContext", {"value": "chrome"})
        wait_for(lambda: browser.js("const {ExtensionParent}=ChromeUtils.importESModule('resource://gre/modules/ExtensionParent.sys.mjs');return ExtensionParent.GlobalManager.extensionMap.get('noctalia-reader@local')?.backgroundState === 'running'"))
        browser.command("Marionette:SetContext", {"value": "content"})
        browser.command("WebDriver:Navigate", {"url": f"http://127.0.0.1:{server.server_port}/"})
        try:
            wait_for(lambda: browser.js("return document.querySelector('style.darkreader--sync') !== null"))
        except AssertionError:
            print("Page diagnostics:", browser.js("return {styles:[...document.querySelectorAll('style')].map(s=>s.className),url:location.href}"), flush=True)
            browser.command("Marionette:SetContext", {"value": "chrome"})
            print("Extension diagnostics:", browser.js("const p=WebExtensionPolicy.getByID('noctalia-reader@local');return {active:p?.active,origins:p?.allowedOrigins.patterns,private:PrivateBrowsingUtils.isWindowPrivate(window),errors:Services.console.getMessageArray().filter(m=>/noctalia|darkreader|extension/i.test(m.message)).map(m=>m.message).slice(-15)}"), flush=True)
            raise
        expected_bg = "rgb(" + ", ".join(str(int(colors["surface"][i:i+2], 16)) for i in [1, 3, 5]) + ")"
        result = wait_for(lambda: browser.js("return getComputedStyle(document.body).backgroundColor") == expected_bg)
        print("Palette applied:", result, expected_bg, flush=True)
        print("Computed:", browser.js("return Object.fromEntries(['body','article','a','button','input','.error'].map(s=>{const c=getComputedStyle(document.querySelector(s));return [s,{background:c.backgroundColor,color:c.color}]}))"), flush=True)
        screenshot = browser.command("WebDriver:TakeScreenshot", {"id": None, "highlights": [], "full": True})
        (root / "page.png").write_bytes(base64.b64decode(screenshot))
        palette_path = chrome / "noctalia-content.css"
        original = palette_path.read_text()
        palette_path.write_text(original.replace("--noctalia-surface: " + colors["surface"], "--noctalia-surface: #191022").replace("--noctalia-primary: " + colors["primary"], "--noctalia-primary: #aaccee"))
        wait_for(lambda: browser.js("return getComputedStyle(document.body).backgroundColor") == "rgb(25, 16, 34)")
        assert browser.js("return getComputedStyle(document.body, '::selection').backgroundColor") == "rgb(170, 204, 238)", "selection must also follow live palette"
        print("Live palette update passed", flush=True)
        palette_path.write_text(original)
        wait_for(lambda: browser.js("return getComputedStyle(document.body).backgroundColor") == expected_bg)
        browser.command("WebDriver:Navigate", {"url": "about:preferences"})
        wait_for(lambda: browser.js("return document.querySelector('#searchInput') !== null"))
        search = browser.js("const e=document.querySelector('#searchInput');const inner=e.shadowRoot?.querySelector('input')||e;const s=getComputedStyle(inner);return {tag:e.tagName,background:s.backgroundColor,color:s.color,token:getComputedStyle(e).getPropertyValue('--input-text-background-color')}")
        assert search["background"] == "rgb(" + ", ".join(str(int(colors["surface_variant"][i:i+2], 16)) for i in [1, 3, 5]) + ")"
        print("Settings search:", search, flush=True)
        browser.command("Marionette:SetContext", {"value": "chrome"})
        browser.js("window.openDialog('chrome://browser/content/places/places.xhtml', '', 'chrome,toolbar=yes,dialog=no,resizable', 'Downloads');")
        wait_for(lambda: browser.js("return [...Services.wm.getEnumerator(null)].some(w=>w.document.documentURI.includes('places.xhtml')&&w.document.readyState==='complete')"))
        downloads = browser.js("const w=[...Services.wm.getEnumerator(null)].find(w=>w.document.documentURI.includes('places.xhtml'));const e=w.document.documentElement;return {background:w.getComputedStyle(e).backgroundColor,color:w.getComputedStyle(e).color}")
        assert downloads["background"] == expected_bg
        print("Downloads window:", downloads, flush=True)
        check_browser_chrome(browser, colors, root)
        browser.command("WebDriver:DeleteSession")
        browser.socket.close()
        print("Browser smoke test passed", flush=True)
    finally:
        process.terminate()
        try:
            process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()
        server.shutdown()
        log.close()


if __name__ == "__main__":
    main()
