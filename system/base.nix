{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.my.user;
in
{
  # Основной пользователь задаётся один раз — в hosts/<хост>/default.nix.
  # Остальные модули берут имя отсюда: config.my.user.name
  options.my.user = {
    name = lib.mkOption {
      type = lib.types.str;
      description = "Логин основного пользователя";
    };
    description = lib.mkOption {
      type = lib.types.str;
      default = cfg.name;
      description = "Отображаемое имя (SDDM и т.п.)";
    };
  };

  # Модуль с options обязан держать остальное в config
  config = {
    time.timeZone = "Asia/Yekaterinburg";
    # Остальные категории наследуют LANG: отдельные LC_* совпадали с ним
    i18n.defaultLocale = "ru_RU.UTF-8";

    environment.systemPackages = with pkgs; [
      git
    ];

    users.users.${cfg.name} = {
      isNormalUser = true;
      inherit (cfg) description;
      extraGroups = [
        "networkmanager"
        "wheel"
      ];
    };
  };
}
