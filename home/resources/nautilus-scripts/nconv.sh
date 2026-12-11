#!/usr/bin/env bash
# nconv <action> <parameter|-> file...
# Actions: to, compress-img, resize-img, pdf-merge, pdf-compress, pdf-split, audio, stt, stt-whisper.
# Results are saved next to the source; existing files are not intentionally replaced.
# Dependencies are supplied by home/nautilus-scripts.nix.

action="$1"; arg="$2"; shift 2

log="${XDG_RUNTIME_DIR:-/tmp}/nconv.log"
: > "$log"

notify() { notify-send -a "Файлы" "Конвертация" "$1" || true; }

# Find an available name: "base.ext", then "base (1).ext", etc.
uniq_out() {
  local out="$1.$2" n=1
  while [ -e "$out" ]; do out="$1 ($n).$2"; n=$((n+1)); done
  printf '%s' "$out"
}

lower_ext() { local e="${1##*.}"; printf '%s' "${e,,}"; }

# Convert to the format in $arg.
do_to() {
  local in="$1" ext base out target="$arg"
  ext=$(lower_ext "$in"); base="${in%.*}"
  [ "$ext" = "$target" ] && return 0
  case "$ext" in
    jpg|jpeg|png|webp|bmp|tif|tiff|heic|heif|avif|svg|ico|gif)
      case "$target" in
        png|jpg|webp|pdf|gif|bmp|tiff|avif)
          out=$(uniq_out "$base" "$target")
          magick "$in" "$out" ;;
        ico)
          out=$(uniq_out "$base" ico)
          magick "$in" -background none -define icon:auto-resize=256,128,64,48,32,16 "$out" ;;
        *) return 2 ;;
      esac ;;
    pdf)
      case "$target" in
        png|jpg)
          out=$(uniq_out "$base" "$target")
          pdftoppm -"${target/jpg/jpeg}" -r 150 "$in" "${out%.*}" ;;
        txt)
          out=$(uniq_out "$base" txt)
          pdftotext -layout "$in" "$out" ;;
        *) return 2 ;;
      esac ;;
    mp4|mkv|webm|mov|avi|flv|wmv|m4v|mp3|wav|ogg|flac|m4a|aac|opus|wma)
      out=$(uniq_out "$base" "$target")
      case "$target" in
        mp3|wav|ogg|flac|m4a|opus)
          ffmpeg -nostdin -loglevel error -i "$in" -vn "$out" ;;
        gif)
          ffmpeg -nostdin -loglevel error -i "$in" -vf "fps=12,scale=720:-1:flags=lanczos" "$out" ;;
        mp4|mkv|webm)
          ffmpeg -nostdin -loglevel error -i "$in" "$out" ;;
        *) return 2 ;;
      esac ;;
    docx|doc|odt|rtf|pptx|ppt|odp|xlsx|xls|ods)
      case "$target" in
        pdf) office_to_pdf "$in" "$base" ;;
        docx|md|txt|html|odt)
          case "$ext" in
            docx|odt|rtf) out=$(uniq_out "$base" "$target"); pandoc "$in" -o "$out" ;;
            *) return 2 ;;
          esac ;;
        *) return 2 ;;
      esac ;;
    md|markdown|html|htm|txt|epub)
      case "$target" in
        docx|md|html|txt|odt|epub)
          out=$(uniq_out "$base" "$target"); pandoc "$in" -o "$out" ;;
        pdf)
          text_to_pdf "$in" "$base" ;;
        *) return 2 ;;
      esac ;;
    *) return 2 ;;
  esac
}

