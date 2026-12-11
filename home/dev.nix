{
  config,
  lib,
  pkgs,
  ...
}:
let
  # ── vscodium ──
  # Тема в цветах Noctalia: шаблон community-templates/vscode (theme.json рядом)
  # рендерится в ~/.config/vscodium-noctalia, а расширение лишь ссылается на него.
  # Сменилась палитра — Developer: Reload Window
  themeFile = "${config.xdg.configHome}/vscodium-noctalia/theme.json";
  manifest = pkgs.writeText "package.json" (
    builtins.toJSON {
      name = "noctalia-theme";
      publisher = "local";
      version = "1.0.0";
      engines.vscode = "^1.70.0";
      contributes.themes = [
        {
          label = "Noctalia";
          uiTheme = "vs-dark";
          path = "./themes/noctalia.json";
        }
      ];
    }
  );
  noctaliaTheme = pkgs.vscode-utils.buildVscodeExtension {
    pname = "noctalia-theme";
    version = "1.0.0";
    vscodeExtPublisher = "local";
    vscodeExtName = "noctalia-theme";
    vscodeExtUniqueId = "local.noctalia-theme";
    dontUnpack = true;
    installPhase = ''
      mkdir -p "$out/$installPrefix/themes"
      cp ${manifest} "$out/$installPrefix/package.json"
      ln -s ${themeFile} "$out/$installPrefix/themes/noctalia.json"
    '';
  };
in
lib.mkMerge [
  {
    programs.noctalia.settings.theme.templates.user.vscodium = {
      input_path = "${./resources/vscodium-noctalia/theme.json}";
      output_path = themeFile;
    };

    programs.vscodium = {
      enable = true;
      profiles.default = {
        extensions = with pkgs.vscode-extensions; [
          golang.go
          noctaliaTheme
          catppuccin.catppuccin-vsc-icons
        ];
        userSettings = {
          "workbench.colorTheme" = "Noctalia";
          "workbench.iconTheme" = "catppuccin-macchiato";

          # Явно включаем языковой сервер
          "go.useLanguageServer" = true;

          # (Опционально) Улучшает подсветку синтаксиса
          "gopls" = {
            "ui.semanticTokens" = true;
          };
        };
      };
    };
  }
  {
    programs.go.enable = true;
  }
  {
    # Из nixpkgs: у флейка anomalyco node_modules собирается через `bun install`
    # с сетью, и фиксированный хэш перестал совпадать — сборка падает.
    home.packages = [ pkgs.opencode ];

    # Noctalia генерирует themes/matugen.json через community-шаблон «opencode».
    # OpenCode 2 читает этот формат темы, но её выбор теперь хранится в cli.json.
    xdg.configFile."opencode/cli.json".text = builtins.toJSON {
      "$schema" = "https://opencode.ai/v2/cli.json";
      theme = {
        name = "matugen";
        mode = "system";
      };
    };
  }
]
