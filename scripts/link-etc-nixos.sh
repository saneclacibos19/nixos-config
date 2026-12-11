#!/usr/bin/env bash
# Одноразовый шаг: /etc/nixos → этот репозиторий, чтобы nixos-rebuild без --flake
# не брал другое дерево. Старая копия не удаляется, а отодвигается рядом.
# Запускать с sudo.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)

if [ "$(readlink -f /etc/nixos 2>/dev/null || true)" = "$repo" ]; then
  echo "/etc/nixos уже ссылается на $repo"
  exit 0
fi
if [ ! -d /etc/nixos ] || [ -L /etc/nixos ]; then
  echo "/etc/nixos — не обычный каталог, разберись вручную" >&2
  exit 1
fi

backup="/etc/nixos.old-$(date +%Y%m%d-%H%M%S)"
mv /etc/nixos "$backup"
ln -s "$repo" /etc/nixos
echo "готово: /etc/nixos → $repo"
echo "старая копия осталась в $backup (удалить: sudo rm -rf $backup)"
