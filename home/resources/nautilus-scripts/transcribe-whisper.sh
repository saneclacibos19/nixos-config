#!/usr/bin/env bash
set -euo pipefail
umask 077

notify() { notify-send -a "Whisper" "$@" >/dev/null 2>&1 || true; }
fail() { echo "$1" >&2; notify "Ошибка расшифровки" "$2"; exit 1; }

if [ "$#" -ne 1 ]; then
  echo 'Usage: transcribe-whisper AUDIO_OR_VIDEO' >&2
  exit 1
fi
[ -f "$1" ] || fail "Not a regular file: $1" "Файл не найден: $1"

source=$(realpath -s -- "$1")
dir=$(dirname -- "$source")
name=$(basename -- "$source")
stem=${name%.*}
[ -n "$stem" ] || stem=$name
target="$dir/$stem.txt"
if [ -e "$target" ] || [ -L "$target" ]; then
  fail "Output already exists: $target" "Файл уже существует: $target"
fi

tmp=$(mktemp -d "$dir/.whisper.XXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

ffmpeg -nostdin -hide_banner -loglevel error -n -i "$source" \
  -map 0:a:0 -vn -ar 16000 -ac 1 -c:a pcm_s16le "$tmp/audio.wav" ||
  fail "Audio decoding failed: $source" "Не удалось прочитать аудио: $source"
whisper-cli -m '@model@' -f "$tmp/audio.wav" \
  -l ru -otxt -of "$tmp/result" --no-prints >/dev/null ||
  fail "Whisper inference failed: $source" "Не удалось распознать речь: $source"
if ! grep -q '[^[:space:]]' "$tmp/result.txt"; then
  fail "No speech recognized: $source" "Речь не распознана: $source"
fi

# Publish atomically; even a directory appearing at the target must be rejected.
ln -T -- "$tmp/result.txt" "$target" ||
  fail "Cannot publish output: $target" "Не удалось сохранить текст: $target"
printf '%s\n' "$target"
