# Системные модули по темам: железо, загрузка, рабочее окружение, сеть и службы,
# nix/Home Manager, ужесточение. Один файл — одна тема.
{ ... }:
{
  imports = [
    ./base.nix
    ./boot.nix
    ./hardware.nix
    ./desktop.nix
    ./network.nix
    ./services.nix
    ./nix.nix
    ./hardening.nix
  ];
}
