{
  config,
  lib,
  pkgs,
  ...
}:
let
  # ── prismlauncher ──
  # Плейсхолдер Noctalia: при смене обоев или палитры подставляется HEX текущего цвета
  c = name: "{{colors.${name}.default.hex}}";

  # Тема Prism (theme.json): роли QPalette и цвета логов, виджеты Fusion
  theme = pkgs.writeText "prism-noctalia-theme.json" (
    builtins.toJSON {
      name = "Noctalia";
      widgets = "Fusion";
      colors = {
        Window = c "surface";
        WindowText = c "on_surface";
        Base = c "surface_container";
        AlternateBase = c "surface_container_low";
        Text = c "on_surface";
        BrightText = c "on_surface_variant";
        Button = c "surface_container_high";
        ButtonText = c "on_surface";
        Highlight = c "primary";
        HighlightedText = c "on_primary";
        Link = c "primary";
        ToolTipBase = c "surface_container_highest";
        ToolTipText = c "on_surface";
        fadeColor = c "outline";
        fadeAmount = 0.5;
      };
      logColors = {
        Launcher = c "primary";
        Error = c "error";
        Warning = c "tertiary";
        Debug = c "on_surface_variant";
        FatalHighlight = c "error";
        Fatal = c "surface";
      };
    }
  );
  # ── upscaler ──
  # 4x-UltraSharp V1 в формате ncnn (официальные файлы Kim2091/UltraSharp/NCNN, fp16).
  # Ревизия закреплена; fp16 взят потому, что Radeon 780M его поддерживает,
  # и он вдвое меньше fp32 без видимой потери качества.
  # Лицензия модели: CC BY-NC-SA 4.0 (только некоммерческое использование).
  modelRev = "920fe218c211f831b43cb30327f203e2b59f5dab";
  modelBase = "https://huggingface.co/Kim2091/UltraSharp/resolve/${modelRev}/NCNN";

  modelParam = pkgs.fetchurl {
    name = "4x-UltraSharp.param";
    url = "${modelBase}/4x-UltraSharp-fp16.param";
    hash = "sha256-AzIAISMwZUHIA81nUoDu5/nN2W8IBKRxKfhuu/ntQXQ=";
  };
  modelBin = pkgs.fetchurl {
    name = "4x-UltraSharp.bin";
    url = "${modelBase}/4x-UltraSharp-fp16.bin";
    hash = "sha256-cTzmmoZCsZB8wk2nVzVg3Mkz+vDHTkirCzs3kkVhhwE=";
  };

  # Upscayl ищет пользовательские модели в своей папке (Настройки → Custom models).
  # Файлы кладём туда же, где их ждёт GUI: пару .param/.bin.
  modelDir = "upscayl/models";

  # Ограничение памяти на запуск GUI: на Radeon 780M VRAM — это общая RAM,
  # и без лимита большой тайл клал систему (OOM). MemoryMax режет процесс,
  # а не всю машину.
  upscaylSafe = pkgs.writeShellApplication {
    name = "upscayl";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      exec systemd-run --user --scope --quiet \
        -p MemoryMax=6G -p MemorySwapMax=0 \
        ${pkgs.upscayl}/bin/upscayl "$@"
    '';
  };
  # ── android ──
  # Запуск из лаунчера: без терминала scrcpy при отсутствии телефона молча
  # выходит с ошибкой, поэтому сначала проверяем устройство и показываем
  # уведомление. adb-права на USB даёт systemd (uaccess), отдельных
  # udev-правил и групп не требуется.
  scrcpy-phone = pkgs.writeShellApplication {
    name = "scrcpy-phone";
    runtimeInputs = with pkgs; [
      scrcpy
      android-tools
      libnotify
    ];
    text = ''
      if ! adb get-state >/dev/null 2>&1; then
        notify-send -a scrcpy "Телефон не найден" \
          "Подключи по USB и включи «Отладку по USB» (Настройки → Для разработчиков)."
        exit 1
      fi
      exec scrcpy "$@"
    '';
  };
  # ── appcraft ──
  # Готовые сборки для linux-x86_64 из релизов github.com/storytold (ArtCraft).
  # Приложения на чистом Rust, без nixpkgs-пакета; собранные бинарники
  # подгоняются под Nix через autoPatchelf, а библиотеки, которые они
  # открывают через dlopen (GPU, оконная система, шрифты), задаются явно
  runtimeLibs = with pkgs; [
    wayland
    libxkbcommon
    vulkan-loader
    libGL
    fontconfig
    freetype
    libX11
    libXcursor
    libXi
    libXrandr
    # без неё диалог файлов не может обратиться к xdg-portal
    dbus.lib
  ];

  mkCraft =
    {
      pname,
      version,
      sha256,
      description,
    }:
    pkgs.stdenv.mkDerivation {
      inherit pname version;

      src = pkgs.fetchurl {
        url = "https://github.com/storytold/${pname}/releases/download/v${version}/${pname}-${version}-linux-x86_64.tar.gz";
        inherit sha256;
      };

      sourceRoot = "${pname}-${version}-linux-x86_64";

      nativeBuildInputs = [
        pkgs.autoPatchelfHook
        pkgs.makeWrapper
      ];
      buildInputs = [ pkgs.stdenv.cc.cc.lib ];
      runtimeDependencies = runtimeLibs;

      installPhase = ''
        runHook preInstall
        cp -r . $out
        runHook postInstall
      '';

      # Диалог «Открыть/Сохранить» (rfd) идёт через xdg-portal, а при сбое
      # портала — через zenity, которого в системе нет.
      # Без DISPLAY приложения не уходят в X11 (xwayland-satellite), где
      # курсор рисуется крупнее; на Wayland курсор рисует niri, как у всех
      postFixup = ''
        for b in $out/bin/*; do
          wrapProgram "$b" --suffix PATH : ${pkgs.lib.makeBinPath [ pkgs.zenity ]} \
            --unset DISPLAY
        done
      '';

      meta = {
        inherit description;
        homepage = "https://getartcraft.com/apps/${pname}";
        license = with pkgs.lib.licenses; [
          mit
          asl20
        ];
        platforms = [ "x86_64-linux" ];
        mainProgram = pname;
      };
    };

  # Один декларативный источник версий: Nix читает его, обновлятор меняет автоматически.
  craftPackages = lib.mapAttrsToList (pname: spec: mkCraft (spec // { inherit pname; })) (
    builtins.fromJSON (builtins.readFile ./resources/appcraft/packages.json)
  );
  # Тёмная тема в каждом приложении. Файлы настроек приложения переписывают
  # сами (окна, недавние файлы), поэтому они не ссылки из home-manager: при
  # активации нужный ключ вливается в существующий JSON, остальное остаётся
  darkTheme = {
    # ключи из исходников: prefs.theme, theme (Appearance), brightness, appearanceMode
    "FigCraft/state.json" = {
      prefs.theme = "dark";
    };
    "wordcraft/ui.json" = {
      theme = "dark";
    };
    "vectorcraft/ui.json" = {
      brightness = "Dark";
    };
    "photocraft/preferences.json" = {
      interface.appearanceMode = "dark";
    };
  };
in
lib.mkMerge [
  {
    home.packages = with pkgs; [
      onlyoffice-desktopeditors
      gopls
      delve
      gotools
      golangci-lint
      antigravity-ide
      vlc
      wl-clipboard
      loupe
      xwayland-satellite
      obsidian
      qbittorrent
      nodejs
      chromium
      python3
      mdcat
      discord
    ];
  }
  {
    programs.prismlauncher = {
      enable = true;

      # Сторонние темы (репозиторий PrismLauncher/Themes или файлы из Discord-канала):
      # themes = { MyTheme = ./prism-themes/MyTheme; };
      themes = { };

      settings = {
        ApplicationTheme = "noctalia";
      };
    };

    # Noctalia пишет тему в каталог, где её видит Prism: ~/.local/share/PrismLauncher/themes/noctalia
    programs.noctalia.settings.theme.templates.user.prismlauncher = {
      input_path = theme;
      output_path = "$XDG_DATA_HOME/PrismLauncher/themes/noctalia/theme.json";
    };
  }
  {
    home.packages = [
      # hiPrio: обёртка перекрывает штатный бинарник upscayl из пакета
      (lib.hiPrio upscaylSafe)
      pkgs.upscayl
    ];

    xdg.configFile = {
      "${modelDir}/4x-UltraSharp.param".source = modelParam;
      "${modelDir}/4x-UltraSharp.bin".source = modelBin;
    };
  }
  {
    home.packages = with pkgs; [
      # Экран телефона в отдельном окне + мышь/клавиатура + перетаскивание
      # файлов в окно (копируются в /sdcard/Download, APK ставятся сразу).
      scrcpy
      # adb: беспроводное подключение, adb pull/push, adb install
      android-tools
      scrcpy-phone
    ];

    xdg.desktopEntries.scrcpy = {
      name = "Телефон (scrcpy)";
      comment = "Экран и управление Android-телефоном";
      exec = "scrcpy-phone";
      icon = "phone";
      terminal = false;
      categories = [
        "Utility"
        "Network"
      ];
    };
  }
  {
    home.activation.appcraftDarkTheme = lib.hm.dag.entryAfter [ "writeBoundary" ] (
      lib.concatStrings (
        lib.mapAttrsToList (file: patch: ''
          f="''${XDG_CONFIG_HOME:-$HOME/.config}/${file}"
          run mkdir -p "$(dirname "$f")"
          [ -s "$f" ] || echo '{}' > "$f"
          tmp=$(mktemp)
          if ${pkgs.jq}/bin/jq '. * ${builtins.toJSON patch}' "$f" > "$tmp"; then
            run mv "$tmp" "$f"
          else
            rm -f "$tmp"; echo "appcraft: не удалось обновить $f" >&2
          fi
        '') darkTheme
      )
    );

    home.packages = craftPackages;

    # Vectorpea — только веб-приложение (vectorpea.com), десктоп-сборки у него нет,
    # поэтому в набор ArtCraft из packages.json его не добавить. Вместо этого —
    # отдельный пункт в лаунчере: Chromium в app-режиме, без адресной строки,
    # в своём окне, как обычное приложение.
    xdg.desktopEntries.vectorpea = {
      name = "Vectorpea";
      genericName = "Vector Graphics Editor";
      comment = "Онлайн-редактор векторной графики (веб)";
      exec = "${pkgs.chromium}/bin/chromium --app=https://www.vectorpea.com/";
      icon = "applications-graphics";
      terminal = false;
      categories = [
        "Graphics"
        "2DGraphics"
        "VectorGraphics"
      ];
    };
  }
]
