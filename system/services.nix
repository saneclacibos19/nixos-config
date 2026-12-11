{ lib, pkgs, ... }:
let
  od = import ../lib/on-demand.nix { inherit lib pkgs; };

  # ─── LocalSend: порт открыт, только пока запущено приложение ───
  localsend = pkgs.localsend;
  port = "53317";

  # Порт открыт, только пока запущено приложение. Скрипт сам видит backend:
  # iptables (цепочка nixos-fw) или nftables (set temp-ports). Так смена
  # networking.nftables.enable не оставляет правила в старом файрволе.
  # FW_KIND подменяет автоопределение — на этом построена проверка в checkPhase.
  fwScript =
    action:
    pkgs.writeShellApplication {
      name = "localsend-port-${action}";
      text = ''
        port=${port}
        # Пути заданы явно и переопределяемы: так проверка в checkPhase
        # подставляет свои бинарники, а в системе работают закреплённые
        iptables=''${IPTABLES:-${pkgs.iptables}/bin/iptables}
        ip6tables=''${IP6TABLES:-${pkgs.iptables}/bin/ip6tables}
        nft=''${NFT:-${pkgs.nftables}/bin/nft}

        open_ipt() {
          local ipt=$1 proto=$2
          "$ipt" -w -C nixos-fw -p "$proto" --dport "$port" -j nixos-fw-accept 2>/dev/null \
            || "$ipt" -w -I nixos-fw -p "$proto" --dport "$port" -j nixos-fw-accept
        }
        close_ipt() {
          local ipt=$1 proto=$2
          while "$ipt" -w -D nixos-fw -p "$proto" --dport "$port" -j nixos-fw-accept 2>/dev/null; do :; done
          # Правил могло не остаться: для systemd это не ошибка
          return 0
        }
        open_nft() {
          local proto=$1
          "$nft" get element inet nixos-fw temp-ports "{ $proto . $port }" >/dev/null 2>&1 \
            || "$nft" add element inet nixos-fw temp-ports "{ $proto . $port }"
        }
        close_nft() {
          local proto=$1
          "$nft" delete element inet nixos-fw temp-ports "{ $proto . $port }" 2>/dev/null || true
        }

        kind=''${FW_KIND:-}
        if [ -z "$kind" ]; then
          if [[ -e /etc/systemd/system/firewall.service ]]; then
            kind=ipt
          elif [[ -e /etc/systemd/system/nftables.service ]]; then
            kind=nft
          else
            echo "localsend: файрвол NixOS не найден" >&2
            exit 1
          fi
        fi

        for proto in tcp udp; do
          case "$kind" in
            ipt) ${
              if action == "open" then
                ''
                  open_ipt "$iptables" "$proto"
                  open_ipt "$ip6tables" "$proto"
                ''
              else
                ''
                  close_ipt "$iptables" "$proto"
                  close_ipt "$ip6tables" "$proto"
                ''
            } ;;
            nft) ${if action == "open" then "open_nft" else "close_nft"} "$proto" ;;
          esac
        done
      '';
      checkPhase = ''
        ${pkgs.bash}/bin/bash -n "$target"
        ${pkgs.shellcheck}/bin/shellcheck "$target"
        mkdir -p fake
        for cmd in iptables ip6tables nft; do
          cat > "fake/$cmd" <<'SH'
        #!/bin/sh
        printf '%s\n' "$(basename "$0")''${*:+ $*}" >> "$LOG"
        case " $* " in
          *" -C "*|*" -D "*|*" get element "*) exit 1 ;;
        esac
        exit 0
        SH
          chmod +x "fake/$cmd"
        done
        export IPTABLES=$PWD/fake/iptables IP6TABLES=$PWD/fake/ip6tables NFT=$PWD/fake/nft
        LOG=$PWD/ipt FW_KIND=ipt ${pkgs.bash}/bin/bash "$target"
        LOG=$PWD/nft FW_KIND=nft ${pkgs.bash}/bin/bash "$target"
        ${
          if action == "open" then
            ''
              grep -qxF 'iptables -w -I nixos-fw -p tcp --dport ${port} -j nixos-fw-accept' ipt
              grep -qxF 'ip6tables -w -I nixos-fw -p tcp --dport ${port} -j nixos-fw-accept' ipt
              grep -qxF 'iptables -w -I nixos-fw -p udp --dport ${port} -j nixos-fw-accept' ipt
              grep -qxF 'nft add element inet nixos-fw temp-ports { tcp . ${port} }' nft
              grep -qxF 'nft add element inet nixos-fw temp-ports { udp . ${port} }' nft
            ''
          else
            ''
              grep -qxF 'iptables -w -D nixos-fw -p tcp --dport ${port} -j nixos-fw-accept' ipt
              grep -qxF 'ip6tables -w -D nixos-fw -p udp --dport ${port} -j nixos-fw-accept' ipt
              grep -qxF 'nft delete element inet nixos-fw temp-ports { tcp . ${port} }' nft
            ''
        }
      '';
    };
  # Обёртка: открыть порт → LocalSend → закрыть порт, когда не осталось
  # ни одного процесса приложения (сворачивание в трей = приложение работает)
  launcher = od.launcher {
    name = "localsend_app";
    unit = "localsend-port.service";
    package = localsend;
    title = "LocalSend";
    icon = "localsend";
    failure = "⚠️ Не удалось открыть порт ${port}, приём файлов не работает";
    # Порт не открылся — всё равно даём запустить приложение и предупредить
    fatal = false;
  };

  # Тот же пакет (.desktop, иконки), но bin/localsend_app — обёртка.
  # .desktop вызывает localsend_app по имени, поэтому лаунчер тоже идёт через неё
  wrapped = od.wrap {
    package = localsend;
    inherit launcher;
    binary = "localsend_app";
  };

  # ─── AmneziaVPN: служба живёт, только пока открыто окно ───
  amnezia = pkgs.amnezia-vpn;

  # AmneziaVPN без постоянного фонового демона: обёртка поднимает root-службу
  # AmneziaVPN.service при запуске приложения и останавливает её после выхода
  # (полный выход — «Выход» в меню трея, а не закрытие окна).
  # Без пароля это разрешает правило polkit ниже.
  amnezia-launcher = od.launcher {
    name = "AmneziaVPN";
    unit = "AmneziaVPN.service";
    package = amnezia;
    title = "AmneziaVPN";
    icon = "network-vpn";
    failure = "❌ Не удалось запустить службу";
  };

  # Тот же пакет (служба, D-Bus, иконки, .desktop), но bin/AmneziaVPN — обёртка
  amnezia-wrapped = od.wrap {
    package = amnezia;
    launcher = amnezia-launcher;
    binary = "AmneziaVPN";
  };
