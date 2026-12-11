// Проверка чистых функций мода: разбор/формат сочетаний, сопоставление клавиш,
// нормализация буфера обмена. Запуск: node test.mjs
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const code = readFileSync(new URL("./zen-hotkeys.uc.js", import.meta.url), "utf8");

let api;
const sandbox = {
  globalThis: { __zenHotkeysSelfTest: (value) => (api = value) },
  window: {},
  document: {},
  console,
  Services: {},
  Cc: {},
  Ci: {},
  URL,
  encodeURIComponent,
};
sandbox.globalThis.__zenHotkeysSelfTest = (value) => (api = value);
vm.runInNewContext(code, sandbox, { filename: "zen-hotkeys.uc.js" });
assert.ok(api, "self-test hook is exposed");

const { parseBinding, formatBinding, bindingFromEvent, signature, urlFromClipboard } = api;

// Разбор и нормализация записи.
assert.deepEqual(
  { ...parseBinding("ctrl+alt+k") },
  { control: true, alt: true, shift: false, meta: false, key: "K" },
);
assert.equal(formatBinding(parseBinding("ctrl + alt + K")), "Ctrl+Alt+K");
assert.equal(formatBinding(parseBinding("Alt+comma")), "Alt+Comma");
assert.equal(formatBinding(parseBinding("shift+f5")), "Shift+F5");
assert.equal(formatBinding(parseBinding("")), "");
assert.equal(signature(parseBinding("Alt+Left")), signature(parseBinding("alt+left")));
assert.notEqual(signature(parseBinding("Alt+Left")), signature(parseBinding("Ctrl+Alt+Left")));

// Запись по физическому коду клавиши, а не по символу.
const event = (code, mods = []) => ({
  code,
  ctrlKey: mods.includes("ctrl"),
  altKey: mods.includes("alt"),
  shiftKey: mods.includes("shift"),
  metaKey: mods.includes("meta"),
});
assert.equal(formatBinding(bindingFromEvent(event("ArrowLeft", ["alt"]))), "Alt+Left");
assert.equal(formatBinding(bindingFromEvent(event("Comma", ["ctrl", "alt"]))), "Ctrl+Alt+Comma");
assert.equal(formatBinding(bindingFromEvent(event("KeyK", ["ctrl", "alt"]))), "Ctrl+Alt+K");
assert.equal(bindingFromEvent(event("KeyK", [])), null, "голую клавишу не перехватываем");
assert.equal(bindingFromEvent(event("ControlLeft", ["ctrl"])), null, "только модификатор — не сочетание");
assert.equal(bindingFromEvent(event("F5", [])).key, "F5");

// Буфер обмена: URL, домен без схемы, произвольный текст.
assert.equal(urlFromClipboard("https://example.com/a"), "https://example.com/a");
assert.equal(urlFromClipboard("  example.com  "), "https://example.com");
assert.equal(urlFromClipboard("localhost:3000"), "http://localhost:3000");
assert.equal(urlFromClipboard(""), null);
assert.match(urlFromClipboard("привет мир"), /^https:\/\/duckduckgo\.com\/\?q=/);

console.log("ok: zen-hotkeys");
