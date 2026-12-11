# NixOS: Niri, Noctalia, Zen

Декларативная конфигурация одного ноутбука: NixOS + Home Manager одним флейком.
Всё состояние машины, кроме пользовательских данных и `/var`, описано здесь.

## Что внутри

| Путь | Что это |
|---|---|
| `flake.nix` | входы, `nixosConfigurations.nixos`, `formatter`, `checks` |
| `hosts/nixos/` | параметры хоста и `hardware-configuration.nix` |
| `system/` | 8 модулей: `base`, `boot`, `hardware`, `desktop`, `network`, `services`, `nix`, `hardening` |
| `home/` | 8 модулей: `shell`, `desktop`, `browsers`, `apps`, `dev`, `ai`, `voice`, `files` |
| `lib/` | общие хелперы (`on-demand.nix` — приложение + его служба) |
| `home/resources/` | исходники: конфиг niri, тема Zen, Noctalia Reader, диктовка |

Рабочее окружение: niri + Noctalia, тема из активной палитры для терминала,
редакторов, браузера и Qt/GTK, диктовка (Parakeet), Zen Browser.
`AGENTS.md` — правила правки этого репозитория для человека и агента.

## Сборка и применение

```sh
# проверка без применения
nixos-rebuild build --flake .#nixos

# применить и сделать загрузочной
sudo nixos-rebuild switch --flake .#nixos

# откат на предыдущее поколение
sudo nixos-rebuild switch --rollback
```

## Публикация

`./scripts/publish.sh` собирает обезличенный снимок текущего дерева (город и
домашние пути в настройках Noctalia заменяются, почта автора на noreply) и
публикует его одним коммитом. Скрипт откажется публиковать, если в дереве
остались личные пути. Нужен ключ развёртывания с правом записи на репозиторий.

## Стиль и проверки

```sh
nix fmt $(git ls-files '*.nix')   # nixfmt
nix flake check                   # соберёт толик и проверки флейка
```

Тесты скриптов встроены в сборку (`checkPhase`): `transcribe`, `niconv`,
`dsh-desktop`, `localsend-port-*`, `nix-keep-seven`, `dictate` и другие.

## Восстановление машины с нуля

1. Установить NixOS с тем же разбиением диска, чтобы совпали UUID в
   `hosts/nixos/hardware-configuration.nix` (иначе поправить этот файл).
2. Склонировать репозиторий и включить flake:

   ```sh
   git clone https://github.com/saneclacibos19/nixos-config ~/zen-stage
   sudo rm -rf /etc/nixos && sudo ln -s ~/zen-stage /etc/nixos
   # root не владелец домашнего репозитория, иначе libgit2 откажется его читать
   sudo git config --system --add safe.directory "$HOME/zen-stage"
   sudo nixos-rebuild switch --flake /etc/nixos#nixos
   ```

3. Задать пароль пользователю: `passwd astra`.
4. Некоторые вещи не в репозитории и настраиваются один раз: пароль, ключи SSH,
   профили браузеров, данные приложений.

## Что не попадает в репозиторий

Секретов, токенов и ключей здесь нет и быть не должно: значение из Nix
попадает в `/nix/store`, доступный всем локальным пользователям. Пути вида
`/home/<имя>` в настройках Noctalia заменены на обезличенные, после
восстановления их задаёт сам пользователь.
