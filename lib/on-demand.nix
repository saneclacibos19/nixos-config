# Обёртка «приложение + его системная служба»: служба живёт, пока открыто окно.
# Один способ на LocalSend и AmneziaVPN: гонки и проверки правятся в одном месте.
{ lib, pkgs }:
{
  # launcher — бинарник, который поднимает службу и запускает приложение
  launcher =
    {
      name,
      unit,
      package,
      title,
      icon,
      failure,
      fatal ? true,
      binary ? "${package}/bin/${name}",
    }:
    pkgs.writeShellApplication {
      inherit name;
      runtimeInputs = with pkgs; [
        systemd
        coreutils
        libnotify
      ];
      text = ''
        unit=${unit}

        # Не привязываемся к конкретному бинарнику: /proc/pid/exe показывает
        # обёртку, а она может переехать. Любой процесс из пакета — окно открыто.
        gui_running() {
          local p exe
          for p in /proc/[0-9]*; do
            exe=$(readlink -f "$p/exe" 2>/dev/null) || continue
            case "$exe" in
              ${package}/*) return 0 ;;
            esac
          done
          return 1
        }

        if ! systemctl start "$unit"; then
          notify-send -a ${lib.escapeShellArg title} -i ${lib.escapeShellArg icon} \
            ${lib.escapeShellArg title} ${lib.escapeShellArg failure} || true
          ${lib.optionalString fatal "exit 1"}
        fi

        ${binary} "$@" || true

        # Повторный запуск лишь активирует уже открытое окно и сразу выходит —
        # службу гасим, только когда не осталось ни одного процесса приложения
        sleep 1
        gui_running || systemctl stop "$unit"
      '';
    };

  # Тот же пакет (.desktop, иконки, служба), но bin/<binary> — обёртка выше
  wrap =
    {
      package,
      launcher,
      binary,
    }:
    pkgs.symlinkJoin {
      name = "${package.name}-on-demand";
      paths = [ package ];
      postBuild = ''
        rm "$out/bin/${binary}"
        ln -s ${launcher}/bin/${launcher.name} "$out/bin/${binary}"
      '';
    };
}