office_to_pdf() {
  local in="$1" base="$2" tmp out
  tmp=$(mktemp -d ./.nconv-XXXXXX) || return 1
  soffice --headless --convert-to pdf --outdir "$tmp" "$in" >/dev/null || { rm -rf "$tmp"; return 1; }
  out=$(uniq_out "$base" pdf)
  mv "$tmp"/*.pdf "$out"; local rc=$?
  rm -rf "$tmp"; return $rc
}

text_to_pdf() {
  local in="$1" base="$2" tmp out rc
  tmp=$(mktemp -d ./.nconv-XXXXXX) || return 1
  pandoc "$in" -o "$tmp/doc.docx" &&
    soffice --headless --convert-to pdf --outdir "$tmp" "$tmp/doc.docx" >/dev/null &&
    { out=$(uniq_out "$base" pdf); mv "$tmp/doc.pdf" "$out"; }
  rc=$?
  rm -rf "$tmp"; return $rc
}

# Compress an image with quality $arg (1–100).
do_compress_img() {
  local in="$1" ext base out
  ext=$(lower_ext "$in"); base="${in%.*}"
  case "$ext" in
    jpg|jpeg)
      out=$(uniq_out "$base-сжато" jpg)
      magick "$in" -strip -sampling-factor 4:2:0 -interlace JPEG -quality "$arg" "$out" ;;
    webp)
      out=$(uniq_out "$base-сжато" webp)
      magick "$in" -strip -quality "$arg" "$out" ;;
    png)
      out=$(uniq_out "$base-сжато" png)
      pngquant --quality="$((arg-20))-$arg" --strip --output "$out" -- "$in" ||
        magick "$in" -strip -define png:compression-level=9 "$out" ;;
    bmp|tif|tiff|heic|heif|avif)
      out=$(uniq_out "$base-сжато" jpg)
      magick "$in" -strip -quality "$arg" "$out" ;;
    *) return 2 ;;
  esac
}

# Limit the longest image side to $arg pixels without upscaling.
do_resize_img() {
  local in="$1" ext base out
  ext=$(lower_ext "$in"); base="${in%.*}"
  case "$ext" in
    jpg|jpeg|png|webp|bmp|tif|tiff|heic|heif|avif|gif) ;;
    *) return 2 ;;
  esac
  case "$ext" in heic|heif|avif|bmp|tif|tiff) ext=jpg ;; esac
  out=$(uniq_out "$base-${arg}px" "$ext")
  magick "$in" -resize "${arg}x${arg}>" -strip "$out"
}

# ── PDF ──
do_pdf_compress() { # $arg: screen | ebook | printer
  local in="$1" base out
  [ "$(lower_ext "$in")" = pdf ] || return 2
  base="${in%.*}"; out=$(uniq_out "$base-сжато" pdf)
  gs -q -dNOPAUSE -dBATCH -sDEVICE=pdfwrite -dCompatibilityLevel=1.4 \
     -dPDFSETTINGS="/$arg" -sOutputFile="$out" "$in"
}

do_pdf_split() {
  local in="$1" base dir
  [ "$(lower_ext "$in")" = pdf ] || return 2
  base="${in%.*}"; dir="$base (страницы)"; n=1
  while [ -e "$dir" ]; do dir="$base (страницы $n)"; n=$((n+1)); done
  mkdir -p "$dir" && qpdf "$in" --split-pages=1 -- "$dir/страница.pdf"
}

# Extract audio: $arg = mp3 | copy.
do_audio() {
  local in="$1" base out codec ext
  base="${in%.*}"
  if [ "$arg" = mp3 ]; then
    out=$(uniq_out "$base" mp3)
    ffmpeg -nostdin -loglevel error -i "$in" -vn -c:a libmp3lame -q:a 2 "$out"
  else
    codec=$(ffprobe -v error -select_streams a:0 -show_entries stream=codec_name -of csv=p=0 "$in")
    [ -n "$codec" ] || return 2
    case "$codec" in
      aac) ext=m4a ;; mp3) ext=mp3 ;; opus) ext=opus ;; vorbis) ext=ogg ;;
      flac) ext=flac ;; pcm_*) ext=wav ;; *) ext=mka ;;
    esac
    out=$(uniq_out "$base" "$ext")
    ffmpeg -nostdin -loglevel error -i "$in" -vn -c:a copy "$out"
  fi
}

# Transcribe via Parakeet from home/whisper-dictation.nix.
do_stt() { transcribe "$1" >/dev/null; }

# Transcribe audio/video via Whisper.
do_stt_whisper() { transcribe-whisper "$1" >/dev/null; }

# Merge all selected PDFs in one operation.
if [ "$action" = pdf-merge ]; then
  pdfs=()
  for f in "$@"; do [ "$(lower_ext "$f")" = pdf ] && pdfs+=("$f"); done
  if [ "${#pdfs[@]}" -lt 2 ]; then notify "Для объединения выберите минимум два PDF"; exit 0; fi
  cd "$(dirname "${pdfs[0]}")" || exit 1
  out=$(uniq_out "Объединённый" pdf)
  if qpdf --empty --pages "${pdfs[@]}" -- "$out" 2>>"$log"; then notify "Готово: $out"
  else notify "Не удалось объединить PDF (лог: $log)"; exit 1; fi
  exit 0
fi

case "$action" in
  stt|stt-whisper) notify "Расшифровка запущена, это может занять время" ;;
esac

ok=0; fail=0
for f in "$@"; do
  [ -f "$f" ] || continue
  cd "$(dirname "$f")" || continue
  in="./$(basename "$f")"
  case "$action" in
    to) do_to "$in" ;;
    compress-img) do_compress_img "$in" ;;
    resize-img) do_resize_img "$in" ;;
    pdf-compress) do_pdf_compress "$in" ;;
    pdf-split) do_pdf_split "$in" ;;
    audio) do_audio "$in" ;;
    stt) do_stt "$in" ;;
    stt-whisper) do_stt_whisper "$in" ;;
    *) echo "Unknown action: $action" >&2; exit 1 ;;
  esac 2>>"$log"
  rc=$?
  if [ "$rc" -eq 0 ]; then ok=$((ok+1)); else fail=$((fail+1)); echo "Error ($rc): $f" >> "$log"; fi
done

if [ "$fail" -eq 0 ]; then notify "Готово: $ok"
else notify "Готово: $ok, не удалось: $fail (лог: $log)"; fi
[ "$fail" -eq 0 ]
