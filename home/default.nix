# Пользовательские модули по темам: оболочка, рабочее окружение, браузер, приложения,
# разработка, ИИ-клиенты, диктовка, файлы. Один файл — одна тема.
{ inputs, ... }:
{
  imports = [
    # Внешние модули
    inputs.zen-browser.homeModules.beta
    inputs.noctalia.homeModules.default
    ./resources/noctalia-reader

    # Свои модули по темам
    ./shell.nix
    ./desktop.nix
    ./browsers.nix
    ./apps.nix
    ./dev.nix
    ./ai.nix
    ./voice.nix
    ./files.nix
  ];

  home.stateVersion = "26.05";
}
