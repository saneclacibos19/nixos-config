{ pkgs, config, ... }:

let
  extension = pkgs.callPackage ./package.nix { };
  host = pkgs.writeShellScript "noctalia-reader-host" ''
    exec ${pkgs.python3}/bin/python3 ${./host.py}
  '';

  manifest = builtins.toJSON {
    name = "noctalia_reader";
    description = "Read-only Noctalia palette";
    path = "${host}";
    type = "stdio";
    allowed_extensions = [ "noctalia-reader@local" ];
  };

  extensionSettings = {
    installation_mode = "force_installed";
    install_url = "file://${extension}/noctalia-reader.xpi";
    private_browsing = true;
  };
in
{
  # Zen читает манифесты из ~/.mozilla/native-messaging-hosts
  home.file.".mozilla/native-messaging-hosts/noctalia_reader.json".text = manifest;

  programs.zen-browser.policies.ExtensionSettings."noctalia-reader@local" = extensionSettings;
}
