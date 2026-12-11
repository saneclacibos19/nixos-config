let
  flake = builtins.getFlake "path:${toString ../../..}";
  pkgs = flake.inputs.nixpkgs.legacyPackages.x86_64-linux;
  home = flake.nixosConfigurations.nixos.config.home-manager.users.astra;
  templates = home.programs.noctalia.settings.theme.templates.user;
  native =
    pkgs.writeText "noctalia-reader-native.json"
      home.home.file.".mozilla/native-messaging-hosts/noctalia_reader.json".text;
in
pkgs.runCommand "noctalia-reader-verification" { } ''
  mkdir -p "$out"
  cp ${templates.zen.input_path} "$out/chrome.css.in"
  cp ${templates.zen-content.input_path} "$out/content.css.in"
  cp ${native} "$out/noctalia_reader.json"
''
