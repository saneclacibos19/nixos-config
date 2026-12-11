{ lib, pkgs, ... }:
let
  # ── nautilus ──
  # Nautilus, который не завершается после закрытия последнего окна.
  # Штатно процесс выходит через ~10 с простоя, и следующий запуск снова
  # холодный (~1 с). С g_application_hold он остаётся резидентным, и новое
  # окно открывается за ~80 мс. Полный выход: systemctl --user stop nautilus.
  nautilus = pkgs.nautilus.overrideAttrs (old: {
    postPatch = (old.postPatch or "") + ''
        hook='G_APPLICATION_CLASS (nautilus_application_parent_class)->startup (G_APPLICATION (self));'
        if grep -Fq "$hook" src/nautilus-application.c; then
          substituteInPlace src/nautilus-application.c \
            --replace-fail "$hook" "$hook
      g_application_hold (G_APPLICATION (self));"
        else
          echo "nautilus: строка startup не найдена, резидентный hold пропущен" >&2
        fi
    '';
    # D-Bus-активация (nautilus-fast, порталы "показать в папке") запускает
    # nautilus.service, а не отдельный процесс в обход systemd. Иначе такой
    # процесс занимает имя на шине, и сервис не может стартовать.
    postInstall = (old.postInstall or "") + ''
      for f in $out/share/dbus-1/services/*.service; do
        echo "SystemdService=nautilus.service" >> "$f"
      done
    '';
  });

  # Мгновенное открытие окна: D-Bus вызов в уже запущенный Nautilus
  # вместо старта нового GTK-процесса-клиента (~85 мс против ~180 мс).
  nautilus-fast = pkgs.writeShellScriptBin "nautilus-fast" ''
    if [ $# -eq 0 ]; then
      ${pkgs.systemd}/bin/busctl --user call org.gnome.Nautilus /org/gnome/Nautilus \
        org.gtk.Actions Activate 'sava{sv}' new-window 0 0 >/dev/null && exit 0
    fi
    # Открытие конкретных путей/URI (или сервис недоступен) — через обычный клиент
    exec ${nautilus}/bin/nautilus --new-window "$@"
  '';
  # ── nautilus-scripts ──
  tools = with pkgs; [
    imagemagick
    pngquant
    ffmpeg
    poppler-utils # pdftoppm, pdftotext
    ghostscript
    qpdf
    pandoc
    libnotify
    libreoffice
    transcribe-whisper
  ];

  nconv =
    (pkgs.writeShellScriptBin "nconv" ''
      export PATH=${lib.makeBinPath tools}:/etc/profiles/per-user/$USER/bin:$PATH
      exec ${pkgs.bash}/bin/bash ${./resources/nautilus-scripts/nconv.sh} "$@"
    '').overrideAttrs
      (old: {
        checkPhase = (old.checkPhase or "") + ''
          ${pkgs.shellcheck}/bin/shellcheck ${./resources/nautilus-scripts/nconv.sh}
          ${pkgs.python3}/bin/python3 ${./resources/nautilus-scripts/test_nconv.py} \
            ${./resources/nautilus-scripts/nconv.sh}
        '';
      });

  # Vulkan acceleration for Radeon 780M; plain pkgs.whisper-cpp is the CPU fallback.
  whisper = pkgs.whisper-cpp.override { vulkanSupport = true; };
  whisperModel = pkgs.fetchurl {
    name = "ggml-large-v3-turbo-q5_0.bin";
    url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-large-v3-turbo-q5_0.bin";
    hash = "sha256-OUIhcJzVrR9AxG5gMcphvOiJMebgiMGIKUxtWlX/p+I=";
  };
  transcribe-whisper = pkgs.writeShellApplication {
    name = "transcribe-whisper";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.ffmpeg
      whisper
      pkgs.libnotify
    ];
    text = lib.replaceStrings [ "@model@" ] [ (toString whisperModel) ] (
      builtins.readFile ./resources/nautilus-scripts/transcribe-whisper.sh
    );
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      # Test the resource directly so fake engines need no model or GPU.
      ${pkgs.python3}/bin/python3 ${./resources/nautilus-scripts/test_transcribe_whisper.py} \
        ${./resources/nautilus-scripts/transcribe-whisper.sh}
    '';
  };

  nautilus-7z = pkgs.writeShellScriptBin "nautilus-7z" ''
    export PATH=${
      lib.makeBinPath (
        with pkgs;
        [
          p7zip
          coreutils
          libnotify
        ]
      )
    }:$PATH
    set -u
    level="$1"
    shift
    notify() {
      notify-send -a "Сжатие" "$1" "''${2-}" >/dev/null 2>&1 || true
    }
    if [ "$#" -eq 0 ]; then
      notify "Нечего сжимать" "Выделите файлы или папки"
      exit 1
    fi
    outdir="$PWD"
    files=()
    for item in "$@"; do
      # Search results may contain remote locations; only local files are supported.
      case "$item" in
        *://*) notify "Пропущено" "Удалённый путь: $item"; continue ;;
      esac
      if [ ! -e "$item" ]; then
        notify "Пропущено" "Не найдено: $item"
        continue
      fi
      files+=("$(realpath -- "$item")")
    done
    [ "''${#files[@]}" -gt 0 ] || exit 1
    # Use relative names for selections from one directory.
    base_dir="$(dirname -- "''${files[0]}")"
    cd -- "$base_dir" || exit 1
    names=()
    for path in "''${files[@]}"; do
      if [ "$(dirname -- "$path")" = "$base_dir" ]; then
        names+=("./$(basename -- "$path")")
      else
        names+=("$path")
      fi
    done
    if [ "''${#files[@]}" -eq 1 ]; then
      name="$(basename -- "''${files[0]}")"
    else
      name="$(basename -- "$outdir")"
    fi
    [ "$name" = "/" ] && name="Архив"
    archive="$outdir/$name.7z"
    counter=2
    while [ -e "$archive" ]; do
      archive="$outdir/$name ($counter).7z"
      counter=$((counter + 1))
    done
    if 7z a -t7z -mx="$level" -m0=lzma2 -bso0 -bsp0 "$archive" "''${names[@]}"; then
      notify "Готово" "$(basename -- "$archive") — уровень $level"
    else
      notify "Ошибка сжатия" "7z, уровень $level"
      exit 1
    fi
  '';
  levels = [
    {
      n = 0;
      hint = "без сжатия";
    }
    {
      n = 1;
      hint = "самый быстрый";
    }
    {
      n = 3;
      hint = "быстрый";
    }
    {
      n = 5;
      hint = "обычный";
    }
    {
      n = 7;
      hint = "сильный";
    }
    {
      n = 9;
      hint = "максимум";
    }
  ];

  # Subdirectory -> menu entries with nconv arguments.
  menu = {
    "Конвертировать" =
      map
        (t: {
          name = "В ${lib.toUpper t}";
          args = "to ${t}";
        })
        [
          "png"
          "jpg"
          "webp"
          "ico"
          "pdf"
          "mp4"
          "gif"
          "mp3"
          "wav"
          "docx"
          "md"
          "txt"
          "html"
        ];

    "Картинки" = [
      {
        name = "Сжать (качество 85)";
        args = "compress-img 85";
      }
      {
        name = "Сжать (качество 70)";
        args = "compress-img 70";
      }
      {
        name = "Сжать (сильно, 50)";
        args = "compress-img 50";
      }
      {
        name = "Уменьшить до 1920 px";
        args = "resize-img 1920";
      }
      {
        name = "Уменьшить до 1280 px";
        args = "resize-img 1280";
      }
      {
        name = "Уменьшить до 800 px";
        args = "resize-img 800";
      }
    ];

    "PDF" = [
      {
        name = "Объединить выбранные PDF";
        args = "pdf-merge -";
      }
      {
        name = "Сжать PDF (printer, мягко)";
        args = "pdf-compress printer";
      }
      {
        name = "Сжать PDF (ebook, средне)";
        args = "pdf-compress ebook";
      }
      {
        name = "Сжать PDF (screen, сильно)";
        args = "pdf-compress screen";
      }
      {
        name = "Разрезать на страницы";
        args = "pdf-split -";
      }
    ];

    "Звук и текст" = [
      {
        name = "Извлечь звук (MP3)";
        args = "audio mp3";
      }
      {
        name = "Извлечь звук (без перекодирования)";
        args = "audio copy";
      }
      {
        name = "Извлечь текст (Parakeet, быстро)";
        args = "stt -";
      }
      {
        name = "Извлечь текст (Whisper, ru)";
        args = "stt-whisper -";
      }
    ];
  };

  conversionEntries = lib.concatMapAttrs (
    dir: items:
    lib.listToAttrs (
      map (item: {
        name = "nautilus/scripts/${dir}/${item.name}";
        value = {
          executable = true;
          text = ''
            #!/bin/sh
            exec ${nconv}/bin/nconv ${item.args} "$@"
          '';
        };
      }) items
    )
  ) menu;

  compressEntries = lib.listToAttrs (
    map (level: {
      name = "nautilus/scripts/Сжать/Уровень ${toString level.n} — ${level.hint}";
      value = {
        executable = true;
        text = ''
          #!/bin/sh
          exec ${nautilus-7z}/bin/nautilus-7z ${toString level.n} "$@"
        '';
      };
    }) levels
  );
in
lib.mkMerge [
  {
    home.packages = [
      nautilus
      nautilus-fast
    ];

    # Nautilus постоянно в фоне (вместо spawn-at-startup), с перезапуском при выходе
    systemd.user.services.nautilus = {
      Unit = {
        Description = "Nautilus resident service";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
        # Не прекращать перезапуски после нескольких неудач подряд
        StartLimitIntervalSec = 0;
      };
      Service = {
        Type = "dbus";
        BusName = "org.gnome.Nautilus";
        ExecStart = "${nautilus}/bin/nautilus --gapplication-service";
        Restart = "always";
        RestartSec = 1;
        # glibc по умолчанию не отдаёт освобождённую кучу системе: после закрытия
        # окон RSS не падает. Низкий порог trim и меньше арен возвращают память.
        Environment = [
          "MALLOC_TRIM_THRESHOLD_=131072"
          "MALLOC_ARENA_MAX=2"
        ];
        # 25 МБ — потолок для простоя. memory.high не резервирование, а тормоз:
        # упёршись в него, процесс уходит в reclaim на каждой аллокации (за сессию
        # 46 236 срабатываний, кэш сжимался до 2 МБ — отсюда лаги прокрутки).
        # Поэтому nautilus-memguard поднимает его до 512 МБ, пока открыто окно.
        MemoryHigh = "25M";
      };
      # Резидентность оставлена: замерено на этой машине — окно из резидентного
      # процесса открывается за 86–110 мс, а из остановленного 643–695 мс.
      # Плата за это не 98 МБ (это RSS с общими библиотеками GTK), а ~13–16 МБ
      # реально занятой памяти.
      # Ниже 24 МБ ужимать нельзя: при MemoryHigh=10M окно открывается 403–582 мс,
      # то есть медленнее, чем без резидентности — всё выехало в zram и
      # возвращается с задержкой. 24 МБ и 32 МБ дают те же ~100 мс, что и 400 МБ.
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # Гибкий memory.high у nautilus: 25 МБ, пока окон нет, 512 МБ, пока есть окно
    systemd.user.services.nautilus-memguard = {
      Unit.Description = "Nautilus: memory.high 25 МБ без окна / 512 МБ с окном";
      Service = {
        ExecStart = pkgs.writers.writeBash "nautilus-memguard" ''
          while :; do
            f=/sys/fs/cgroup$(${pkgs.systemd}/bin/systemctl --user show -p ControlGroup --value nautilus.service)/memory.high
            if [ -w "$f" ]; then
              if ${pkgs.niri}/bin/niri msg -j windows | grep -q org.gnome.Nautilus
              then echo 536870912 > "$f"; else echo 26214400 > "$f"; fi
            fi
            sleep 5
          done
        '';
        Restart = "always";
      };
      Install.WantedBy = [ "default.target" ];
    };

    # Лаунчер запускает быстрый путь вместо `nautilus --new-window`
    xdg.desktopEntries."org.gnome.Nautilus" = {
      name = "Файлы";
      icon = "org.gnome.Nautilus";
      exec = "nautilus-fast %U";
      terminal = false;
      categories = [
        "GNOME"
        "GTK"
        "Utility"
        "Core"
        "FileManager"
      ];
      mimeType = [ "inode/directory" ];
      startupNotify = true;
    };
  }
  {
    home.packages = [
      nconv
      transcribe-whisper
    ];
    xdg.dataFile = conversionEntries // compressEntries;
  }
]
