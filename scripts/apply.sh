#!/usr/bin/env bash
# Применить конфигурацию и сделать её загрузочной.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)

# Репозиторий принадлежит пользователю, а nixos-rebuild работает от root:
# libgit2 отказывается открывать «чужой» репозиторий. Разрешаем ровно этот путь.
sudo git config --system --get-all safe.directory 2>/dev/null | grep -qxF "$repo" \
  || sudo git config --system --add safe.directory "$repo"

sudo nixos-rebuild switch --flake "$repo#nixos"
cat <<'TXT'

Проверь после перезагрузки:
  вход в SDDM, niri и панель Noctalia
  тема после смены палитры
  диктовка (Mod+Slash)
  Nautilus, порт LocalSend, VPN
  Zen: сайты и панель
  free -h и swapon --show (zram первым, /var/swapfile вторым)
TXT
