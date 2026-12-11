{
  config,
  lib,
  pkgs,
  ...
}:
let
  # ── shell ──
  # Цвета берутся из активной палитры Noctalia: она рендерит этот конфиг как
  # шаблон (theme.templates.user.starship ниже) при каждой смене палитры
  color = role: "{{colors.${role}.default.hex}}";
  p = {
    os = color "primary";
    on_os = color "on_primary";
    dir = color "secondary";
    on_dir = color "on_secondary";
    git = color "tertiary";
    on_git = color "on_tertiary";
    lang = color "secondary_container";
    on_lang = color "on_secondary_container";
    time = color "primary_container";
    on_time = color "on_primary_container";
    err = color "error";
  };

  starshipSettings = {
    format = "[█](${p.os})$os[](bg:${p.dir} fg:${p.os})$directory[](fg:${p.dir} bg:${p.git})$git_branch$git_status[](fg:${p.git} bg:${p.lang})$nodejs$bun$rust$golang$php[](fg:${p.lang} bg:${p.time})$time[ ](fg:${p.time})\n$character";

    character = {
      success_symbol = "[❯](bold ${p.os})";
      error_symbol = "[❯](bold ${p.err})";
    };

    directory = {
      style = "fg:${p.on_dir} bold bg:${p.dir} bold";
      format = "[ $path ]($style)";
      truncation_length = 3;
      truncation_symbol = "…/";
      substitutions = {
        "Documents" = "󰈙 ";
        "Downloads" = " ";
        "Music" = " ";
        "Pictures" = " ";
      };
    };

    git_branch = {
      symbol = "";
      style = "bg:${p.git}";
      format = "[[ $symbol $branch ](fg:${p.on_git} bg:${p.git})]($style)";
    };

    git_status = {
      style = "bg:${p.git}";
      format = "[[($all_status$ahead_behind )](fg:${p.on_git} bg:${p.git})]($style)";
    };

    nodejs = {
      symbol = "";
      style = "bg:${p.lang}";
      format = "[[ $symbol ($version) ](fg:${p.on_lang} bg:${p.lang})]($style)";
    };

    bun = {
      symbol = "";
      style = "bg:${p.lang}";
      format = "[[ $symbol ($version) ](fg:${p.on_lang} bg:${p.lang})]($style)";
    };

    rust = {
      symbol = "";
      style = "bg:${p.lang}";
      format = "[[ $symbol ($version) ](fg:${p.on_lang} bg:${p.lang})]($style)";
    };

    golang = {
      symbol = "";
      style = "bg:${p.lang}";
      format = "[[ $symbol ($version) ](fg:${p.on_lang} bg:${p.lang})]($style)";
    };

    php = {
      symbol = "";
      style = "bg:${p.lang}";
      format = "[[ $symbol ($version) ](fg:${p.on_lang} bg:${p.lang})]($style)";
    };

    time = {
      disabled = false;
      time_format = "%R";
      style = "bg:${p.time} bold";
      format = "[[ $time ](fg:${p.on_time} bg:${p.time})]($style)";
    };

    os = {
      style = "bg:${p.os} fg:${p.on_os} bold";
      format = "[ $symbol ]($style)";
      disabled = false;
      symbols = {
        NixOS = "ボ";
      };
    };
  };
  # ── micro ──
  c = role: "{{colors.${role}.default.hex}}";

  # Цветовая схема из активной палитры Noctalia. Фон нигде не задан (только
  # цвет текста), поэтому сквозь micro видно прозрачный фон kitty при любой
  # палитре. Фон оставлен лишь у выделения и сообщений об ошибках
  colorscheme = pkgs.writeText "noctalia.micro" ''
    color-link default "${c "on_surface"}"
    color-link comment "${c "on_surface_variant"}"
    color-link identifier "${c "on_surface"}"
    color-link constant "${c "tertiary"}"
    color-link constant.string "${c "tertiary"}"
    color-link constant.number "${c "secondary"}"
    color-link statement "${c "primary"}"
    color-link type "${c "secondary"}"
    color-link preproc "${c "secondary"}"
    color-link special "${c "primary"}"
    color-link symbol "${c "on_surface"}"
    color-link symbol.brackets "${c "outline"}"
    color-link underlined "${c "tertiary"}"
    color-link error "${c "error"}"
    color-link todo "${c "tertiary"}"

    color-link selection "${c "on_primary_container"},${c "primary_container"}"
    color-link line-number "${c "outline"}"
    color-link current-line-number "${c "primary"}"

    color-link gutter-info "${c "secondary"}"
    color-link gutter-warning "${c "secondary"}"
    color-link gutter-error "${c "error"}"

    color-link statusline "${c "primary"}"
    color-link statusline.inactive "${c "outline"}"
    color-link statusline.suggestions "${c "on_surface"}"

    color-link tabbar "${c "on_surface_variant"}"
    color-link tabbar.active "${c "primary"}"

    color-link diff-added "${c "primary"}"
    color-link diff-modified "${c "secondary"}"
    color-link diff-deleted "${c "error"}"

    color-link message "${c "on_surface"}"
    color-link error-message "${c "on_error"},${c "error_container"}"

    color-link indent-char "${c "outline"}"
    color-link divider "${c "outline"}"
    color-link scrollbar "${c "outline"}"

    color-link match-brace "${c "primary"}"
    color-link hlsearch "${c "on_primary"},${c "primary"}"

    color-link tab-error "${c "error"}"
    color-link trailingws "${c "error"}"

    color-link ignore "${c "on_surface_variant"}"
  '';

  # `sudo micro` запускает этот же micro (sudo сохраняет PATH), но с
  # HOME=/root: настройки ищутся в /root/.config/micro, где нет ни
  # settings.json, ни схемы noctalia. Обёртка под root ссылается на файлы
  # пользователя — тема та же и меняется вместе с палитрой. Остальное
  # (история, бэкапы) root пишет к себе, в каталог пользователя ничего
  # от root не попадает
  launcher = pkgs.writeShellApplication {
    name = "micro";
    runtimeInputs = with pkgs; [
      coreutils
      getent
    ];
    text = ''
      if [ "$(id -u)" = 0 ] && [ -n "''${SUDO_USER:-}" ]; then
        user_home=$(getent passwd "$SUDO_USER" | cut -d: -f6)
        user_cfg="$user_home/.config/micro"
        root_cfg="''${MICRO_CONFIG_HOME:-''${XDG_CONFIG_HOME:-$HOME/.config}/micro}"
        # sudo -E оставляет HOME пользователя — тогда конфиг уже его
        if [ "$root_cfg" != "$user_cfg" ]; then
          mkdir -p "$root_cfg/colorschemes"
          ln -sfn "$user_cfg/settings.json" "$root_cfg/settings.json"
          ln -sfn "$user_cfg/colorschemes/noctalia.micro" "$root_cfg/colorschemes/noctalia.micro"
        fi
        # sudo сбрасывает COLORTERM, без него micro огрубляет цвета схемы
        # до 256 и они расходятся с палитрой
        export COLORTERM="''${COLORTERM:-truecolor}"
      fi
      exec ${pkgs.micro}/bin/micro "$@"
    '';
  };

  # Тот же пакет (.desktop, man), но bin/micro — обёртка
  micro = pkgs.symlinkJoin {
    name = "micro-noctalia-${pkgs.micro.version}";
    paths = [ pkgs.micro ];
    postBuild = ''
      rm $out/bin/micro
      ln -s ${launcher}/bin/micro $out/bin/micro
    '';
  };
  # ── terminal-greeter ──
  # Арт (121x21) — прямо здесь, отдельного файла нет
  art = ''
              _____                    _____                _____                    _____                    _____          
             /\    \                  /\    \              /\    \                  /\    \                  /\    \         
            /::\    \                /::\    \            /::\    \                /::\    \                /::\    \        
           /::::\    \              /::::\    \           \:::\    \              /::::\    \              /::::\    \       
          /::::::\    \            /::::::\    \           \:::\    \            /::::::\    \            /::::::\    \      
         /:::/\:::\    \          /:::/\:::\    \           \:::\    \          /:::/\:::\    \          /:::/\:::\    \     
        /:::/__\:::\    \        /:::/__\:::\    \           \:::\    \        /:::/__\:::\    \        /:::/__\:::\    \    
       /::::\   \:::\    \       \:::\   \:::\    \          /::::\    \      /::::\   \:::\    \      /::::\   \:::\    \   
      /::::::\   \:::\    \    ___\:::\   \:::\    \        /::::::\    \    /::::::\   \:::\    \    /::::::\   \:::\    \  
     /:::/\:::\   \:::\    \  /\   \:::\   \:::\    \      /:::/\:::\    \  /:::/\:::\   \:::\____\  /:::/\:::\   \:::\    \ 
    /:::/  \:::\   \:::\____\/::\   \:::\   \:::\____\    /:::/  \:::\____\/:::/  \:::\   \:::|    |/:::/  \:::\   \:::\____\
    \::/    \:::\  /:::/    /\:::\   \:::\   \::/    /   /:::/    \::/    /\::/   |::::\  /:::|____|\::/    \:::\  /:::/    /
     \/____/ \:::\/:::/    /  \:::\   \:::\   \/____/   /:::/    / \/____/  \/____|:::::\/:::/    /  \/____/ \:::\/:::/    / 
              \::::::/    /    \:::\   \:::\    \      /:::/    /                 |:::::::::/    /            \::::::/    /  
               \::::/    /      \:::\   \:::\____\    /:::/    /                  |::|\::::/    /              \::::/    /   
               /:::/    /        \:::\  /:::/    /    \::/    /                   |::| \::/____/               /:::/    /    
              /:::/    /          \:::\/:::/    /      \/____/                    |::|  ~|                    /:::/    /     
             /:::/    /            \::::::/    /                                  |::|   |                   /:::/    /      
            /:::/    /              \::::/    /                                   \::|   |                  /:::/    /       
            \::/    /                \::/    /                                     \:|   |                  \::/    /        
             \/____/                  \/____/                                       \|___|                   \/____/         
  '';

  artFile = pkgs.writeText "ascii-art.txt" art;

  # Белый арт на прозрачном фоне. В рантайме красим его в цвет активной рамки
  # палитры Noctalia и масштабируем под окно, поэтому он не обрезается
  # в узком окне и не выглядит огромным в широком.
  artPng =
    pkgs.runCommand "ascii-art.png"
      {
        nativeBuildInputs = [ pkgs.imagemagick ];
      }
      ''
        magick -background none -fill white \
          -font ${pkgs.dejavu_fonts}/share/fonts/truetype/DejaVuSansMono.ttf \
          -pointsize 32 label:@${artFile} -trim +repage $out
      '';
