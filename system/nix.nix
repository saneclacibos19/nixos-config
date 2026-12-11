{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  # Home Manager is integrated into NixOS; it has no separate generation profile.
  # Семь поколений до текущего включительно. Меню загрузки обновляется после
  # удаления, store чистится. SWITCH_TO_CONFIG подменяет бинарь загрузчика —
  # на этом держится проверка, чтобы тест не трогал загрузчик машины.
  keepSeven = pkgs.writeShellApplication {
    name = "nix-keep-seven";
    text = ''
      # Пути заданы явно и переопределяемы: проверка в checkPhase подставляет
      # свои заглушки и не трогает поколения и загрузчик машины
      nix_env=''${NIX_ENV:-${pkgs.nix}/bin/nix-env}
      nix_gc=''${NIX_GC:-${pkgs.nix}/bin/nix-collect-garbage}
      switch=''${SWITCH_TO_CONFIG:-/run/current-system/bin/switch-to-configuration}

      "$nix_env" -p /nix/var/nix/profiles/system --delete-generations +7
      "$switch" boot
      "$nix_gc"
    '';
    checkPhase = ''
      ${pkgs.bash}/bin/bash -n "$target"
      ${pkgs.shellcheck}/bin/shellcheck "$target"
      mkdir -p fake
      for cmd in nix-env nix-collect-garbage; do
        cat > "fake/$cmd" <<'SH'
      #!/bin/sh
      printf '%s\n' "$(basename "$0")''${*:+ $*}" >> "$LOG"
      SH
        chmod +x "fake/$cmd"
      done
      cat > fake/switch <<'SH'
      #!/bin/sh
      printf 'switch %s\n' "$*" >> "$LOG"
      SH
      chmod +x fake/switch
      export NIX_ENV=$PWD/fake/nix-env NIX_GC=$PWD/fake/nix-collect-garbage SWITCH_TO_CONFIG=$PWD/fake/switch
      LOG=$PWD/log ${pkgs.bash}/bin/bash "$target"
      grep -qxF 'nix-env -p /nix/var/nix/profiles/system --delete-generations +7' log
      grep -qxF 'switch boot' log
      grep -qxF 'nix-collect-garbage' log
      # ровно три действия, ни одного лишнего вызова
      test "$(wc -l < log)" -eq 3
    '';
  };

in
{
  nixpkgs.config.allowUnfree = true;

  programs.nix-ld.enable = true;

  # Только флейк: без каналов в NIX_PATH не остаётся старого nixos-канала
  # root, а <nixpkgs> берётся из входа nixpkgs этого флейка
  nix.channel.enable = false;

  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];

    extra-substituters = [ "https://noctalia.cachix.org" ];
    trusted-public-keys = [
      "noctalia.cachix.org-1:pCOR47nnMEo5thcxNDtzWpOxNFQsBRglJzxWPp3dkU4="
    ];
  };

  # Сборки nix не тормозят интерфейс
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";

  # Локальные сборки не занимают все ядра: по умолчанию до 16 сборок по 16
  # потоков. 2 × 6 = 12 потоков при 13 ГБ RAM. Жёсткий MemoryMax на
  # nix-daemon не ставим: он убивает крупную сборку целиком.
  nix.settings.max-jobs = 2;
  nix.settings.cores = 6;

  systemd.services.nix-keep-seven = {
    description = "Keep 7 NixOS generations up to current, preserving newer ones";
    wants = [ "nix-daemon.service" ];
    after = [ "nix-daemon.service" ];
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
      ExecStart = lib.getExe keepSeven;
    };
  };

  systemd.timers.nix-keep-seven = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
    };
  };

  # Одинаковые файлы в store заменяются жёсткими ссылками (по таймеру, не при каждой сборке)
  nix.optimise.automatic = true;

  # ─── Home Manager ───
  imports = [ inputs.home-manager.nixosModules.home-manager ];

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = { inherit inputs; };
    # home.username и home.homeDirectory модуль home-manager выводит сам
    # из users.users.<имя>
    users.${config.my.user.name} = import ../home;
    backupFileExtension = "hm-backup";
  };
}
