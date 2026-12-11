{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # ── zen ──
  # Zen держит профили в ~/.config/zen; туда же пишет тему browser-theme.nix.
  chromeDir = "${config.xdg.configHome}/zen/1.default/chrome";

  # Свой Sine-мод с хоткеями вкладок: исходники лежат рядом, в resources/zen-hotkeys.
  # Привязки клавиш мод хранит в prefs.js и записывает их из своих настроек в браузере.
  hotkeysMod = ./resources/zen-hotkeys;

  # mods.json Sine переписывает сам, поэтому его нельзя делать ссылкой на
  # /nix/store: раскладываем копии при активации, помечая мод как свой (no-updates).
  sineModsDir = "${chromeDir}/sine-mods";

  hotkeysInstall = pkgs.writeShellScript "zen-hotkeys-install" ''
    set -eu

    modsFile=${lib.escapeShellArg "${sineModsDir}/mods.json"}

    # Прежний мод-замена (Zen Browser Utilities) больше не нужен.
    if [ -d ${lib.escapeShellArg "${sineModsDir}/zen-browser-utilities"} ]; then
      rm -rf ${lib.escapeShellArg "${sineModsDir}/zen-browser-utilities"}
    fi

    modDir=${lib.escapeShellArg "${sineModsDir}/zen-hotkeys"}
    mkdir -p "$modDir"
    install -m 644 \
      ${hotkeysMod}/theme.json \
      ${hotkeysMod}/preferences.json \
      ${hotkeysMod}/zen-hotkeys.uc.js \
      "$modDir/"

    [ -f "$modsFile" ] || echo '{}' > "$modsFile"

    ${pkgs.jq}/bin/jq \
      --arg id zen-hotkeys \
      --slurpfile theme "$modDir/theme.json" '
        del(.["zen-browser-utilities"])
        | .[$id] = ($theme[0]
          | .id = $id
          | .enabled = true
          | ."no-updates" = true
          # Sine грузит скрипты мода только с origin "store".
          | .origin = "store"
          | .preferences = "preferences.json"
          | del(.readme))
      ' "$modsFile" > "$modsFile.tmp"
    mv "$modsFile.tmp" "$modsFile"
  '';
  # ── browser-theme ──
  # Плейсхолдер Noctalia: при смене обоев или палитры подставляется HEX текущего цвета
  c = name: "{{colors.${name}.default.hex}}";

  # Дизайн-токены Firefox. Ими красятся меню, боковая панель, about:-страницы,
  # кнопки и чекбоксы, поэтому один блок идёт и в интерфейс, и во внутренние страницы
  tokens = ''
    --background-color-canvas: ${c "surface"} !important;
    --background-color-box: ${c "surface_container_high"} !important;
    --background-color-overlay: ${c "surface_container_high"} !important;
    --text-color: ${c "on_surface"} !important;
    --text-color-deemphasized: ${c "on_surface_variant"} !important;
    --text-color-disabled: ${c "on_surface_variant"} !important;
    --border-color: ${c "outline_variant"} !important;
    --border-color-card: ${c "outline_variant"} !important;
    --border-color-interactive: ${c "outline"} !important;
    --input-text-background-color: ${c "surface_variant"} !important;
    --input-text-background-color-disabled: ${c "surface_container"} !important;
    --input-text-color: ${c "on_surface"} !important;
    --input-text-color-disabled: ${c "on_surface_variant"} !important;
    --input-text-border-color: ${c "outline_variant"} !important;
    --background-color-list-item-hover: ${c "surface_container_highest"} !important;
    --color-accent-primary: ${c "primary"} !important;
    --color-accent-primary-hover: ${c "primary"} !important;
    --color-accent-primary-active: ${c "primary"} !important;
    --color-accent-primary-selected: ${c "primary"} !important;
    --focus-outline-color: ${c "primary"} !important;
    --link-color: ${c "primary"} !important;
    --link-color-hover: ${c "primary"} !important;
    --button-background-color: ${c "surface_variant"} !important;
    --button-background-color-hover: ${c "surface_container_highest"} !important;
    --button-background-color-active: ${c "surface_container_highest"} !important;
    --button-text-color: ${c "on_surface"} !important;
    --button-background-color-primary: ${c "primary"} !important;
    --button-background-color-primary-hover: ${c "primary"} !important;
    --button-background-color-primary-active: ${c "primary"} !important;
    --button-text-color-primary: ${c "on_primary"} !important;
    --in-content-page-background: ${c "surface"} !important;
    --in-content-page-color: ${c "on_surface"} !important;
    --in-content-text-color: ${c "on_surface"} !important;
    --in-content-box-background: ${c "surface_container_high"} !important;
    --in-content-box-border-color: ${c "outline_variant"} !important;
    --in-content-box-info-background: ${c "surface_variant"} !important;
    --in-content-button-background: ${c "surface_variant"} !important;
    --in-content-button-background-hover: ${c "surface_container_highest"} !important;
    --in-content-item-hover: ${c "surface_container_highest"} !important;
    --in-content-item-selected: ${c "primary"} !important;
    --in-content-item-selected-text: ${c "on_primary"} !important;
    --in-content-accent-color: ${c "primary"} !important;
    --in-content-category-text-selected: ${c "primary"} !important;
    --in-content-category-text-selected-active: ${c "primary"} !important;
    --in-content-border-focus: ${c "primary"} !important;
    --in-content-border-active: ${c "primary"} !important;
    --toolbarbutton-icon-fill-attention: ${c "primary"} !important;
    --tab-attention-icon-color: ${c "primary"} !important;
    --uc-accent: ${c "primary"} !important;
    --in-content-primary-button-background: ${c "primary"} !important;
    --in-content-primary-button-text-color: ${c "on_primary"} !important;
    --in-content-link-color: ${c "primary"} !important;
    --in-content-focus-outline-color: ${c "primary"} !important;
    --checkbox-checked-bgcolor: ${c "primary"} !important;
    --checkbox-checked-color: ${c "on_primary"} !important;
    --checkbox-checked-border-color: ${c "primary"} !important;
    --sidebar-background-color: ${c "surface"} !important;
    --sidebar-text-color: ${c "on_surface"} !important;
    --sidebar-border-color: ${c "outline_variant"} !important;
    --panel-background: ${c "surface"} !important;
    --panel-background-color: ${c "surface"} !important;
    --panel-text-color: ${c "on_surface"} !important;
    --popup-background-color: ${c "surface"} !important;
    --popup-border-color: ${c "outline_variant"} !important;
    --panel-color: ${c "on_surface"} !important;
    --panel-border-color: ${c "outline_variant"} !important;
    --panel-separator-color: ${c "outline_variant"} !important;
    --panel-item-hover-bgcolor: ${c "surface_container_highest"} !important;
    --arrowpanel-background: ${c "surface"} !important;
    --arrowpanel-color: ${c "on_surface"} !important;
    --arrowpanel-border-color: ${c "outline_variant"} !important;
    accent-color: ${c "primary"} !important;
    scrollbar-color: ${c "outline"} ${c "surface"} !important;
  '';

  noctaliaChrome = pkgs.writeText "zen-noctalia.css" ''
    :root, :host {
      ${tokens}
      --lwt-accent-color: ${c "surface"} !important;
      --lwt-text-color: ${c "on_surface"} !important;
      --toolbar-bgcolor: ${c "surface"} !important;
      --toolbar-color: ${c "on_surface"} !important;
      --toolbar-field-background-color: ${c "surface_variant"} !important;
      --toolbar-field-color: ${c "on_surface"} !important;
      --toolbar-field-text-color: ${c "on_surface"} !important;
      --toolbar-field-background-color-focus: ${c "surface_container_highest"} !important;
      --toolbar-field-text-color-focus: ${c "on_surface"} !important;
      --toolbar-field-border-color: ${c "outline_variant"} !important;
      --toolbar-field-border-color-focus: ${c "primary"} !important;
      --chrome-content-separator-color: ${c "outline_variant"} !important;
      --tab-selected-bgcolor: ${c "surface_container_highest"} !important;
      --tabpanel-background-color: ${c "surface"} !important;
      --autocomplete-popup-background: ${c "surface"} !important;
      --autocomplete-popup-color: ${c "on_surface"} !important;
      --autocomplete-popup-highlight-background: ${c "surface_container_highest"} !important;

      /* Zen красит окно своими токенами (#171717, #1b1b1b, #202020): родные
         токены Firefox до этих мест не доходят. Поле адресной строки Zen
         объявляет с !important, пользовательский стиль его не перебивает. */
      --zen-main-browser-background: ${c "surface"} !important;
      --zen-main-browser-background-toolbar: ${c "surface"} !important;
      --zen-themed-toolbar-bg-transparent: ${c "surface"} !important;
      --zen-browser-content-background: ${c "surface"} !important;
      /* Метка действия в подсказках — системный LinkText, то есть циан. */
      --urlbarview-text-color-action: ${c "primary"} !important;
    }

    /* Всё окно, включая зазор между боковой панелью и страницей */
    #main-window,
    #browser,
    #tabbrowser-tabbox,
    #tabbrowser-tabpanels,
    #appcontent,
    #sidebar-wrapper,
    #sidebar-box,
    #sidebar-header,
    #sidebar-main,
    #sidebar-splitter,
    #browser-border-start,
    #browser-border-end,
    #navigator-toolbox,
    #titlebar,
    #TabsToolbar,
    #tabbrowser-tabs,
    #nav-bar,
    #PersonalToolbar,
    #urlbar-container {
      background-color: ${c "surface"} !important;
      color: ${c "on_surface"} !important;
      border-color: ${c "outline_variant"} !important;
    }

    /* Разделитель боковой панели Zen рисует своим акцентом, не палитрой. */
    #zen-sidebar-splitter {
      background-color: ${c "outline_variant"} !important;
    }

    /* Библиотека/загрузки — отдельное XUL-окно с системным фоном Window. */
    @-moz-document url("chrome://browser/content/places/places.xhtml") {
      :root, #placesView, #placesToolbar, #placesList, #placeContent,
      #downloadsListBox, #detailsPane, #contentView {
        background-color: ${c "surface"} !important;
        color: ${c "on_surface"} !important;
        border-color: ${c "outline_variant"} !important;
      }

      /* Нативный listbox рисует Field поверх CSS-фона. */
      #downloadsListBox {
        appearance: none !important;
      }

      #placesView > splitter {
        background-color: ${c "outline_variant"} !important;
        border: none !important;
      }

      treecol, .tree-columnpicker-button {
        background-color: ${c "surface_variant"} !important;
        color: ${c "on_surface_variant"} !important;
        border-color: ${c "outline_variant"} !important;
        box-shadow: inset 0 -1px ${c "outline_variant"} !important;
      }

      treecol:hover, .tree-columnpicker-button:hover {
        background-color: ${c "surface_container_highest"} !important;
      }

      treechildren::-moz-tree-row(selected),
      #downloadsListBox > richlistitem[selected] {
        background-color: ${c "primary_container"} !important;
      }

      treechildren::-moz-tree-cell-text(selected),
      treechildren::-moz-tree-image(selected),
      treechildren::-moz-tree-twisty(selected),
      #downloadsListBox > richlistitem[selected] {
        color: ${c "on_primary_container"} !important;
      }

      treechildren::-moz-tree-row(current, focus),
      #downloadsListBox > richlistitem[current] {
        outline-color: ${c "primary"} !important;
      }
    }

    /* Shadow DOM берёт локальные --panel-*, а не унаследованные токены :root. */
    menupopup::part(content),
    panel::part(content),
    menupopup,
    panel,
    panelview,
    .panel-subview-body,
    #appMenu-popup,
    .panel-arrowcontent,
    .urlbarView,
    .urlbarView-body-outer {
      --panel-background: ${c "surface"} !important;
      --panel-color: ${c "on_surface"} !important;
      --panel-background-color: ${c "surface"} !important;
      --panel-text-color: ${c "on_surface"} !important;
      --panel-border-color: ${c "outline_variant"} !important;
      --panel-separator-color: ${c "outline_variant"} !important;
      background-color: ${c "surface"} !important;
      color: ${c "on_surface"} !important;
    }

    menu:hover,
    menuitem:hover,
    menuitem[_moz-menuactive="true"],
    menu[_moz-menuactive="true"] {
      background-color: ${c "surface_container_highest"} !important;
      color: ${c "on_surface"} !important;
    }

    .tabbrowser-tab:hover .tab-background:not([selected="true"]) {
      background-color: ${c "surface_variant"} !important;
    }

    .tab-background[selected="true"] {
      background-color: ${c "surface_container_highest"} !important;
    }

    .tab-line[selected="true"] {
      background-color: ${c "primary"} !important;
    }

    /* Панель поиска по странице, всплывающие подсказки и строка статуса ссылок */
    findbar,
    tooltip,
    #statuspanel-label {
      background-color: ${c "surface"} !important;
      color: ${c "on_surface"} !important;
      border-color: ${c "outline_variant"} !important;
    }

    /* Иначе GTK рисует чёрный tooltip поверх заданного CSS-фона. */
    tooltip {
      appearance: none !important;
    }

    /* Выбранная строка в подсказках адресной строки: Zen красит её системными
       SelectedItem/SelectedItemText, а подписи внутри задают цвет сами, так что
       наследования от строки им не хватает. */
    .urlbarView-row[selected],
    .urlbarView-row[selected] > .urlbarView-row-inner {
      background-color: ${c "primary"} !important;
    }

    .urlbarView-row[selected] .urlbarView-title,
    .urlbarView-row[selected] .urlbarView-url,
    .urlbarView-row[selected] .urlbarView-action,
    .urlbarView-row[selected] .urlbarView-title-separator,
    .urlbarView-row[selected] .urlbarView-secondary,
    .urlbarView-row[selected] .urlbarView-favicon,
    /* Совпавший кусок запроса Firefox подсвечивает жирным своим цветом. */
    .urlbarView-row[selected] .urlbarView-title *,
    .urlbarView-row[selected] .urlbarView-url * {
      color: ${c "on_primary"} !important;
    }

    ::selection {
      background-color: ${c "primary"} !important;
      color: ${c "on_primary"} !important;
    }
  '';

  # userContent: внутренние страницы (about:preferences, about:addons, панели
  # боковой панели) и скроллбары на всех сайтах
  noctaliaContent = pkgs.writeText "zen-noctalia-content.css" ''
    @-moz-document url-prefix("about:"), url-prefix("chrome:") {
      :root, :host {
        ${tokens}
      }

      /* :root совпадает и с корнем chrome:// SVG: фон превращает иконку
         в квадрат, а color перекрывает её контекстный цвет. Только страницы. */
      html, body {
        background-color: ${c "surface"} !important;
        color: ${c "on_surface"} !important;
      }
    }

    /* Новая вкладка: свои переменные --newtab-* (имена сверены с Firefox 156) */
    @-moz-document url("about:newtab"), url("about:home"), url("about:privatebrowsing") {
      :root, body {
        --newtab-background-color: ${c "surface"} !important;
        --newtab-background-color-secondary: ${c "surface_container_high"} !important;
        --newtab-background-card: ${c "surface_container_high"} !important;
        --newtab-layout-panel-background: ${c "surface_container_high"} !important;
        --newtab-weather-background-color: ${c "surface_container_high"} !important;
        --newtab-card-placeholder-background-color: ${c "surface_variant"} !important;
        --newtab-border-color: ${c "outline_variant"} !important;
        --newtab-text-primary-color: ${c "on_surface"} !important;
        --newtab-text-secondary-color: ${c "on_surface_variant"} !important;
        --newtab-contextual-text-primary-color: ${c "on_surface"} !important;
        --newtab-contextual-text-secondary-color: ${c "on_surface_variant"} !important;
        --newtab-wordmark-color: ${c "on_surface"} !important;
        --newtab-element-hover-color: ${c "surface_container_highest"} !important;
        --newtab-element-active-color: ${c "surface_container_highest"} !important;
        --newtab-element-secondary-color: ${c "surface_variant"} !important;
        --newtab-element-secondary-hover-color: ${c "surface_container_highest"} !important;
        --newtab-element-secondary-active-color: ${c "surface_container_highest"} !important;
        --newtab-button-background: ${c "surface_variant"} !important;
        --newtab-button-hover-background: ${c "surface_container_highest"} !important;
        --newtab-button-active-background: ${c "surface_container_highest"} !important;
        --newtab-button-focus-background: ${c "surface_container_highest"} !important;
        --newtab-button-static-background: ${c "surface_variant"} !important;
        --newtab-button-static-hover-background: ${c "surface_container_highest"} !important;
        --newtab-button-static-active-background: ${c "surface_container_highest"} !important;
        --newtab-button-static-focus-background: ${c "surface_container_highest"} !important;
        --newtab-button-secondary-color: ${c "on_surface"} !important;
        --newtab-primary-action-background: ${c "primary"} !important;
        --newtab-primary-action-background-dimmed: ${c "primary_container"} !important;
        --newtab-primary-element-text-color: ${c "on_primary"} !important;
        --newtab-primary-element-active-color: ${c "primary"} !important;
      }
    }

    /* Единая палитра для Oloxa, акцентов страниц и Noctalia Reader. */
    :root {
      ${pkgs.lib.concatMapStrings (n: "--noctalia-${n}: ${c n};\n") [
        "primary"
        "on_primary"
        "primary_container"
        "on_primary_container"
        "secondary"
        "on_secondary"
        "secondary_container"
        "on_secondary_container"
        "tertiary"
        "on_tertiary"
        "tertiary_container"
        "on_tertiary_container"
        "error"
        "on_error"
        "error_container"
        "on_error_container"
        "background"
        "on_background"
        "surface"
        "on_surface"
        "surface_variant"
        "on_surface_variant"
        "surface_container_lowest"
        "surface_container_low"
        "surface_container"
        "surface_container_high"
        "surface_container_highest"
        "outline"
        "outline_variant"
        "shadow"
        "inverse_surface"
      ]}
    }

    /* Сайты: только акценты, без подмены фона, чтобы не ломать вёрстку */
    :root {
      scrollbar-color: var(--noctalia-outline) var(--noctalia-surface) !important;
      accent-color: var(--noctalia-primary) !important;
      caret-color: var(--noctalia-primary);
    }

    ::selection {
      background-color: var(--noctalia-primary) !important;
      color: var(--noctalia-on_primary) !important;
    }

    :focus-visible {
      outline-color: var(--noctalia-primary) !important;
    }
  '';

  # Абсолютные пути: Noctalia раскрывает $XDG_*, а $HOME в шаблоне не раскрывается.
  zenChrome = "${config.xdg.configHome}/zen/1.default/chrome";
