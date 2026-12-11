{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # ── niri ──
  niriDir = "${config.xdg.configHome}/niri";
  # ── icons ──
  # Tela Circle: все значки приложений круглые (в Colloid — скруглённые
  # квадраты вперемешку с кругами), а акцент перекрашивается так же просто
  tela = pkgs.tela-circle-icon-theme;
  name = "Tela-circle-noctalia";

  # Цвет, которым в Tela нарисованы акцентные части (папки, фон части
  # значков приложений, устройства). Свои цветовые варианты Tela строит
  # заменой именно его — install.sh, ветка для цветов кроме standard
  placeholder = "#5294e2";

  # Каталоги с акцентными иконками, как в install.sh Tela
  accentDirs = [
    "scalable/apps"
    "scalable/places"
    "scalable/devices"
    "32/devices"
    "16/places"
  ];

  # Приложения без своего значка в Tela: значок из темы, близкий по смыслу
  aliases = {
    antigravity-ide = "gemini";
    noctalia = "preferences-desktop";
  };

  # Свои значки для приложений, которым не подходит ни родной, ни из Tela.
  # Копируются как есть, без перекраски в акцент
  customIcons = {
    Throne = ./resources/icons/throne.svg;
  };

  # Производная тема в ~/.local/share/icons: только иконки с акцентом,
  # перекрашенные в primary палитры, плюс псевдонимы выше. Остальное
  # наследуется от Tela из /nix/store. Вызывается Noctalia после смены палитры
  recolor = pkgs.writeShellApplication {
    name = "tela-noctalia-recolor";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
      gnugrep
      gnused
      imagemagick
      librsvg
      util-linux
    ];
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      ${pkgs.python3}/bin/python3 ${./resources/icons/test_recolor.py} "$target" "${tela}"
    '';
    text = ''
      accent_file="''${XDG_CACHE_HOME:-$HOME/.cache}/noctalia/icon-accent"
      icons="''${XDG_DATA_HOME:-$HOME/.local/share}/icons"

      # Activation, the palette hook and the path watcher may run concurrently.
      mkdir -p "$icons"
      exec 9> "$icons/.${name}.lock"
      flock 9

      color="${placeholder}"
      mode=dark
      if [ -f "$accent_file" ]; then
        { read -r color; read -r mode; } < "$accent_file" || true
      fi
      [[ "$color" =~ ^#[0-9a-fA-F]{6}$ ]] || color="${placeholder}"

      # Tela-circle-dark — светлые значки панели для тёмной темы, -light — наоборот
      variant=Tela-circle-dark
      [ "$mode" = light ] && variant=Tela-circle-light
      base=${tela}/share/icons/$variant

      datadirs=(
        "''${XDG_DATA_HOME:-$HOME/.local/share}"
        "$HOME/.nix-profile/share"
        "/etc/profiles/per-user/$(id -un)/share"
        /run/current-system/sw/share
      )
      IFS=: read -ra extra <<< "''${XDG_DATA_DIRS:-}"
      datadirs+=("''${extra[@]}")

      # Store paths identify immutable inputs; hash mutable local files by content.
      fingerprint=$({
        printf '%s\0' "$0" "$color" "$variant" "$base"
        declare -A hashed_dirs=()
        for d in "''${datadirs[@]}"; do
          [ -d "$d" ] || continue
          if [ ! -d "$d/applications" ] && [ ! -d "$d/icons/hicolor" ] && [ ! -d "$d/pixmaps" ]; then
            continue
          fi
          resolved=$(realpath -- "$d")
          [ -z "''${hashed_dirs[$resolved]+present}" ] || continue
          hashed_dirs[$resolved]=1
          printf '%s\0' "$resolved"
          case "$resolved" in /nix/store/*) continue ;; esac
          for sub in applications icons/hicolor pixmaps; do
            if [ -d "$d/$sub" ]; then
              find -L "$d/$sub" -type f -print0 2>/dev/null || true
            fi
          done | sort -zu | xargs -0 -r sha256sum --
        done
      } | sha256sum)
      fingerprint="''${fingerprint%% *}"
      if [ -f "$icons/${name}/index.theme" ] &&
         [ -f "$icons/${name}/.fingerprint" ] &&
         [ "$(cat "$icons/${name}/.fingerprint")" = "$fingerprint" ]; then
        exit 0
      fi

      tmp=$(mktemp -d "$icons/.${name}.XXXXXX")
      trap 'rm -rf "$tmp"' EXIT

      sed -e "s/^Name=.*/Name=${name}/" \
        -e "s/^Inherits=.*/Inherits=$variant,Tela-circle,hicolor,Adwaita,breeze/" \
        "$base/index.theme" > "$tmp/index.theme"

      # Свой каталог для обрезанных по кругу значков (см. ниже)
      sed -i "s|^Directories=|Directories=round/apps,|" "$tmp/index.theme"
      printf '\n[round/apps]\nContext=Applications\nSize=256\nMinSize=16\nMaxSize=512\nType=Scalable\n' \
        >> "$tmp/index.theme"

      for d in ${lib.escapeShellArgs accentDirs}; do
        mkdir -p "$tmp/$d"
        # Сами файлы: заливка цветом и currentColor из KDE-классов,
        # которые GTK иначе рисует чёрным.
        # grep без совпадений в каталоге — код 1, это не ошибка
        { find "$base/$d/" -maxdepth 1 -type f -name '*.svg' \
          -exec grep -lEi '${placeholder}|ColorScheme-Highlight' {} + || true; } |
          while read -r f; do
            sed -e "s/${placeholder}/$color/gI" \
              -e "/ColorScheme-Highlight/s/currentColor/$color/" \
              -e "/ColorScheme-Background/s/currentColor/#ffffff/" \
              "$f" > "$tmp/$d/$(basename "$f")"
          done
        # Псевдонимы (ссылки в том же каталоге) на перекрашенные файлы
        # (имя и цель одним find: readlink на каждую из ~5000 ссылок — секунды)
        find "$base/$d/" -maxdepth 1 -type l -name '*.svg' -printf '%f\t%l\n' |
          while IFS=$'\t' read -r link target; do
            if [ -e "$tmp/$d/$target" ]; then
              ln -s "$target" "$tmp/$d/$link"
            fi
          done
      done

      apps="$tmp/scalable/apps"
      ${lib.concatStrings (
        lib.mapAttrsToList (app: file: ''
          install -m644 ${file} "$apps/${app}.svg"
        '') customIcons
      )}
      ${lib.concatStrings (
        lib.mapAttrsToList (app: icon: ''
          if [ -e "$apps/${icon}.svg" ]; then
            ln -sfn "${icon}.svg" "$apps/${app}.svg"
          else
            ln -sfn "$base/scalable/apps/${icon}.svg" "$apps/${app}.svg"
          fi
        '') aliases
      )}

      # Приложения, для которых нет значка ни в Tela, ни в псевдонимах:
      # родная иконка, обрезанная по кругу. Набор приложений читается заново
      # при каждом запуске, так что новые подхватываются сами
      round="$tmp/round/apps"
      work="$tmp/.work"
      mkdir -p "$round" "$work"

      # || true везде у find -L: битая ссылка даёт код 1, а с pipefail
      # это оборвало бы всю пересборку темы
      { find -L "$tmp" "$base" ${tela}/share/icons/Tela-circle -path '*/apps/*' \
        -printf '%f\n' 2>/dev/null || true; } | sed 's/\.[^.]*$//' | sort -u > "$work/known"

      for d in "''${datadirs[@]}"; do
        if [ -d "$d/applications" ]; then
          find -L "$d/applications" -name '*.desktop' 2>/dev/null || true
        fi
      done |
        while read -r f; do
          grep -q '^NoDisplay=true' "$f" && continue
          sed -n 's/^Icon=//p' "$f" | head -n 1 || true
        done | sort -u |
        while read -r icon; do
          # Пути вместо имени тема перекрыть не может
          [[ -z "$icon" || "$icon" == */* ]] && continue
          grep -qxF "$icon" "$work/known" && continue

          # Источник: svg из hicolor, иначе самый крупный png, иначе pixmaps
          src=""
          for d in "''${datadirs[@]}"; do
            if [ -e "$d/icons/hicolor/scalable/apps/$icon.svg" ]; then
              src="$d/icons/hicolor/scalable/apps/$icon.svg"
              break
            fi
          done
          if [ -z "$src" ]; then
            src=$(for d in "''${datadirs[@]}"; do
                find -L "$d/icons/hicolor" -path "*/apps/$icon.png" 2>/dev/null || true
              done | awk -F/ '{ print ($(NF-2) + 0) "\t" $0 }' |
              sort -rn | head -n 1 | cut -f2- || true)
          fi
          if [ -z "$src" ]; then
            for d in "''${datadirs[@]}"; do
              for ext in svg png; do
                if [ -e "$d/pixmaps/$icon.$ext" ]; then
                  src="$d/pixmaps/$icon.$ext"
                  break 2
                fi
              done
            done
          fi
          [ -z "$src" ] && continue

          png="$work/$icon.png"
          case "$src" in
            *.svg) rsvg-convert -w 256 -h 256 -a "$src" -o "$png" || continue ;;
            *) magick "$src" "$png" || continue ;;
          esac
          # Прозрачная рамка в 1px: -trim снимает только прозрачные поля,
          # а не сплошной фон самой иконки. Затем вписываем в круг диаметром
          # 216 из 256, как у Tela (отступ 20px), иначе родные значки крупнее
          magick "$png" -bordercolor none -border 1 -trim +repage \
            -resize 216x216 -background none -gravity center -extent 256x256 \
            \( -size 256x256 xc:none -fill white -draw 'circle 127.5,127.5 127.5,19.5' \) \
            -compose DstIn -composite "$round/$icon.png" || continue
        done
      rm -rf "$work"

      # Каталоги для HiDPI в Tela — ссылки на обычные (16@2x → 16)
      for d in "$tmp"/*/; do
        d=$(basename "$d")
        if [ -L "$base/$d@2x" ]; then
          ln -s "$d" "$tmp/$d@2x"
        fi
      done

      printf '%s\n' "$fingerprint" > "$tmp/.fingerprint"

      # Подмена целиком: приложения не увидят полупустую тему
      if [ -e "$icons/${name}" ]; then
        mv "$icons/${name}" "$tmp.old"
      fi
      mv "$tmp" "$icons/${name}"
      trap - EXIT
      rm -rf "$tmp.old"
    '';
  };
in
lib.mkMerge [
  {
    # Медиаклавиши в cfg/keybinds.kdl вызывают playerctl (его ставит модуль
    # playerctld). playerctld запоминает последний активный плеер: клавиши
    # управляют им, а не первым попавшимся
    services.playerctld.enable = true;

    # recursive: ~/.config/niri — обычный каталог со ссылками на файлы из репо,
    # а не ссылка в /nix/store. Иначе Noctalia не может записать туда
    # noctalia.kdl с цветами активной палитры (встроенный шаблон niri)
    xdg.configFile."niri" = {
      source = ./resources/niri-config;
      recursive = true;
    };

    # config.kdl включает noctalia.kdl. До первого рендера Noctalia файла нет,
    # а с битым include niri не загрузит конфиг: создаём пустую заглушку
    home.activation.niriNoctaliaStub = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      [ -e "${niriDir}/noctalia.kdl" ] || run touch "${niriDir}/noctalia.kdl"
      [ -e "${niriDir}/dictate.kdl" ] || run touch "${niriDir}/dictate.kdl"
    '';
  }
  {
    programs.noctalia = {
      enable = true;
      systemd.enable = true;

      # Атрибутами, а не путём к файлу: так другие модули дописывают сюда свои
      # шаблоны цветов (theme.templates.user.* в kitty.nix, shell.nix)
      settings = lib.importTOML ./noctalia-settings.toml;
    };
  }
  {
    # Тема иконок — в icons.nix
    gtk.enable = true;

    # adw-gtk3 использует цвета из noctalia.css; стандартная Adwaita GTK3 — нет.
    gtk.gtk3.theme = {
      name = "adw-gtk3-dark";
      package = pkgs.adw-gtk3;
    };

    # Без SVG-загрузчика необёрнутые GTK-приложения берут запасные PNG вместо Tela.
    home.sessionVariables.GDK_PIXBUF_MODULE_FILE = "${pkgs.librsvg}/${pkgs.gdk-pixbuf.binaryDir}/loaders.cache";

    # Курсор: пакет, ~/.icons/default, XCURSOR_THEME/XCURSOR_SIZE (их же читают Qt и XWayland)
    # и настройки GTK. В niri тема и размер продублированы в resources/niri-config/cfg/misc.kdl.
    home.pointerCursor = {
      enable = true;
      package = pkgs.capitaine-cursors-themed;
      name = "Capitaine Cursors (Palenight) - White";
      size = 25;
      gtk.enable = true;
      x11.enable = true;
    };

    # Кэш иконок для тем в профиле home-manager (hicolor, breeze, breeze-dark).
    # Без icon-theme.cache GTK сканирует тысячи каталогов при каждом старте приложения.
    # Логика как в nixos/modules/config/gtk/gtk-icon-cache.nix.
    home.extraProfileCommands = ''
      if [ -L "$out/share/icons" ]; then
        path=$(readlink -f "$out/share/icons")
        rm "$out/share/icons"; mkdir -p "$out/share/icons"
        ln -s "$path"/* "$out/share/icons/"
      fi
      if [ -d "$out/share/icons" ]; then
        find "$out/share/icons" -mindepth 1 -maxdepth 1 -print0 | while read -d $'\0' themedir; do
          [ -d "$themedir" ] || continue
          if [ ! -w "$themedir" -a -L "$themedir" -a ! -r "$themedir"/icon-theme.cache ]; then
            path=$(readlink -f "$themedir")
            rm "$themedir"; mkdir -p "$themedir"
            ln -s "$path"/* "$themedir"/
          fi
          if [ -w "$themedir" ]; then
            rm -f "$themedir"/icon-theme.cache
            ${pkgs.gtk3.out}/bin/gtk-update-icon-cache --ignore-theme-index "$themedir"
          fi
        done
      fi
    '';
  }
  {
    qt = {
      enable = true;
      platformTheme.name = "qtct";
    };

    # Qt6
    xdg.configFile."qt6ct/qt6ct.conf" = {
      force = true;
      text = ''
        [Appearance]
        color_scheme_path=${config.xdg.configHome}/qt6ct/colors/noctalia.conf
        custom_palette=true
        icon_theme=${config.gtk.iconTheme.name}

        [Interface]
        stylesheets=${pkgs.qt6Packages.qt6ct}/share/qt6ct/qss/fusion-fixes.qss
      '';
    };

    # Qt5
    xdg.configFile."qt5ct/qt5ct.conf" = {
      force = true;
      text = ''
        [Appearance]
        color_scheme_path=${config.xdg.configHome}/qt5ct/colors/noctalia.conf
        custom_palette=true
        icon_theme=${config.gtk.iconTheme.name}

        [Interface]
        stylesheets=${pkgs.libsForQt5.qt5ct}/share/qt5ct/qss/fusion-fixes.qss
      '';
    };
  }
  {
    gtk.iconTheme = {
      inherit name;
      package = tela;
    };

    programs.noctalia.settings.theme.templates.user.icons = {
      input_path = "${pkgs.writeText "icon-accent" ''
        {{colors.primary.default.hex}}
        {{mode}}
      ''}";
      output_path = "$XDG_CACHE_HOME/noctalia/icon-accent";
      post_hook = lib.getExe recolor;
    };

    # При каждой пересборке: до первого рендера Noctalia темы ещё нет (берётся
    # цвет Tela по умолчанию), а после — могли появиться новые приложения,
    # которым нужен круглый значок. Цвет остаётся прежним из icon-accent
    home.activation.telaNoctalia = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
      run ${lib.getExe recolor}
    '';

    # Приложения, поставленные мимо пересборки (.desktop в ~/.local/share/applications)
    systemd.user.paths.tela-noctalia-recolor = {
      Unit.Description = "Круглые значки для новых приложений";
      Path.PathChanged = "${config.xdg.dataHome}/applications";
      Install.WantedBy = [ "default.target" ];
    };
    systemd.user.services.tela-noctalia-recolor = {
      Unit.Description = "Пересборка темы значков Tela-circle-noctalia";
      Service = {
        Type = "oneshot";
        ExecStart = lib.getExe recolor;
      };
    };
  }
]