in
{
  programs.localsend = {
    enable = true;
    package = wrapped;
    # Штатно модуль держит 53317 TCP/UDP открытым постоянно
    openFirewall = false;
  };

  systemd.services.localsend-port = {
    description = "Open LocalSend port ${port} while the app is running";
    # Перезапуск файрвола стирает временные правила. iptables — firewall.service,
    # nftables — nftables.service. Несуществующий юнит systemd игнорирует.
    after = [
      "firewall.service"
      "nftables.service"
    ];
    partOf = [
      "firewall.service"
      "nftables.service"
    ];
    unitConfig.ReloadPropagatedFrom = [
      "firewall.service"
      "nftables.service"
    ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${fwScript "open"}/bin/localsend-port-open";
      ExecReload = "${fwScript "open"}/bin/localsend-port-open";
      ExecStop = "${fwScript "close"}/bin/localsend-port-close";
    };
    # Не стартует при загрузке, а при nixos-rebuild не перезапускается сам по себе
    restartIfChanged = false;
  };

  programs.throne = {
    enable = true; # Включает программу и правильную настройку прав
    tunMode.enable = true; # Включает TUN-режим
  };

  programs.amnezia-vpn = {
    enable = true;
    package = amnezia-wrapped;
  };

  # Служба не стартует при загрузке — только из обёртки при запуске приложения
  systemd.services.AmneziaVPN.wantedBy = lib.mkForce [ ];

  # wheel может управлять обеими обёртками без пароля
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          subject.isInGroup("wheel") &&
          action.lookup("unit") == "localsend-port.service" &&
          ["start", "stop"].indexOf(action.lookup("verb")) >= 0) {
        return polkit.Result.YES;
      }
    });

    polkit.addRule(function(action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units" &&
          subject.isInGroup("wheel") &&
          action.lookup("unit") == "AmneziaVPN.service" &&
          ["start", "stop", "restart"].indexOf(action.lookup("verb")) >= 0) {
        return polkit.Result.YES;
      }
    });
  '';
}
