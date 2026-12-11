// ==UserScript==
// @name         Tab Hotkeys
// @include      chrome://browser/content/browser.xhtml
// @include      about:preferences*
// @include      about:settings*
// ==/UserScript==

(function () {
  "use strict";

  const PREFIX = "zen-hotkeys.bindings.";
  const MODIFIER_ONLY = /^(Control|Alt|Shift|Meta|AltGraph|OS)$/;

  // Порядок модификаторов при записи и разборе: Ctrl, Alt, Meta, Shift.
  const MODIFIER_ALIASES = {
    ctrl: "control",
    control: "control",
    alt: "alt",
    option: "alt",
    meta: "meta",
    cmd: "meta",
    command: "meta",
    super: "meta",
    shift: "shift",
  };

  // event.code -> токен. Комбинации сравниваются по физической клавише, чтобы
  // они не зависели от раскладки (ru/en и т.п.).
  const CODE_TOKENS = {
    Comma: "Comma",
    Period: "Period",
    Slash: "Slash",
    Semicolon: "Semicolon",
    Quote: "Quote",
    BracketLeft: "BracketLeft",
    BracketRight: "BracketRight",
    Backslash: "Backslash",
    Backquote: "Backquote",
    Minus: "Minus",
    Equal: "Equal",
    Home: "Home",
    End: "End",
    PageUp: "PageUp",
    PageDown: "PageDown",
    Insert: "Insert",
    Delete: "Delete",
    Space: "Space",
    Tab: "Tab",
    Enter: "Enter",
    Backspace: "Backspace",
    NumpadAdd: "NumAdd",
    NumpadSubtract: "NumSubtract",
    ArrowUp: "Up",
    ArrowDown: "Down",
    ArrowLeft: "Left",
    ArrowRight: "Right",
  };

  const KEY_ALIASES = {
    up: "Up",
    down: "Down",
    left: "Left",
    right: "Right",
    home: "Home",
    end: "End",
    pageup: "PageUp",
    pagedown: "PageDown",
    space: "Space",
    insert: "Insert",
    delete: "Delete",
    del: "Delete",
    tab: "Tab",
    enter: "Enter",
    backspace: "Backspace",
    comma: "Comma",
    period: "Period",
    dot: "Period",
    slash: "Slash",
    semicolon: "Semicolon",
    quote: "Quote",
    bracketleft: "BracketLeft",
    bracketright: "BracketRight",
    backslash: "Backslash",
    backquote: "Backquote",
    minus: "Minus",
    equal: "Equal",
    numadd: "NumAdd",
    numsubtract: "NumSubtract",
  };

  const ACTIONS = [
    {
      id: "prev-tab-in-group",
      label: "Предыдущая вкладка в группе",
      def: "Alt+Left",
      run: () => stepTab(-1),
    },
    {
      id: "next-tab-in-group",
      label: "Следующая вкладка в группе",
      def: "Alt+Right",
      run: () => stepTab(1),
    },
    { id: "new-tab-in-group", label: "Новая вкладка в группе", def: "Alt+T", run: newTabInGroup },
    { id: "duplicate-tab", label: "Клонировать вкладку", def: "Ctrl+Alt+K", run: duplicateTab },
    {
      id: "open-clipboard-url",
      label: "Открыть URL из буфера обмена",
      def: "Ctrl+Alt+V",
      run: openClipboardUrl,
    },
    { id: "close-other-tabs", label: "Закрыть остальные вкладки", def: "Ctrl+Alt+O", run: closeOtherTabs },
    {
      id: "move-to-prev-group",
      label: "Переместить в предыдущую группу",
      def: "Ctrl+Alt+Comma",
      run: () => moveToGroup(-1),
    },
    {
      id: "move-to-next-group",
      label: "Переместить в следующую группу",
      def: "Ctrl+Alt+Period",
      run: () => moveToGroup(1),
    },
    { id: "create-group", label: "Создать группу из выделения", def: "Ctrl+Alt+G", run: createGroup },
    { id: "delete-group", label: "Распустить группу", def: "Ctrl+Alt+U", run: deleteGroup },
    { id: "close-all", label: "Закрыть все вкладки окна", def: "Ctrl+Alt+Q", run: closeAll },
    { id: "close-tab", label: "Закрыть текущую вкладку", def: "Ctrl+Alt+X", run: closeTab },
  ];

  // ---------- разбор и сравнение сочетаний ----------

  function normalizeKey(key) {
    if (!key) return "";
    const lower = key.toLowerCase();
    if (KEY_ALIASES[lower]) return KEY_ALIASES[lower];
    if (/^f([1-9]|1[0-9]|2[0-4])$/.test(lower)) return lower.toUpperCase();
    if (key.length === 1) return key.toUpperCase();
    return key;
  }

  function parseBinding(value) {
    const parts = String(value || "")
      .split("+")
      .map((part) => part.trim())
      .filter(Boolean);
    const mods = { control: false, alt: false, shift: false, meta: false };
    let key = "";
    for (const part of parts) {
      const modifier = MODIFIER_ALIASES[part.toLowerCase()];
      if (modifier) mods[modifier] = true;
      else key = part;
    }
    return { ...mods, key: normalizeKey(key) };
  }

  function formatBinding(binding) {
    const parts = [];
    if (binding.control) parts.push("Ctrl");
    if (binding.alt) parts.push("Alt");
    if (binding.meta) parts.push("Meta");
    if (binding.shift) parts.push("Shift");
    if (binding.key) parts.push(binding.key);
    return parts.join("+");
  }

  function signature(binding) {
    if (!binding.key) return "";
    return [
      binding.control ? 1 : 0,
      binding.alt ? 1 : 0,
      binding.shift ? 1 : 0,
      binding.meta ? 1 : 0,
      binding.key,
    ].join("|");
  }

  function tokenFromCode(code) {
    if (!code) return "";
    if (CODE_TOKENS[code]) return CODE_TOKENS[code];
    if (/^Key[A-Z]$/.test(code)) return code.slice(3);
    if (/^Digit[0-9]$/.test(code)) return code.slice(5);
    if (/^Numpad[0-9]$/.test(code)) return "Num" + code.slice(6);
    if (/^F([1-9]|1[0-9]|2[0-4])$/.test(code)) return code;
    return "";
  }

  function bindingFromEvent(event) {
    const key = tokenFromCode(event.code);
    if (!key) return null;
    const binding = {
      control: event.ctrlKey,
      alt: event.altKey,
      shift: event.shiftKey,
      meta: event.metaKey,
      key,
    };
    // Одно модифицирующее плечо без основной клавиши не считаем сочетанием.
    if (!binding.control && !binding.alt && !binding.meta && !/^F([1-9]|1[0-9]|2[0-4])$/.test(key)) {
      return null;
    }
    return binding;
  }

  // ---------- хранилище привязок ----------

  const prefOf = (action) => PREFIX + action.id;

  const bySignature = new Map();

  function rebuildIndex() {
    bySignature.clear();
    for (const action of ACTIONS) {
      const raw = Services.prefs.getStringPref(prefOf(action), "");
      const binding = parseBinding(raw);
      if (!binding.key) continue;
      bySignature.set(signature(binding), action);
    }
  }

  function seedDefaults() {
    for (const action of ACTIONS) {
      const pref = prefOf(action);
      if (Services.prefs.getPrefType(pref) === Services.prefs.PREF_INVALID) {
        Services.prefs.setStringPref(pref, action.def);
      }
    }
  }

  // ---------- действия во вкладках ----------

  const gb = () => window.gBrowser;
  const currentTab = () => gb()?.selectedTab || null;
  const isFolder = (node) => Boolean(node?.isZenFolder);
  const folderOf = (tab) => (isFolder(tab?.group) ? tab.group : null);
  const tabsOf = (folder) =>
    Array.from(folder?.tabs || folder?.querySelectorAll?.("tab") || []).filter((tab) => !tab.hidden);

  function stepTab(direction) {
    const tab = currentTab();
    if (!tab) return;
    const folder = folderOf(tab);
    const list = folder ? tabsOf(folder) : Array.from(gb().tabs).filter((item) => !item.hidden);
    if (list.length < 2) return;
    const index = list.indexOf(tab);
    if (index < 0) return;
    gb().selectedTab = list[(index + direction + list.length) % list.length];
  }

  function moveIntoFolder(folder, tabs) {
    if (!folder || !tabs.length) return;
    window.gZenFolders?.ungroupTabsFromActiveGroups?.(tabs);
    for (const tab of tabs) {
      if (folder.pinned && !tab.pinned) gb().pinTab(tab);
      else if (!folder.pinned && tab.pinned) gb().unpinTab(tab);
    }
    folder.addTabs(tabs);
    gb().tabContainer?._invalidateCachedTabs?.();
  }

  function newTabInGroup() {
    const tab = currentTab();
    const folder = folderOf(tab);
    const created = gb().addTab("about:newtab", {
      index: tab ? tab._tPos + 1 : gb().tabs.length,
    });
    if (folder) moveIntoFolder(folder, [created]);
  }

  function duplicateTab() {
    const tab = currentTab();
    if (tab) gb().duplicateTab(tab);
  }

  function readClipboardText() {
    try {
      const clipboard = Cc["@mozilla.org/widget/clipboard;1"].getService(Ci.nsIClipboard);
      const transferable = Cc["@mozilla.org/widget/transferable;1"].createInstance(Ci.nsITransferable);
      transferable.init(null);
      transferable.addDataFlavor("text/unicode");
      clipboard.getData(transferable, Ci.nsIClipboard.kGlobalClipboard);
      const data = {};
      transferable.getTransferData("text/unicode", data);
      return data.value?.QueryInterface(Ci.nsISupportsString)?.data || "";
    } catch (error) {
      console.error("[zen-hotkeys] clipboard read failed", error);
      return "";
    }
  }

  function urlFromClipboard(text) {
    const trimmed = String(text || "").trim();
    if (!trimmed) return null;
    if (/^https?:\/\//i.test(trimmed)) {
      try {
        new URL(trimmed);
        return trimmed;
      } catch (_) {
        /* не URL — уйдём в поиск */
      }
    }
    if (!trimmed.includes(" ") && (trimmed.includes(".") || trimmed.startsWith("localhost"))) {
      const candidate = `${trimmed.startsWith("localhost") ? "http" : "https"}://${trimmed}`;
      try {
        new URL(candidate);
        return candidate;
      } catch (_) {
        /* поиск */
      }
    }
    return `https://duckduckgo.com/?q=${encodeURIComponent(trimmed)}`;
  }

  function openClipboardUrl() {
    const url = urlFromClipboard(readClipboardText());
    if (!url) return;
    const tab = currentTab();
    gb().addTab(url, { index: tab ? tab._tPos + 1 : gb().tabs.length });
  }

  function closeOtherTabs() {
    const tab = currentTab();
    if (!tab) return;
    const others = Array.from(gb().tabs).filter((item) => item !== tab);
    if (others.length) gb().removeTabs(others);
  }

  function closeAll() {
    const tabs = Array.from(gb().tabs);
    if (tabs.length) gb().removeTabs(tabs);
  }

  function closeTab() {
    const tab = currentTab();
    if (tab) gb().removeTab(tab);
  }

  function spaceFolders(tab) {
    const workspaceId =
      tab?.getAttribute?.("zen-workspace-id") ||
      document.documentElement.getAttribute("zen-workspace-id") ||
      "";
    const folders = Array.from(document.querySelectorAll("zen-folder"));
    const sameWorkspace = folders.filter(
      (folder) => (folder.getAttribute("zen-workspace-id") || workspaceId) === workspaceId,
    );
    return sameWorkspace.length ? sameWorkspace : folders;
  }

  function moveToGroup(direction) {
    const tab = currentTab();
    if (!tab) return;
    const folders = spaceFolders(tab);
    if (!folders.length) return;
    const current = folderOf(tab);
    let target;
    if (current) {
      const index = folders.indexOf(current);
      if (index < 0) return;
      target = folders[(index + direction + folders.length) % folders.length];
    } else {
      target = direction > 0 ? folders[0] : folders[folders.length - 1];
    }
    if (target && target !== current) moveIntoFolder(target, [tab]);
  }

  function createGroup() {
    if (typeof window.gZenFolders?.createFolder !== "function") return;
    const selected = gb()?.selectedTabs?.length
      ? Array.from(gb().selectedTabs)
      : [currentTab()].filter(Boolean);
    if (!selected.length) return;
    window.gZenFolders.createFolder(selected, {
      insertBefore: selected[0],
      renameFolder: false,
    });
  }

  function deleteGroup() {
    const folder = folderOf(currentTab());
    if (!folder) return;
    window.gZenFolders?.ungroupTabsFromActiveGroups?.(tabsOf(folder));
  }

  // ---------- перехват клавиш ----------

  function onKeyDown(event) {
    if (event.isComposing || event.defaultPrevented) return;
    if (MODIFIER_ONLY.test(event.key)) return;
    // В настройках мода сочетания записываются, а не срабатывают.
    const spec = String(window.gBrowser?.selectedBrowser?.currentURI?.spec || "");
    if (spec.startsWith("about:preferences") || spec.startsWith("about:settings")) return;
    const binding = bindingFromEvent(event);
    if (!binding) return;
    const action = bySignature.get(signature(binding));
    if (!action) return;
    event.preventDefault();
    event.stopPropagation();
    try {
      action.run();
    } catch (error) {
      console.error("[zen-hotkeys]", action.id, error);
    }
  }

  // mozSystemGroup: слушатель получает нажатие раньше страницы и до того, как
  // сайт успеет его обработать, поэтому задержки нет и работает при фокусе в контенте.
  function initBrowser() {
    if (window.__zenHotkeys) return;
    window.__zenHotkeys = true;

    seedDefaults();
    rebuildIndex();

    window.addEventListener("keydown", onKeyDown, { capture: true, mozSystemGroup: true });

    const observer = {
      observe() {
        rebuildIndex();
      },
    };
    Services.prefs.addObserver(PREFIX.slice(0, -1), observer);
    window.addEventListener("unload", () => Services.prefs.removeObserver(PREFIX.slice(0, -1), observer), {
      once: true,
    });
  }

  // ---------- запись сочетаний в настройках мода ----------

  const COLOR_WARN = "#e67e22";
  const COLOR_OK = "#2ecc71";

  function setPref(action, value) {
    Services.prefs.setStringPref(prefOf(action), value);
    rebuildIndex();
  }

  function wireRow(action) {
    const row = document.getElementById(prefOf(action).replaceAll(".", "-"));
    if (!row || row.__zenHotkeysWired) return;
    const input = row.querySelector("input");
    if (!input) return;
    row.__zenHotkeysWired = true;

    input.readOnly = true;
    input.style.cursor = "pointer";
    input.placeholder = "Нажмите сочетание";

    let message = null;
    const setMessage = (text, color) => {
      // Сообщение живёт под полем и не мешает вёрстке Sine.
      if (!message) {
        message = document.createXULElement("description");
        message.style.cssText = "margin:2px 0 6px;font-size:12px;";
        row.after(message);
      }
      message.textContent = text || "";
      message.style.color = color || "";
      message.hidden = !text;
    };

    const conflicts = (binding, exceptId) => {
      for (const other of ACTIONS) {
        if (other.id === exceptId) continue;
        const value = parseBinding(Services.prefs.getStringPref(prefOf(other), ""));
        if (value.key && signature(value) === signature(binding)) return other.label;
      }
      return null;
    };

    const refresh = () => {
      const binding = parseBinding(input.value);
      if (!binding.key) {
        setMessage("Не задано", "");
        return;
      }
      const clash = conflicts(binding, action.id);
      setMessage(clash ? `⚠ Занято: ${clash}` : "Del — очистить", clash ? COLOR_WARN : "");
    };

    input.addEventListener("focus", () => setMessage("Нажмите сочетание, Esc — отмена", ""));
    input.addEventListener("blur", refresh);

    input.addEventListener("keydown", (event) => {
      if (event.key === "Tab") return;
      event.preventDefault();
      event.stopPropagation();

      if (event.key === "Escape") {
        refresh();
        input.blur();
        return;
      }
      if (event.key === "Delete" || event.key === "Backspace") {
        setPref(action, "");
        input.value = "";
        setMessage("Очищено", "");
        return;
      }

      const binding = bindingFromEvent(event);
      if (!binding) {
        setMessage("Нужна клавиша с модификатором", COLOR_WARN);
        return;
      }

      const value = formatBinding(binding);
      const clash = conflicts(binding, action.id);
      setPref(action, value);
      input.value = value;
      setMessage(clash ? `⚠ Занято: ${clash}` : "Сохранено", clash ? COLOR_WARN : COLOR_OK);
    });

    refresh();
  }

  function initSettings() {
    if (window.__zenHotkeysSettings) return;
    window.__zenHotkeysSettings = true;
    const wireAll = () => ACTIONS.forEach(wireRow);
    wireAll();
    const observer = new MutationObserver(wireAll);
    observer.observe(document.documentElement, { childList: true, subtree: true });
    window.addEventListener("unload", () => observer.disconnect(), { once: true });
  }

  // ---------- выбор контекста ----------

  // Крючок для теста (node): отдаём чистые функции и дальше не инициализируемся.
  if (typeof globalThis.__zenHotkeysSelfTest === "function") {
    globalThis.__zenHotkeysSelfTest({ parseBinding, formatBinding, bindingFromEvent, signature, urlFromClipboard });
    return;
  }

  const href = String(document.location?.href || "");
  if (/^about:(preferences|settings)/.test(href)) initSettings();
  else initBrowser();
})();
