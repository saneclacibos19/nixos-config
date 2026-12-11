{ config, pkgs, ... }:
let
  # GigaAM v4 RNNT Q8_0: ru+en, регистр и пунктуацию отдаёт сама модель.
  gigaamModel = pkgs.fetchurl {
    name = "gigaam-v4-e2e-rnnt-Q8_0.gguf";
    url = "https://huggingface.co/handy-computer/gigaam-v4-e2e-rnnt-gguf/resolve/442d9ac7b0e71f6db48ad8021600a51bf48509c8/gigaam-v4-e2e-rnnt-Q8_0.gguf";
    hash = "sha256-3r1hebmUi+ulxgwJRCheV39zJhDdUN7hIziE5LRuPik=";
  };

  # Распознавание одним процессом: блоки 5–8 с и модель в памяти, без HTTP и порта.
  # Чистый Rust (wavo, те же GGUF): Vulkan на 780M, откат на CPU; affinity к
  # физическим ядрам ставит сам бинарник.
  dictation-asr-bin = pkgs.rustPlatform.buildRustPackage {
    pname = "dictation-asr";
    version = "0.1.0";
    src = ./resources/dictation-rs;
    cargoLock.lockFile = ./resources/dictation-rs/Cargo.lock;
  };

  dictation-asr = pkgs.writeShellScriptBin "dictation-asr" ''
    DICTATION_MODEL=${gigaamModel} exec ${dictation-asr-bin}/bin/dictation-asr "$@"
  '';

  systemctl = "${pkgs.systemd}/bin/systemctl";

  # transcribe /путь/запись.aac → /путь/запись.txt; без облака и перезаписи.
  transcribe = pkgs.writeTextFile {
    name = "transcribe";
    destination = "/bin/transcribe";
    executable = true;
    text = ''
      #!${pkgs.python3}/bin/python3
      import fcntl
      import os
      from pathlib import Path
      import re
      import subprocess
      import sys
      import tempfile
      import wave

      def transcribe_file(source):
          source = Path(source).expanduser().absolute()
          if not source.is_file():
              raise FileNotFoundError(f"Нет аудиофайла: {source}")
          target = source.with_suffix(".txt")
          if target.exists() or target.is_symlink():
              raise FileExistsError(f"Файл уже существует, не перезаписываю: {target}")
          runtime = Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")) / "dictate"
          runtime.mkdir(parents=True, exist_ok=True)
          with (runtime / "lock").open("a") as lock:
              try:
                  fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
              except BlockingIOError:
                  raise RuntimeError("Уже идёт распознавание. Дождись его окончания.") from None
              state = subprocess.run(
                  ["${systemctl}", "--user", "show", "dictate-rec",
                   "--property=ActiveState", "--value"],
                  stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
              )
              if any(s not in ("inactive", "failed") for s in state.stdout.split()):
                  raise RuntimeError("Сначала заверши микрофонную диктовку.")
              # Рядом с результатом: приватные временные данные и атомарная публикация.
              with tempfile.TemporaryDirectory(prefix=".transcribe-", dir=target.parent) as tmp:
                  tmp = Path(tmp)
                  wav = tmp / "audio.wav"
                  subprocess.run(
                      ["${pkgs.ffmpeg}/bin/ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "error",
                       "-n", "-i", str(source), "-map", "0:a:0", "-vn", "-ar", "16000",
                       "-ac", "1", "-c:a", "pcm_s16le", str(wav)], check=True,
                  )
                  silence = subprocess.run(
                      ["${pkgs.ffmpeg}/bin/ffmpeg", "-nostdin", "-hide_banner", "-i", str(wav),
                       "-af", "silencedetect=noise=-35dB:d=0.25", "-f", "null", "-"],
                      check=True, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True,
                  )
                  pauses = [float(end) - float(duration) / 2 for end, duration in re.findall(
                      r"silence_end: ([0-9.]+) \| silence_duration: ([0-9.]+)", silence.stderr)]
                  chunks = tmp / "chunks"
                  chunks.mkdir()
                  with wave.open(str(wav)) as audio:
                      rate, total = audio.getframerate(), audio.getnframes()
                      if not total:
                          raise ValueError("Аудиозапись пустая.")
                      boundaries = [0]
                      while total - boundaries[-1] > 24 * rate:
                          candidates = [round(p * rate) for p in pauses
                                        if boundaries[-1] + 12 * rate <= p * rate <= boundaries[-1] + 24 * rate]
                          # shortcut: без пауз за 24 с граница жёсткая; для непрерывной речи нужен overlap.
                          boundaries.append(max(candidates) if candidates else boundaries[-1] + 24 * rate)
                      boundaries.append(total)
                      for i, (start, end) in enumerate(zip(boundaries, boundaries[1:])):
                          audio.setpos(start)
                          with wave.open(str(chunks / f"{i:06d}.wav"), "wb") as chunk:
                              chunk.setparams(audio.getparams())
                              chunk.writeframes(audio.readframes(end - start))
                  output = tmp / "text"
                  subprocess.run(
                      ["${dictation-asr}/bin/dictation-asr", "blocks", str(chunks),
                       "--output-dir", str(output)],
                      check=True, stdout=subprocess.DEVNULL,
                  )
                  parts = [(output / f"{i:06d}.txt").read_text().strip()
                           for i in range(len(boundaries) - 1)]
                  text = "\n".join(p for p in parts if p)
                  if not text:
                      raise ValueError("Речь не распознана; TXT не создан.")
                  result = tmp / "result.txt"
                  result.write_text(text + "\n")
                  result.chmod(0o600)
                  # link атомарен и откажет при любой коллизии, включая появившийся позже симлинк.
                  os.link(result, target)
          return target

      if __name__ == "__main__":
          if sys.argv[1:] in (["--help"], ["-h"]):
              print("Использование: transcribe /путь/аудиозапись\nРезультат: рядом, с расширением .txt; существующий файл не перезаписывается.")
              sys.exit(0)
          if len(sys.argv) != 2:
              sys.exit("Использование: transcribe /путь/аудиозапись")
          try:
              print(transcribe_file(sys.argv[1]))
          except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as error:
              sys.exit(f"Ошибка расшифровки: {error}")
    '';
    # Проверки потери/перезаписи данных входят в сборку, без модели и микрофона.
    checkPhase = ''
      ${pkgs.python3}/bin/python3 - "$target" <<'PY'
      import fcntl
      import os
      from pathlib import Path
      import runpy
      import subprocess
      import sys
      import tempfile
      from types import SimpleNamespace
      from unittest.mock import patch
      import wave

      transcribe_file = runpy.run_path(sys.argv[1])["transcribe_file"]
      with tempfile.TemporaryDirectory() as directory:
          directory = Path(directory)
          source = directory / "аудио с пробелом;$(не-команда).aac"
          source.write_bytes(b"original")
          target = source.with_suffix(".txt")
          mode = "ok"
          def fake_run(command, **kwargs):
              if command[0].endswith("/systemctl"):
                  return SimpleNamespace(stdout="active" if mode == "busy" else "inactive\ninactive")
              if "-af" in command:
                  return SimpleNamespace(stderr="")
              if command[0].endswith("/ffmpeg"):
                  if mode == "fail":
                      raise subprocess.CalledProcessError(1, command)
                  with wave.open(command[-1], "wb") as wav:
                      wav.setparams((1, 2, 16000, 0, "NONE", "not compressed"))
                      wav.writeframes(b"\0\0" * 50 * 16000)
                  return SimpleNamespace()
              assert command[0].endswith("/dictation-asr")
              chunks = Path(command[2])
              output = Path(command[command.index("--output-dir") + 1])
              output.mkdir()
              frames = 0
              for chunk in sorted(chunks.glob("*.wav")):
                  with wave.open(str(chunk)) as wav:
                      frames += wav.getnframes()
                  (output / (chunk.stem + ".txt")).write_text(chunk.stem)
              assert frames == 50 * 16000
              if mode == "collision":
                  target.write_text("other writer")
              return SimpleNamespace()

          with patch.dict(os.environ, XDG_RUNTIME_DIR=str(directory / "runtime")), patch("subprocess.run", side_effect=fake_run):
              assert transcribe_file(source) == target
              assert target.read_text() == "000000\n000001\n000002\n"
              assert target.stat().st_mode & 0o777 == 0o600
              try:
                  transcribe_file(source)
              except FileExistsError:
                  pass
              else:
                  raise AssertionError("Existing output overwritten")
              target.unlink()
              with (directory / "runtime/dictate/lock").open("a") as lock:
                  fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                  try:
                      transcribe_file(source)
                  except RuntimeError:
                      pass
                  else:
                      raise AssertionError("Concurrent recognition allowed")
              for mode, expected in [("busy", RuntimeError), ("fail", subprocess.CalledProcessError), ("collision", FileExistsError)]:
                  try:
                      transcribe_file(source)
                  except expected:
                      pass
                  else:
                      raise AssertionError(mode)
                  assert not list(directory.glob(".transcribe-*"))
              assert target.read_text() == "other writer"
              target.unlink()
              target.symlink_to(directory / "missing.txt")
              try:
                  transcribe_file(source)
              except FileExistsError:
                  pass
              else:
                  raise AssertionError("Dangling symlink followed")
              assert source.read_bytes() == b"original"
      print("transcribe: safety and segmentation checks passed")
      PY
    '';
  };

  # Вставка через буфер обмена: текст → clipboard и primary, затем Shift+Insert
  # (ydotool, system/whisper-dictation.nix). Посимвольный набор не годится:
  # `ydotool type` умеет только US-латиницу, а wtype в niri теряет первую букву.
  # Shift+Insert вставляет clipboard в GTK/Qt/Firefox/Chromium и primary в kitty.
  whisper-paste = pkgs.writeShellApplication {
    name = "whisper-paste";
    runtimeInputs = [
      pkgs.wl-clipboard
      pkgs.ydotool
    ];
    text = ''
      export YDOTOOL_SOCKET="''${YDOTOOL_SOCKET:-/run/ydotoold/socket}"
      wl-copy -- "$1"
      wl-copy --primary -- "$1"
      # wl-copy уходит в фон раньше, чем буфер реально сменится: проверяем,
      # что оба буфера отдают наш текст. Обычно готово с первой проверки
      # (~15 мс), 1 с — лишь предел на случай подвисания
      for _ in $(seq 100); do
        [ "$(wl-paste --no-newline 2>/dev/null)" = "$1" ] &&
          [ "$(wl-paste --primary --no-newline 2>/dev/null)" = "$1" ] && break
        sleep 0.01
      done
      # Стоп диктовки — Super+/, и короткая фраза распознаётся быстрее, чем
      # отпускается Super. Модификаторы у всех клавиатур в niri общие, так что
      # приложение получило бы Super+Shift+Insert и ничего не вставило.
      # Поэтому сначала отпускаем модификаторы от имени виртуальной клавиатуры
      # (125/126 = META, 29/97 = CTRL, 56/100 = ALT, 54 = RIGHTSHIFT),
      # затем Shift+Insert (42 = LEFTSHIFT, 110 = INSERT) — одним вызовом
      ydotool key -d 8 125:0 126:0 29:0 97:0 56:0 100:0 54:0 42:1 110:1 110:0 42:0
    '';
  };

  # Переключатель диктовки, вызывается из niri по Mod+Slash.
  # 1-е нажатие: старт записи; dictate-asr грузит модель и распознаёт готовые
  #              части по 5–8 секунд, пока запись продолжается.
  # 2-е нажатие: стоп записи → остаток распознавания → вставка.
  # В простое не работает ничего.
  dictate = pkgs.writeShellApplication {
    name = "dictate";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.gnused
      pkgs.jq
      pkgs.wl-clipboard
      pkgs.systemd
      pkgs.util-linux # flock
      pkgs.libnotify
      pkgs.kitty # kitten @
      whisper-paste
    ];
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      ${pkgs.python3}/bin/python3 ${./resources/dictation/test_toggle.py} "$target" "${systemctl}"
    '';
    text = ''
      state="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/dictate"
      umask 077
      mkdir -p "$state"
      chmod 700 "$state"
      wav="$state/recording.wav"

      # Состояние для панельки dictation-osd: recording / transcribing / idle.
      # Через временный файл, чтобы панель не прочла его наполовину записанным
      osd() {
        printf '%s\n' "$1" > "$state/status.tmp"
        mv "$state/status.tmp" "$state/status"
      }


      # Mod+Escape во время диктовки отменяет её. niri перечитывает конфиг при
      # изменении файла, так что бинд живёт только пока идёт запись
      # (~/.config/niri/dictate.kdl, подключён последним в config.kdl и на это
      # время перекрывает обычный Mod+Escape — разблокировку клавиш)
      escape_bind() {
        local f="''${XDG_CONFIG_HOME:-$HOME/.config}/niri/dictate.kdl"
        if [ "$1" = on ]; then
          echo 'binds { Mod+Escape repeat=false allow-inhibiting=false { spawn "dictate" "cancel"; }; }' > "$f.tmp"
        else
          : > "$f.tmp"
        fi
        mv "$f.tmp" "$f"
      }

      # Escape может прийти, пока systemd ещё запускает запись/worker.
      abort_cancelled_start() {
        if [ -e "$state/cancel" ]; then
          ${systemctl} --user stop dictate-rec dictate-asr 2>/dev/null || true
          escape_bind off
          osd idle
          exit 0
        fi
      }

      # ── Отмена (Mod+Escape) ──
      # Без блокировки: во время распознавания её держит «стоп».
      # Метка cancel говорит ему ничего не вставлять
      if [ "''${1:-}" = cancel ]; then
        escape_bind off
        touch "$state/cancel"
        ${systemctl} --user stop dictate-rec dictate-asr || true
        osd idle
        exit 0
      fi

      # Один вызов за раз: пока идёт распознавание, новые нажатия игнорируются.
      # Иначе лишнее нажатие (или автоповтор клавиши) удаляло запись и
      # останавливало сервер посреди распознавания
      exec 9> "$state/lock"
      flock -n 9 || exit 0

      # ── Старт ──
      if ! ${systemctl} --user is-active --quiet dictate-rec; then
        # Не переиспользуем файлы, пока прежний worker ещё работает.
        if ${systemctl} --user is-active --quiet dictate-asr; then
          notify-send -a Диктовка -u critical "Предыдущая диктовка не завершена" "Нажми Win+Escape для отмены." || true
          exit 1
        fi
        # Панель (home/resources/dictation-osd, Rust) живёт только на время диктовки:
        # запускается первой, чтобы появиться сразу, и сама выходит, когда скроется
        osd recording
        ${systemctl} --user is-active --quiet dictate-osd ||
          systemd-run --user --quiet --collect --unit=dictate-osd \
            --setenv=DICTATE_OSD_CAVA=${cavaConfig} \
            --setenv=PATH=${pkgs.cava}/bin \
            ${osd}/bin/dictation-osd
        rm -f "$wav" "$state/cancel" "$state/kitty"
        rm -f "$state/recording.done" "$state/asr.done" "$state/asr.error" "$state/transcript"
        # Запоминаем окно, где начали диктовать. Окна в фокусе не было
        # (пустой рабочий стол) — текст уйдёт только в буфер обмена
        win=$(niri msg --json focused-window || echo null)
        jq -r '.id // empty' <<< "$win" > "$state/window"
        # kitty принимает текст в своё окно и без фокуса (send-text через сокет,
        # home/kitty.nix): запоминаем сокет и id окна kitty, где был курсор
        if [ "$(jq -r '.app_id // empty' <<< "$win")" = kitty ]; then
          sock="unix:''${XDG_RUNTIME_DIR}/kitty-$(jq -r .pid <<< "$win")"
          kid=$(kitten @ --to "$sock" ls 2>/dev/null | jq -r 'first(.[] | select(.is_focused) | .tabs[] | select(.is_focused) | .windows[] | select(.is_focused) | .id) // empty' || true)
          [ -n "$kid" ] && echo "$sock $kid" > "$state/kitty"
        fi
        escape_bind on
        abort_cancelled_start
        if ! systemd-run --user --quiet --collect --unit=dictate-rec \
            --property=SuccessExitStatus=255 \
            --property=UMask=0077 \
            ${pkgs.ffmpeg}/bin/ffmpeg -nostdin -loglevel error \
              -f pulse -i default -ar 16000 -ac 1 -c:a pcm_s16le -flush_packets 1 -y "$wav"; then
          escape_bind off
          osd idle
          exit 1
        fi
        abort_cancelled_start
        if ! systemd-run --user --quiet --collect --unit=dictate-asr \
            --property=UMask=0077 \
            ${dictation-asr}/bin/dictation-asr worker "$state"; then
          ${systemctl} --user stop dictate-rec || true
          escape_bind off
          osd idle
          exit 1
        fi
        abort_cancelled_start
        exit 0
      fi

      # ── Стоп ──
      escape_bind off
      osd transcribing
      # SIGTERM: ffmpeg дописывает заголовок WAV и выходит
      ${systemctl} --user stop dictate-rec
      touch "$state/recording.done"

      # Меньше ~0.3 с звука — случайное нажатие
      if [ "$(stat -c %s "$wav" 2>/dev/null || echo 0)" -lt 10000 ]; then
        touch "$state/cancel"
        ${systemctl} --user stop dictate-asr || true
        osd idle
        exit 0
      fi

      # Основная речь уже распознана. Ждём только очередь и последнюю часть.
      deadline=$((SECONDS + 130))
      while [ ! -e "$state/asr.done" ] && (( SECONDS < deadline )); do
        ${systemctl} --user is-active --quiet dictate-asr || break
        sleep 0.02
      done
      if [ -e "$state/cancel" ]; then
        osd idle
        exit 0
      fi
      if [ ! -e "$state/asr.done" ] || [ -e "$state/asr.error" ] || [ ! -f "$state/transcript" ]; then
        ${systemctl} --user stop dictate-asr || true
        osd idle
        notify-send -a Диктовка -u critical "Ошибка распознавания" "Запись сохранена до следующей диктовки. Проверь journalctl --user -u dictate-asr." || true
        exit 1
      fi
      text=$(cat "$state/transcript")
      # Распознали — снимаем блокировку до вставки: wl-copy остаётся висеть
      # в фоне с буфером обмена и иначе держал бы её вечно
      flock -u 9

      text=$(printf '%s' "$text" | tr '\n' ' ' | sed -E 's/^ +| +$//g; s/ +/ /g')

      if [ -z "$text" ]; then
        osd idle
        exit 0
      fi

      # Отменили, пока шло распознавание
      if [ -e "$state/cancel" ]; then
        osd idle
        exit 0
      fi

      # Сначала в буфер обмена: что бы ни случилось со вставкой, текст не пропадёт
      wl-copy -- "$text"

      target=$(cat "$state/window" 2>/dev/null || true)
      current=$(niri msg --json focused-window | jq -r '.id // empty' || true)
      read -r ksock kid < "$state/kitty" 2>/dev/null || true

      # Фокус не менялся — обычная вставка. Иначе окно не трогаем: Wayland не
      # даёт печатать в окно без фокуса, это умеет только kitty через свой сокет.
      # Не вышло — текст в буфере обмена.
      # shortcut: браузеры и Electron при смене окна получают только буфер;
      # вставка в них без фокуса требует отдельного расширения под каждое
      if [ -n "$target" ] && [ "$target" = "$current" ]; then
        whisper-paste "$text"
      elif [ -n "''${kid:-}" ] && kitten @ --to "$ksock" send-text --match "id:$kid" --bracketed-paste=auto -- "$text"; then
        :
      else
        notify-send -a Диктовка -i edit-paste "Текст в буфере обмена" "$text" || true
      fi
      osd idle
    '';
  };

  # Панелька диктовки (home/resources/dictation-osd): эквалайзер на Rust, рисует сама
  # через Wayland, без Qt — ~4 МБ памяти и ~1.5% ядра во время диктовки
  osd = pkgs.rustPlatform.buildRustPackage {
    pname = "dictation-osd";
    version = "0.1.0";
    src = ./resources/dictation-osd;
    cargoLock.lockFile = ./resources/dictation-osd/Cargo.lock;
  };

  # cava отдаёт уровни микрофона панельке: 10 полос (как BARS в dictation-osd), числа 0–100 через «;»
  cavaConfig = pkgs.writeText "dictation-osd-cava" ''
    [general]
    bars = 10
    # 45 кадров/с: плавно и вдвое дешевле 60 (коэффициенты сглаживания в dictation-osd под 45)
    framerate = 45
    # Чувствительность фиксированная: autosens в тишине раскачивает шум ноутбука.
    # Остаток шума отсекает адаптивный порог в dictation-osd
    autosens = 0
    sensitivity = 700
    # Ниже 120 Гц только гул вентилятора, выше 8 кГц — шипение
    lower_cutoff_freq = 120
    higher_cutoff_freq = 8000
    [input]
    method = pulse
    source = @DEFAULT_SOURCE@
    [output]
    method = raw
    raw_target = /dev/stdout
    data_format = ascii
    ascii_max_range = 100
    channels = mono
    [smoothing]
    # Сильнее гасим скачки между кадрами (по умолчанию 77; выше — плавнее, но медленнее)
    noise_reduction = 80
  '';

  # Шаблон Noctalia: при смене палитры она перепишет colors.json, панель подхватит
  osdColors = pkgs.writeText "dictation-osd-colors.json" ''
    {
      "surface": "{{colors.surface.default.hex}}",
      "primary": "{{colors.primary.default.hex}}",
      "tertiary": "{{colors.tertiary.default.hex}}"
    }
  '';

  # Super+/ на русской раскладке: там эта клавиша даёт «.», и niri видит Mod+Period,
  # который занят expel-window-from-column. По символу их не различить, поэтому
  # Mod+Period смотрит раскладку: русская — диктовка, иначе — expel как раньше
  dictate-period = pkgs.writeShellApplication {
    name = "dictate-period";
    runtimeInputs = [
      pkgs.jq
      dictate
    ];
    text = ''
      if [ "$(niri msg --json keyboard-layouts | jq -r '.names[.current_idx]')" = Russian ]; then
        exec dictate
      fi
      exec niri msg action expel-window-from-column
    '';
  };
in
{
  home.packages = [
    dictate
    dictate-period
    transcribe
  ];

  # Точечное применение без активации других незавершённых системных изменений.
  home.file.".local/bin/dictate".source = "${dictate}/bin/dictate";
  home.file.".local/bin/dictate-period".source = "${dictate-period}/bin/dictate-period";

  programs.noctalia.settings.theme.templates.user.dictation-osd = {
    input_path = "${osdColors}";
    output_path = "$XDG_CONFIG_HOME/dictation-osd/colors.json";
  };

}
