{ pkgs, ... }:
{
  # ─── Видео ───
  hardware.graphics.enable = true;
  hardware.graphics.enable32Bit = true;

  # ─── Звук ───
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  # ─── Шрифты ───
  # Шрифты только через fonts.packages: из environment.systemPackages
  # fontconfig их не видит, и kitty/SDDM/starship откатываются на DejaVu
  fonts.packages = with pkgs; [
    jetbrains-mono
    nerd-fonts.jetbrains-mono
  ];

  # Моноширинный по умолчанию — тот же, что в kitty: иначе редакторы,
  # Chromium и GTK-приложения берут DejaVu Sans Mono
  fonts.fontconfig.defaultFonts.monospace = [ "JetBrainsMono Nerd Font" ];

  # ─── Bluetooth ───
  # Сам Bluetooth включает noctalia (recommendedServices). Адаптер по умолчанию
  # выключен: при загрузке BlueZ его не включает, включать вручную из панели.
  hardware.bluetooth.powerOnBoot = false;

  # После выхода из сна BlueZ возвращает адаптеру прежнее состояние, поэтому
  # выключаем его явно. Контроллер может появиться не сразу: несколько попыток.
  powerManagement.resumeCommands = ''
    for _ in 1 2 3 4 5; do
      ${pkgs.bluez}/bin/bluetoothctl power off && break
      sleep 1
    done
  '';

  # ─── Ядро ───
  # Ядро CachyOS (LTO, -march=znver4) готовой сборкой из кэша chaotic-nyx.
  # Своё cachyOverride под ZEN4 давало промах кэша и локальную сборку ядра
  # при каждом обновлении.
  boot.kernelPackages = pkgs.linuxPackages_cachyos-lto-znver4;
}