in
lib.mkMerge [
  {
    # Zen — единственный браузер: дефолт для ссылок и HTML (раньше это делал LibreWolf)
    xdg.mimeApps = {
      enable = true;
      defaultApplications = {
        "x-scheme-handler/http" = [ "zen-beta.desktop" ];
        "x-scheme-handler/https" = [ "zen-beta.desktop" ];
        "text/html" = [ "zen-beta.desktop" ];
        "application/xhtml+xml" = [ "zen-beta.desktop" ];
      };
    };

    programs.zen-browser = {
      enable = true;
      # Версия Gecko, а не Zen: по ней hm берёт языковые пакеты с releases.mozilla.org
      release = "161.0";
      languagePacks = [
        "ru"
        "en-US"
      ];

      policies = {
        RequestedLocales = [
          "ru"
          "en-US"
        ];

        SearchEngines = {
          # В LibreWolf поисковик ddg был переименован в «DuckDuckGo No-AI»; в Zen это обычный DuckDuckGo.
          Default = "DuckDuckGo";
          Remove = [
            "Bing"
            "Википедия (ru)"
            "Startpage"
            "Mojeek"
          ];
          Add = [
            {
              Name = "Nix Packages";
              URLTemplate = "https://search.nixos.org/packages?query={searchTerms}";
              Method = "GET";
              Alias = "np";
              IconURL = "https://nixos.org/favicon.ico";
            }
            {
              Name = "Google Переводчик";
              URLTemplate = "https://translate.google.com/?sl=ru&tl=en&text={searchTerms}&op=translate";
              Method = "GET";
              Alias = "tr";
              IconURL = "https://www.gstatic.com/translate/favicon.ico";
            }
            {
              Name = "DeepSeek";
              URLTemplate = "https://chat.deepseek.com/?q={searchTerms}";
              Method = "GET";
              Alias = "ds";
              IconURL = "https://fe-static.deepseek.com/chat/favicon.svg";
            }
          ];
        };

        ExtensionSettings = {
          # Без locale в allowed_types не ставятся языковые пакеты.
          "*" = {
            installation_mode = "allowed";
            allowed_types = [
              "dictionary"
              "extension"
              "sitepermission"
              "theme"
              "locale"
            ];
          };

          "uBlock0@raymondhill.net" = {
            installation_mode = "force_installed";
            install_url = "https://addons.mozilla.org/firefox/downloads/file/5034826/ublock_origin-1.75.0.xpi";
            private_browsing = true;
          };

          "sponsorBlocker@ajay.app" = {
            installation_mode = "force_installed";
            install_url = "https://addons.mozilla.org/firefox/downloads/file/4897574/sponsorblock-6.1.7.xpi";
          };

          "{d867162c-4c38-4c5f-aca4-db6a6592d7da}" = {
            installation_mode = "force_installed";
            install_url = "https://addons.mozilla.org/firefox/downloads/file/5157779/youtube_tweaks-2026.10.23.xpi";
          };

          "{446900e4-71c2-419f-a6a7-df9c091e268b}" = {
            installation_mode = "force_installed";
            install_url = "https://addons.mozilla.org/firefox/downloads/file/5125667/bitwarden_password_manager-2026.10.0.xpi";
          };
        };
      };

      profiles.default = {
        id = 0;
        isDefault = true;
        path = "1.default";

        # Движок Sine: без него chrome/JS не загружает моды с .uc.js.
        sine.enable = true;

        # Абсолютный путь: userChrome лежит в /nix/store, относительный @import ищется рядом с ним.
        userChrome = ''
          @import url("file://${chromeDir}/noctalia.css");
        '';
        userContent = ''
          @import url("file://${chromeDir}/noctalia-content.css");
        '';

        settings = {
          # Без флага Firefox не читает chrome/userChrome.css из профиля.
          "toolkit.legacyUserProfileCustomizations.stylesheets" = true;

          # Noctalia Reader ставится из локального xpi, подписи AMO у него нет.
          "xpinstall.signatures.required" = false;

          "intl.accept_languages" = "ru,en-us,en";
          "intl.locale.requested" = "ru,en-US";
          "intl.regional_prefs.use_os_locales" = true;
        };
      };
    };

    # Сочетания клавиш мода живут в prefs.js и правятся из настроек мода в браузере,
    # поэтому в Nix их нет: switch не перетирает то, что назначено вручную.
    home.activation.zenHotkeys = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${hotkeysInstall}
    '';
  }
  {
    programs.noctalia.settings.theme.templates.user = {
      zen = {
        input_path = "${noctaliaChrome}";
        output_path = "${zenChrome}/noctalia.css";
      };

      zen-content = {
        input_path = "${noctaliaContent}";
        output_path = "${zenChrome}/noctalia-content.css";
      };

    };
  }
]
