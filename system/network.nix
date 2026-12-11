{ pkgs, ... }:
{
  networking.networkmanager.enable = true;
  # ZeroTier оставлен выключенным (это и так значение по умолчанию): демон висел
  # постоянно (~9 МБ) ради редких подключений. Включается services.zerotierone.enable.
  systemd.services.NetworkManager-wait-online.enable = false;
  services.udisks2.enable = true;
  services.gvfs.enable = true;
  # Штатный gvfs из кэша. Мониторы AFC, gphoto2, GOA и OneDrive убираем
  # ссылками, без пересборки: пропавший файл (пакет переименовал бинарник)
  # сборку не роняет, монитор в худшем случае просто останется.
  services.gvfs.package = pkgs.symlinkJoin {
    name = "gvfs-no-extra-monitors-${pkgs.gnome.gvfs.version}";
    paths = [ pkgs.gnome.gvfs ];
    postBuild = ''
      rm -f \
        $out/libexec/gvfsd-afc \
        $out/libexec/.gvfsd-afc-wrapped \
        $out/libexec/gvfs-afc-volume-monitor \
        $out/libexec/.gvfs-afc-volume-monitor-wrapped \
        $out/libexec/gvfsd-gphoto2 \
        $out/libexec/.gvfsd-gphoto2-wrapped \
        $out/libexec/gvfs-gphoto2-volume-monitor \
        $out/libexec/.gvfs-gphoto2-volume-monitor-wrapped \
        $out/libexec/gvfsd-onedrive \
        $out/libexec/.gvfsd-onedrive-wrapped \
        $out/libexec/gvfs-goa-volume-monitor \
        $out/libexec/.gvfs-goa-volume-monitor-wrapped \
        $out/share/dbus-1/services/org.gtk.vfs.AfcVolumeMonitor.service \
        $out/share/dbus-1/services/org.gtk.vfs.GPhoto2VolumeMonitor.service \
        $out/share/dbus-1/services/org.gtk.vfs.GoaVolumeMonitor.service \
        $out/share/systemd/user/gvfs-afc-volume-monitor.service \
        $out/share/systemd/user/gvfs-gphoto2-volume-monitor.service \
        $out/share/systemd/user/gvfs-goa-volume-monitor.service \
        $out/share/gvfs/mounts/afc.mount \
        $out/share/gvfs/mounts/gphoto2.mount \
        $out/share/gvfs/mounts/onedrive.mount \
        $out/share/gvfs/remote-volume-monitors/afc.monitor \
        $out/share/gvfs/remote-volume-monitors/gphoto2.monitor \
        $out/share/gvfs/remote-volume-monitors/goa.monitor
    '';
  };

  # Энергосбережение Wi-Fi только в профиле power-saver
  systemd.services.wifi-powersave-by-profile = {
    description = "Wi-Fi power save only in power-saver profile";
    wantedBy = [ "graphical.target" ];
    after = [ "power-profiles-daemon.service" ];
    wants = [ "power-profiles-daemon.service" ];
    path = [
      pkgs.iw
      pkgs.glib
      pkgs.power-profiles-daemon
    ];
    script = ''
      apply() {
        if [ "$(powerprofilesctl get)" = power-saver ]; then
          mode=on
        else
          mode=off
        fi
        # Все беспроводные интерфейсы: имя wlp2s0 меняется от адаптера и ядра
        for iface in $(iw dev | awk '/Interface/ { print $2 }'); do
          iw dev "$iface" set power_save "$mode" || true
        done
      }
      apply
      # Перечитываем режим при каждой смене профиля
      gdbus monitor --system \
        --dest org.freedesktop.UPower.PowerProfiles \
        --object-path /org/freedesktop/UPower/PowerProfiles |
      while read -r line; do
        case "$line" in
          *ActiveProfile*) apply ;;
        esac
      done
    '';
    serviceConfig = {
      Restart = "always";
      RestartSec = 5;
    };
  };
}
