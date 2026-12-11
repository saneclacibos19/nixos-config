{ ... }:
{
  imports = [
    ./hardware-configuration.nix
    ../../system
  ];

  networking.hostName = "nixos";

  my.user = {
    name = "astra";
    description = "Astra";
  };

  system.stateVersion = "26.05";
}
