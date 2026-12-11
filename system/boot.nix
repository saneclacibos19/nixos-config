{ pkgs, ... }:
{
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.timeout = 1;
  # /tmp на диске: без очистки там копятся каталоги nix-shell.* и прочий мусор
  boot.tmp.cleanOnBoot = true;
  boot.loader.grub = {
    enable = true;
    device = "nodev";
    efiSupport = true;
    theme = pkgs.minimal-grub-theme;
    splashImage = null;
    configurationLimit = 7;

    gfxmodeEfi = "1920x1200,auto";
    # Не сбрасывать разрешение при передаче управления ядру
    gfxpayloadEfi = "keep";
  };
}
