#!/usr/bin/env bash
# Публикация обезличенного снимка в GitHub.
#
# Ветка main здесь содержит личные значения (город, пути к папкам) и наружу не
# уходит: публикуется один коммит-снимок текущего дерева, в котором личные
# значения заменены. Так публичная история не содержит ни старых версий файлов,
# ни почты автора.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
remote=${PUBLISH_REMOTE:-git@github.com:saneclacibos19/nixos-config.git}
key=${PUBLISH_KEY:-$HOME/.ssh/nixos-config-deploy}
name=astra4ka
email=astra4ka@users.noreply.github.com

# Осиротевшая ветка от прошлого запуска мешает создать новую
git -C "$repo" branch -D publish >/dev/null 2>&1 || true

work=$(mktemp -d)
trap 'git -C "$repo" worktree remove --force "$work" >/dev/null 2>&1 || rm -rf "$work"; git -C "$repo" branch -D publish >/dev/null 2>&1 || true' EXIT
git -C "$repo" worktree add -q --detach "$work" HEAD
cd "$work"
git checkout -q --orphan publish
git add -A

# Обезличивание: город и домашние пути в настройках Noctalia. Шаблоны
# подставляют пустое значение, сам путь задаётся после восстановления.
python3 - <<'PY'
import pathlib
import re

path = pathlib.Path("home/noctalia-settings.toml")
text = path.read_text()
text = re.sub(r'^address = ".*"$', 'address = ""', text, flags=re.M)
text = re.sub(r'^(\s*avatar_path) = "/home/.*"$', r'\1 = ""', text, flags=re.M)
text = re.sub(r'^(\s*directory) = "/home/.*"$', r'\1 = ""', text, flags=re.M)
path.write_text(text)
PY
git add -A

# Стоп, если что-то личное всё-таки осталось в отслеживаемых файлах.
user=$(sed -n 's/^ *name = "\([^"]*\)";.*/\1/p' hosts/nixos/default.nix | head -n1)
if git grep -nE "/home/${user}/|@gmail\.com" -- . >&2; then
  echo "publish: в дереве остались личные пути или почта — публикация отменена" >&2
  exit 1
fi

git -c user.name="$name" -c user.email="$email" commit -q -m "NixOS: Niri, Noctalia, Zen — декларативная конфигурация ноутбука

Один флейк NixOS + Home Manager: системные и пользовательские модули по темам,
общие хелперы в lib/, тесты скриптов встроены в сборку.

Личные пути и город в настройках Noctalia заменены пустыми значениями:
после восстановления их задаёт сам пользователь."

# Публичная история — всегда один коммит-снимок, поэтому замена, а не fast-forward
GIT_SSH_COMMAND="ssh -i $key -o IdentitiesOnly=yes" git push --force "$remote" publish:main
echo "опубликовано: $(git log --format='%h %s' -1)"
