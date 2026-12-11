{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  my-sddm-theme = pkgs.where-is-my-sddm-theme.override {
    variants = [ "qt6" ];
    themeConfig.General = {
      backgroundFill = "#0d0d0d";
      basicTextColor = "#c7c7c7";
      passwordTextColor = "#c7c7c7";
      passwordFontSize = 42;
      passwordInputWidth = 0.35;
      passwordInputCursorVisible = true;
      hideCursor = true;
      font = "JetBrainsMono Nerd Font";
    };
  };
in
{
  imports = [
    inputs.noctalia.nixosModules.default
    inputs.flyline.nixosModules.default
  ];

  programs.niri.enable = true;
  programs.noctalia = {
    enable = true;
    recommendedServices.enable = true;
  };
  programs.flyline.enable = true;

  # xdg-desktop-portal-gnome нужен только ради FileChooser: диалог он не рисует
  # сам, а отдаёт Nautilus (GTK4 + libadwaita), поэтому «Сохранить как» выглядит
  # как сам Nautilus, а не как gtk-портал на GTK3 с темой adw-gtk3 (та 1.10 не
  # имитирует). По размеру почти бесплатно: GTK4 и libadwaita уже в системе из-за
  # Nautilus, замыкание 941 МиБ против 930 МиБ у одного gtk-портала.
  # ScreenCast/Screenshot/RemoteDesktop на gnome-портал НЕ роутим — под niri они
  # всё равно не работают (нет gnome-shell). Остальное (Access, Notification,
  # Print, Settings) остаётся на gtk, Secret — на gnome-keyring: реализация
  # Secret живёт в gnome-keyring.portal и от gnome-портала не зависит.
  xdg.portal = {
    config.niri = lib.mkForce {
      default = [ "gtk" ];
      "org.freedesktop.impl.portal.Access" = "gtk";
      "org.freedesktop.impl.portal.FileChooser" = "gnome";
      "org.freedesktop.impl.portal.Notification" = "gtk";
      "org.freedesktop.impl.portal.Secret" = "gnome-keyring";
    };
    extraPortals = lib.mkForce [
      pkgs.xdg-desktop-portal-gtk
      pkgs.xdg-desktop-portal-gnome
    ];
  };

  services.xserver.xkb = {
    # SDDM берёт эту раскладку, niri — свою (us,ru, Alt+Shift). Без us
    # на экране входа нельзя набрать латинский пароль.
    layout = "us,ru";
    options = "grp:alt_shift_toggle";
  };

  programs.dconf.enable = true;

  # Кэш иконок для системного профиля (по умолчанию выключен без xserver)
  gtk.iconCache.enable = true;

  # ─── Вход в систему ───
  services.displayManager.sddm = {
    enable = true;
    wayland.enable = true;
    package = pkgs.kdePackages.sddm;
    theme = "where_is_my_sddm_theme";
    extraPackages = [ my-sddm-theme ];
  };
  environment.systemPackages = [ my-sddm-theme ];

  # ─── Игры ───
  programs.steam = {
    enable = true;
    gamescopeSession.enable = true;
    # Proton от CachyOS (сборка chaotic-nyx под x86-64-v3, берётся из их кэша)
    extraCompatPackages = [ pkgs.proton-cachyos-bin_x86_64_v3 ];
  };
  programs.gamemode.enable = true;
  programs.gamescope.enable = true;

  # ─── Ввод для диктовки ───
  # dictate жмёт Shift+Insert через ydotool (сам dictate — в home/whisper-dictation.nix,
  # хоткей Mod+Slash — в home/resources/niri-config/cfg/keybinds.kdl)
  programs.ydotool.enable = true;
  users.users.${config.my.user.name}.extraGroups = [ "ydotool" ];
}
