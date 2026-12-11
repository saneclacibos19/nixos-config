{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # ── deepseek-harness ──
  pname = "dsh-desktop";
  version = "2.0.24-next";
  c = name: "{{colors.${name}.default.hex}}";
  themeFile = "${config.xdg.configHome}/dsh-desktop/noctalia.css";
  themeTokens = {
    background = "surface";
    foreground = "on_surface";
    card = "surface_container";
    "card-foreground" = "on_surface";
    popover = "surface_container_high";
    "popover-foreground" = "on_surface";
    primary = "primary";
    "primary-foreground" = "on_primary";
    secondary = "secondary_container";
    "secondary-foreground" = "on_secondary_container";
    muted = "surface_container_high";
    "muted-foreground" = "on_surface_variant";
    accent = "secondary_container";
    "accent-foreground" = "on_secondary_container";
    border = "outline_variant";
    input = "outline_variant";
    ring = "primary";
    destructive = "error";
    "dsw-alias-bg-base" = "surface";
    "dsw-alias-bg-layer-1" = "surface_container_low";
    "dsw-alias-bg-layer-2" = "surface_container";
    "dsw-alias-bg-layer-3" = "surface_container_high";
    "dsw-alias-bg-overlay" = "surface_container_high";
    "dsw-alias-bg-module-platform" = "surface_container";
    "dsw-alias-border-l1" = "outline_variant";
    "dsw-alias-border-l2" = "outline_variant";
    "dsw-alias-border-l3" = "outline_variant";
    "dsw-alias-border-l4" = "outline";
    "dsw-alias-label-primary" = "on_surface";
    "dsw-alias-label-secondary" = "on_surface_variant";
    "dsw-alias-label-tertiary" = "on_surface_variant";
    "dsw-alias-label-caption" = "on_surface_variant";
    "dsw-alias-label-on-color" = "on_primary";
    "dsw-alias-label-primary-foreground" = "on_primary";
    "dsw-alias-brand-primary" = "primary";
    "dsw-alias-brand-text" = "primary";
    "dsw-alias-brand-primary-new-colorprimary-new-color" = "primary";
    "dsw-alias-button-primary-fill" = "primary";
    "dsw-alias-button-primary-hover" = "secondary";
    "dsw-alias-button-info-fill" = "primary";
    "dsw-alias-button-info-hover" = "secondary";
    "dsw-alias-button-floating-fill" = "surface_container_high";
    "dsw-alias-button-elevated-fill" = "surface_container_high";
    "dsw-alias-card-fill" = "surface_container";
    "dsw-alias-card-fill-hover" = "surface_container_high";
    "dsw-alias-interactive-bg-hover-solid" = "surface_container_highest";
    "dsw-alias-link" = "primary";
    "dsw-alias-state-error-primary" = "error";
    "dsw-alias-state-success-primary" = "tertiary";
    "dsw-alias-state-business-primary" = "primary";
    "dsw-alias-state-business-tertiary" = "secondary_container";
    "dsw-alias-markdown-code-block" = "surface_container_low";
    "dsw-alias-markdown-code-block-banner" = "surface_container";
    "dsw-alias-markdown-inline-code" = "surface_container";
    "dsw-alias-scrollbar-bg-l1" = "outline_variant";
    "dsw-alias-scrollbar-hover-l1" = "outline";
    "dsw-alias-tooltip-bg" = "inverse_surface";
    "dsw-alias-tooltip-label" = "inverse_on_surface";
    "dsw-alias-toast-bg" = "inverse_surface";
    "dsw-alias-toast-label" = "inverse_on_surface";
    "dsw-specific-bubble" = "secondary_container";
    "dsw-specific-input-major" = "surface_container_high";
    "dsw-specific-selector" = "surface_container";
    "dsw-specific-sidebar-fill" = "surface_container_low";
    "dsw-specific-sidebar-nav-item-active" = "surface_container_highest";
    "dsw-specific-sidebar-nav-item-active-accent" = "secondary_container";
    "dsw-menu-surface-fill" = "surface_container_high";
  };
  theme = pkgs.writeText "dsh-noctalia.css.in" ''
    :root, body, body[data-ds-dark-theme] {
      color-scheme: {{mode}};
      ${lib.concatStringsSep "\n" (
        lib.mapAttrsToList (name: color: "--${name}: ${c color} !important;") themeTokens
      )}
    }
  '';
  # Только собственные страницы DSH; сайты во встроенном браузере не перекрашиваем.
  themeLoader = pkgs.writeText "dsh-noctalia.cjs" ''
    const { app } = require('electron');
    const { mkdirSync, readFileSync, watch } = require('node:fs');
    const { join } = require('node:path');
    const directory = join(app.getPath('appData'), 'dsh-desktop');
    const updates = new Set();
    mkdirSync(directory, { recursive: true });
    app.on('web-contents-created', (_, contents) => {
      let key, queue = Promise.resolve();
      const update = () => {
        queue = queue.then(async () => {
          if (contents.isDestroyed() || !contents.getURL().startsWith('dsh-app://')) return;
          let css;
          try { css = readFileSync(join(directory, 'noctalia.css'), 'utf8'); }
          catch (error) { if (error.code === 'ENOENT') return; throw error; }
          const previous = key;
          key = await contents.insertCSS(css);
          if (previous) await contents.removeInsertedCSS(previous);
        }).catch(error => console.error('Noctalia theme:', error.message));
      };
      contents.on('dom-ready', () => { key = undefined; update(); });
      updates.add(update);
      contents.once('destroyed', () => updates.delete(update));
    });
    let timer;
    const watcher = watch(directory, (_, name) => {
      if (name !== 'noctalia.css') return;
      clearTimeout(timer);
      timer = setTimeout(() => updates.forEach(update => update()), 100);
    });
    app.once('will-quit', () => { clearTimeout(timer); watcher.close(); });
  '';
  configureDesktop = pkgs.writeShellApplication {
    name = "dsh-desktop-configure";
    runtimeInputs = [ pkgs.jq ];
    text = ''
      preferences="$1"
      mkdir -p "$(dirname "$preferences")"
      temporary=$(mktemp "$preferences.XXXXXX")
      trap 'rm -f "$temporary"' EXIT
      source=/dev/null
      if [[ -f "$preferences" ]]; then source="$preferences"; fi
      jq -s '
        if length == 0 then {}
        elif length == 1 and (.[0] | type) == "object" then .[0]
        else error("Expected one preferences object") end
        | . + {browserAccess: false, networkExposure: "loopback"}
      ' "$source" > "$temporary"
      mv -- "$temporary" "$preferences"
    '';
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      export PATH="${
        lib.makeBinPath [
          pkgs.jq
          pkgs.coreutils
        ]
      }:$PATH"
      echo '{"closeToTray":false,"browserAccess":true,"networkExposure":"lan","keep":{"value":42}}' > preferences.json
      ${pkgs.bash}/bin/bash "$target" "$PWD/preferences.json"
      jq -e '.browserAccess == false and .networkExposure == "loopback" and .closeToTray == false and .keep.value == 42' preferences.json
      ${pkgs.bash}/bin/bash "$target" "$PWD/new.json"
      jq -e '.browserAccess == false and .networkExposure == "loopback"' new.json
      echo 'invalid JSON' > invalid.json
      if ${pkgs.bash}/bin/bash "$target" "$PWD/invalid.json"; then exit 1; fi
      grep -qx 'invalid JSON' invalid.json
    '';
  };
  src = pkgs.fetchurl {
    url = "https://github.com/anywhere-labs/dsh-desktop/releases/download/v${version}/DSH-NEXT-${version}-x86_64.AppImage";
    hash = "sha256-sd7ZyxtGobJ0G6dCOv6ZZWAI10bmBmjLFpgPdrPk+8I=";
  };
  appimageContents = pkgs.appimageTools.extract {
    inherit pname version src;
    # Меню скрыто по умолчанию, но остаётся доступным по Alt.
    postExtract = ''
      ${pkgs.asar}/bin/asar extract $out/resources/app.asar app
      test "$(grep -Fc 'minHeight: MAIN_WINDOW_MIN_HEIGHT,' app/lib/main.js)" -eq 1
      substituteInPlace app/lib/main.js \
        --replace-fail 'minHeight: MAIN_WINDOW_MIN_HEIGHT,' \
        'minHeight: MAIN_WINDOW_MIN_HEIGHT, autoHideMenuBar: process.platform === "linux",'
      cp ${themeLoader} app/lib/noctalia.cjs
      sed -i '1i import "./noctalia.cjs";' app/lib/main.js
      ${pkgs.nodejs}/bin/node --check app/lib/main.js
      ${pkgs.nodejs}/bin/node --check app/lib/noctalia.cjs
      ${pkgs.asar}/bin/asar pack app $out/resources/app.asar \
        --unpack-dir '{assets,build,node_modules,scripts}'
    '';
  };
  desktop = pkgs.appimageTools.wrapAppImage {
    inherit pname version src;
    contents = appimageContents;
    extraPkgs = p: [
      p.git
      p.util-linux
    ];
    extraInstallCommands = ''
      install -Dm644 ${appimageContents}/dsh-desktop-next.desktop \
        $out/share/applications/dsh-desktop-next.desktop
      substituteInPlace $out/share/applications/dsh-desktop-next.desktop \
        --replace-fail 'Exec=AppRun' "Exec=$out/bin/dsh-desktop" \
        --replace-fail 'Name=DSH NEXT' 'Name=DSH Desktop'
      mkdir -p $out/share/icons
      cp -r ${appimageContents}/usr/share/icons/. $out/share/icons/
    '';
    meta = {
      description = "Community desktop client for DeepSeek Harness by Anywhere Labs";
      homepage = "https://github.com/anywhere-labs/dsh-desktop";
      license = lib.licenses.mit;
      platforms = [ "x86_64-linux" ];
      mainProgram = "dsh-desktop";
    };
  };
  # Плагины ставятся не Nix, а pnpm внутри профиля приложения: у них свои
  # зависимости и peer'ы хоста. Здесь закреплены точные версии; activation
  # приводит профиль к этому набору и запускает pnpm только при расхождении.
  plugins = {
    "dsh-context" = "0.87.1";
    "@ychris12138/dsh-usage-stats" = "0.3.8";
    "@ayanehana/dsh-reasoning-effort" = "1.0.0";
    "@nagi-ovo/dsh-visualize" = "0.1.10";
    "dsh-better-sidebar" = "0.32.1";
    "dsh-preview-snip" = "0.3.1";
    "dsh-plugin-subscriptions" = "0.9.15";
    "dsh-todo-freshness" = "0.3.2";
  };
  pluginManifest = pkgs.writeText "dsh-plugins.json" (builtins.toJSON plugins);
  syncPlugins = pkgs.writeShellApplication {
    name = "dsh-plugins-sync";
    runtimeInputs = [
      pkgs.jq
      pkgs.coreutils
    ];
    text = ''
      manifest=$1
      profile=$2
      pnpm=$3
      package=$profile/package.json
      # Профиль ещё не создан (первый запуск) — приложение само его инициализирует.
      [[ -f "$package" ]] || exit 0
      temporary=$(mktemp)
      trap 'rm -f "$temporary"' EXIT
      jq --argjson desired "$(cat "$manifest")" '
        .dependencies = ((.dependencies // {}) + $desired)
        | .dsh.profile.bundles = (
            ((.dsh.profile.bundles // []) + ($desired | keys))
            | reduce .[] as $name ([]; if index($name) then . else . + [$name] end)
          )
      ' "$package" > "$temporary"
      cmp -s "$package" "$temporary" && exit 0
      cp -p "$package" "$package.bak-plugins"
      cat "$temporary" > "$package"
      if ! "$pnpm" --dir "$profile" install; then
        cp -p "$package.bak-plugins" "$package"
        echo "dsh plugins: install failed, previous profile restored" >&2
        exit 0
      fi
    '';
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      export PATH="${
        lib.makeBinPath [
          pkgs.jq
          pkgs.coreutils
        ]
      }:$PATH"
      mkdir -p profile
      printf '{"dependencies":{},"dsh":{"profile":{"bundles":["existing"]}}}' > profile/package.json
      printf '#!/bin/sh\ntouch "$MARKER"\n' > pnpm-ok
      chmod +x pnpm-ok
      MARKER="$PWD/ran" ${pkgs.bash}/bin/bash "$target" ${pluginManifest} "$PWD/profile" "$PWD/pnpm-ok"
      jq -e '.dependencies["dsh-context"] == "0.87.1"' profile/package.json
      jq -e '(.dsh.profile.bundles | length == 9 and .[0] == "existing" and (index("dsh-context") != null) and (index("dsh-todo-freshness") != null))' profile/package.json
      test -e ran && rm ran
      ${pkgs.bash}/bin/bash "$target" ${pluginManifest} "$PWD/profile" "$PWD/pnpm-ok"
      test ! -e ran
      printf '{"dependencies":{},"dsh":{"profile":{"bundles":["existing"]}}}' > profile/package.json
      printf '#!/bin/sh\nexit 1\n' > pnpm-bad
      chmod +x pnpm-bad
      ${pkgs.bash}/bin/bash "$target" ${pluginManifest} "$PWD/profile" "$PWD/pnpm-bad" 2>/dev/null
      jq -e '.dependencies == {} and .dsh.profile.bundles == ["existing"]' profile/package.json
      rm -rf profile pnpm-ok pnpm-bad ran
    '';
  };
  # ── omp ──
  upstream = inputs.omp-nixpkgs.legacyPackages.${pkgs.stdenv.hostPlatform.system}.omp;
  omp = upstream.overrideAttrs (old: {
    # Контекст в токенах; квоты провайдера в той же строке.
    patches = (old.patches or [ ]) ++ [
      ./resources/omp-status-line.patch
      ./resources/omp-quota-width.patch
    ];
    # Патч меняет только TypeScript; нативный модуль берём из той же версии OMP.
    buildPhase = ''
      runHook preBuild
      cp -R ${upstream}/lib/omp/packages/natives/native/. packages/natives/native/
      bun --cwd="$PWD/packages/coding-agent" run prepack
      runHook postBuild
    '';
  });
  ompColor = name: "{{colors.${name}.default.hex}}";
  ompTheme = pkgs.writeText "omp-noctalia.json" (
    builtins.toJSON {
      name = "noctalia";
      colors = {
        accent = ompColor "primary";
        border = ompColor "outline";
        borderAccent = ompColor "primary";
        borderMuted = ompColor "outline_variant";
        success = ompColor "tertiary";
        error = ompColor "error";
        warning = ompColor "secondary";
        muted = ompColor "on_surface_variant";
        dim = ompColor "outline";
        text = ompColor "on_surface";
        assistantMessageText = ompColor "on_surface";
        thinkingText = ompColor "on_surface_variant";
        selectedBg = ompColor "surface_container_highest";
        userMessageBg = ompColor "surface_container";
        userMessageText = ompColor "on_surface";
        customMessageBg = ompColor "surface_container_low";
        customMessageText = ompColor "on_surface";
        customMessageLabel = ompColor "secondary";
        toolPendingBg = ompColor "surface_container_low";
        toolSuccessBg = ompColor "surface_container";
        toolErrorBg = ompColor "error_container";
        toolTitle = ompColor "on_surface";
        toolOutput = ompColor "on_surface_variant";
        mdHeading = ompColor "primary";
        mdLink = ompColor "primary";
        mdLinkUrl = ompColor "on_surface_variant";
        mdCode = ompColor "tertiary";
        mdCodeBlock = ompColor "on_surface";
        mdCodeBlockBorder = ompColor "outline_variant";
        mdQuote = ompColor "on_surface_variant";
        mdQuoteBorder = ompColor "secondary";
        mdHr = ompColor "outline_variant";
        mdListBullet = ompColor "primary";
        toolDiffAdded = ompColor "tertiary";
        toolDiffRemoved = ompColor "error";
        toolDiffContext = ompColor "on_surface_variant";
        syntaxComment = ompColor "outline";
        syntaxKeyword = ompColor "primary";
        syntaxFunction = ompColor "secondary";
        syntaxVariable = ompColor "on_surface";
        syntaxString = ompColor "tertiary";
        syntaxNumber = ompColor "secondary";
        syntaxType = ompColor "tertiary";
        syntaxOperator = ompColor "primary";
        syntaxPunctuation = ompColor "on_surface_variant";
        thinkingOff = ompColor "outline";
        thinkingMinimal = ompColor "on_surface_variant";
        thinkingLow = ompColor "secondary";
        thinkingMedium = ompColor "tertiary";
        thinkingHigh = ompColor "primary";
        thinkingXhigh = ompColor "error";
        thinkingMax = ompColor "error";
        bashMode = ompColor "tertiary";
        pythonMode = ompColor "secondary";
        btwMode = ompColor "primary";
        statusLineBg = ompColor "surface_container_low";
        statusLineSep = ompColor "outline_variant";
        statusLineModel = ompColor "primary";
        statusLinePath = ompColor "secondary";
        statusLineGitClean = ompColor "tertiary";
        statusLineGitDirty = ompColor "secondary";
        statusLineContext = ompColor "tertiary";
        statusLineSpend = ompColor "secondary";
        statusLineStaged = ompColor "tertiary";
        statusLineDirty = ompColor "secondary";
        statusLineUntracked = ompColor "error";
        statusLineOutput = ompColor "on_surface";
        statusLineCost = ompColor "secondary";
        statusLineSubagents = ompColor "primary";
      };
      export = {
        pageBg = ompColor "surface";
        cardBg = ompColor "surface_container";
        infoBg = ompColor "surface_container_high";
      };
    }
  );
  ensureTheme = pkgs.writeShellApplication {
    name = "omp-ensure-noctalia-theme";
    runtimeInputs = [ pkgs.yq-go ];
    text = lib.replaceStrings [ "@omp@" ] [ "${omp}/bin/omp" ] (
      builtins.readFile ./resources/omp/ensure-theme.sh
    );
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      ${pkgs.python3}/bin/python3 ${./resources/omp/test_ensure_theme.py} \
        "$target" "${omp}/bin/omp" "${pkgs.yq-go}/bin/yq"
    '';
  };
in
lib.mkMerge [
  {
    home.packages = [ desktop ];

    programs.noctalia.settings.theme.templates.user.dsh-desktop = {
      input_path = theme;
      output_path = themeFile;
    };

    home.activation.dshPlugins = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${lib.getExe syncPlugins} ${pluginManifest} \
        ${lib.escapeShellArg "${config.home.homeDirectory}/.dsh/profiles/desktop"} \
        ${pkgs.pnpm_11}/bin/pnpm
    '';

    home.activation.dshDesktop = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run ${lib.getExe configureDesktop} ${lib.escapeShellArg "${config.home.homeDirectory}/.dsh/desktop-preferences.json"}
      if ${pkgs.systemd}/bin/systemctl --user is-active --quiet noctalia.service; then
        run ${config.programs.noctalia.package}/bin/noctalia msg config-reload
        run ${config.programs.noctalia.package}/bin/noctalia msg templates-apply
      fi
    '';
  }
  {
    home.packages = [ omp ];

    programs.noctalia.settings.theme.templates.user.omp = {
      input_path = ompTheme;
      output_path = "${config.home.homeDirectory}/.omp/agent/themes/noctalia.json";
    };

    # Меняем только выбор темы: модели, входы и остальные настройки остаются записываемыми.
    home.activation.ompTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
      run ${lib.getExe ensureTheme}
    '';
  }
]