in
lib.mkMerge [
  {
    # Local tools such as dictate must remain available independently of FCC.
    home.sessionPath = [ "$HOME/.local/bin" ];

    programs.bash = {
      enable = true;
      bashrcExtra = ''
        case ":$PATH:" in
          *":$HOME/.local/bin:"*) ;;
          *) export PATH="$HOME/.local/bin:$PATH" ;;
        esac
      '';
    };

    # Без settings: ~/.config/starship.toml пишет Noctalia, а не home-manager.
    # Starship перечитывает конфиг на каждом промпте, так что новая палитра
    # видна сразу
    programs.starship = {
      enable = true;
      enableBashIntegration = true;
    };

    programs.noctalia.settings.theme.templates.user.starship = {
      input_path = "${(pkgs.formats.toml { }).generate "starship-noctalia.toml" starshipSettings}";
      output_path = "$XDG_CONFIG_HOME/starship.toml";
    };
  }
  {
    programs.kitty = {
      enable = true;
      font = {
        name = "JetBrainsMono Nerd Font";
        size = 11;
      };
      settings = {
        confirm_os_window_close = 0;
        dynamic_background_opacity = true;
        background_opacity = "0.9";
        # Диктовка вставляет текст в kitty без фокуса (kitten @ send-text,
        # home/whisper-dictation.nix). Только через сокет в $XDG_RUNTIME_DIR
        # (доступен лишь тебе), kitty допишет к имени -<pid>
        allow_remote_control = "socket-only";
        listen_on = "unix:\${XDG_RUNTIME_DIR}/kitty";
      };
      # Цвета: themes/noctalia.conf рендерит Noctalia из активной палитры
      extraConfig = ''
        include themes/noctalia.conf
      '';
    };

    # GLib 2.88 не читает org.gnome.desktop.default-applications.terminal
    # (ключ помечен deprecated и ignored). «Открыть с помощью» для .desktop
    # с Terminal=true идёт в xdg-terminal-exec, иначе в зашитый список
    # (kgx, gnome-terminal, …). Kitty в этом списке нет, поэтому без
    # gnome-terminal запуск падает. kitty.desktop уже отдаёт X-TerminalArgExec=--.
    xdg.terminal-exec = {
      enable = true;
      settings = {
        default = [ "kitty.desktop" ];
        # Сессия: XDG_CURRENT_DESKTOP=niri. Список default — запасной,
        # если переменная окружения у процесса пустая.
        niri = [ "kitty.desktop" ];
      };
    };

    # Свой шаблон вместо встроенного kitty: тот же вход, но встроенный post_hook
    # пытается дописать include в kitty.conf, а это ссылка в read-only /nix/store.
    # Здесь хук только перечитывает цвета в запущенных kitty
    programs.noctalia.settings.theme.templates.user.kitty = {
      input_path = "${config.programs.noctalia.package}/share/noctalia/assets/templates/kitty/kitty.conf";
      output_path = "$XDG_CONFIG_HOME/kitty/themes/noctalia.conf";
      post_hook = "${pkgs.procps}/bin/pkill -USR1 kitty";
    };
  }
  {
    programs.micro = {
      enable = true;
      package = micro;
      settings = {
        colorscheme = "noctalia";
        # Подсветка строки с курсором — это фон, она закрасила бы прозрачность
        cursorline = false;
        # Перенос длинных строк по ширине окна (текст в файле не меняется)
        softwrap = true;
        # Перенос целыми словами, а не посередине слова (работает с softwrap)
        wordwrap = true;
      };
    };

    # Свой шаблон вместо community-шаблона micro: тот на каждую смену палитры
    # правит settings.json через jq, которого в окружении Noctalia нет, и
    # затирает файл, оставляя бэкап. Здесь settings.json задаёт home-manager
    programs.noctalia.settings.theme.templates.user.micro = {
      input_path = "${colorscheme}";
      output_path = "$XDG_CONFIG_HOME/micro/colorschemes/noctalia.micro";
    };
  }
  {
    programs.bash.initExtra = ''
      if [[ $- == *i* && -n $KITTY_WINDOW_ID ]]; then
        greet() {
          local theme=''${XDG_CONFIG_HOME:-$HOME/.config}/kitty/themes/noctalia.conf
          local colors=''${XDG_CONFIG_HOME:-$HOME/.config}/ascii-greeter-colors
          local win_w win_h target c1 dir img animation tmp width height i reveal remaining
          local -a frames
          # primary — тот же цвет Noctalia, что у активной рамки niri
          if [[ -r $colors ]]; then
            c1=$(sed -n 's/^primary=//p' "$colors")
          fi
          # запасной вариант: primary из kitty-темы, если шаблон ещё не отрендерен
          [[ -n $c1 ]] || c1=$(sed -n 's/^active_border_color[[:space:]]\+\(#[0-9a-fA-F]\{6\}\).*/\1/p' "$theme" | head -n1)
          [[ -n $c1 ]] || c1='#bfc0de'

          IFS=x read -r win_w win_h < <(${pkgs.kitty}/bin/kitten icat --print-window-size)
          (( win_w > 0 )) || win_w=1200
          # не шире 600 px и не шире 90% окна
          target=$(( win_w * 90 / 100 ))
          if (( target > 600 )); then target=600; fi

          dir=''${XDG_CACHE_HOME:-$HOME/.cache}/ascii-greeter
          img="$dir/''${target}-''${c1#\#}-opaque-reveal3-p12l8b0-$(basename ${artPng} .png).png"
          animation="''${img%.png}.gif"
          if [[ ! -f $img ]]; then
            mkdir -p "$dir"
            # Вариант на каждую ширину и цвет палитры: старое само не удаляется
            find "$dir" -maxdepth 1 -type f -mtime +30 -delete 2>/dev/null || true
            # Уменьшение размывает альфа-канал тонких линий: делаем буквы непрозрачными.
            ${pkgs.imagemagick}/bin/magick ${artPng} -resize "''${target}x" \
              -channel A -threshold 0 +channel -fill "$c1" -colorize 100 \
              -background none -gravity west -splice 8x0 \
              -gravity north -splice 0x12 "$img"
          fi

          if [[ ! -f $animation ]]; then
            read -r width height < <(${pkgs.imagemagick}/bin/magick "$img" -format '%w %h\n' info:)
            # 60 кадров по 50 мс: раскрытие слева направо с плавным замедлением.
            for (( i=0; i<60; i++ )); do
              remaining=$(( 59 - i ))
              reveal=$(( width - width * remaining * remaining * remaining / (59 * 59 * 59) ))
              (( reveal > 0 )) || reveal=1
              frames+=( '(' -clone 0 -crop "''${reveal}x''${height}+0+0" +repage
                -background none -gravity west -extent "''${width}x''${height}" ')' )
            done
            tmp="$animation.$BASHPID.tmp.gif"
            if ${pkgs.imagemagick}/bin/magick "$img" "''${frames[@]}" -delete 0 \
              -set delay 5 -dispose background -loop 1 "$tmp"; then
              mv -f "$tmp" "$animation"
            else
              rm -f "$tmp"
            fi
          fi
          [[ ! -f $animation ]] || img=$animation

          clear
          ${pkgs.kitty}/bin/kitten icat --clear --align left --fit none --loop 1 "$img"
        }
        if [[ -z $GREETER_SHOWN ]]; then
          export GREETER_SHOWN=1
          greet
        fi
      fi
    '';

    # primary совпадает с активной рамкой niri и обновляется при смене палитры.
    programs.noctalia.settings.theme.templates.user.ascii-greeter = {
      input_path = pkgs.writeText "ascii-greeter-colors" ''
        primary={{colors.primary.default.hex}}
        secondary={{colors.secondary.default.hex}}
        tertiary={{colors.tertiary.default.hex}}
      '';
      output_path = "$XDG_CONFIG_HOME/ascii-greeter-colors";
    };
  }
]
