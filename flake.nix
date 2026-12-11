{
  description = "NixOS: Niri, Noctalia v5, Zen Browser";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager.url = "github:nix-community/home-manager";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    # OMP 19 поддерживает вход по подписке Mistral; основную nixpkgs не обновляем.
    omp-nixpkgs.url = "github:NixOS/nixpkgs/2786a2a72088ecf32aea5b3ec52099e6a7cff78f";

    noctalia.url = "github:noctalia-dev/noctalia";
    # Без nixpkgs.follows: иначе хэш не совпадает со сборкой в noctalia.cachix
    # и noctalia (C++) компилируется локально при каждом обновлении

    flyline.url = "github:HalFrgrd/flyline";
    flyline.inputs.nixpkgs.follows = "nixpkgs";

    # Своя nixpkgs у chaotic оставлена намеренно: пакеты собираются поверх неё
    # и берутся из кэша chaotic-nyx (ядро cachyos и т.п.)
    chaotic.url = "github:chaotic-cx/nyx/nyxpkgs-unstable";
    chaotic.inputs.home-manager.follows = "home-manager";

    # Zen Browser: сообщество-флейк, в nixpkgs пакета нет.
    zen-browser.url = "github:0xc000022070/zen-browser-flake";
    zen-browser.inputs.nixpkgs.follows = "nixpkgs";
    zen-browser.inputs.home-manager.follows = "home-manager";

  };

  outputs =
    {
      self,
      nixpkgs,
      chaotic,
      ...
    }@inputs:
    {
      # nix fmt $(git ls-files '*.nix') — единый стиль; nix flake check — сборка толика
      formatter.x86_64-linux = nixpkgs.legacyPackages.x86_64-linux.nixfmt;

      checks.x86_64-linux.toplevel = self.nixosConfigurations.nixos.config.system.build.toplevel;

      nixosConfigurations.nixos = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = { inherit inputs; };
        modules = [
          ./hosts/nixos

          chaotic.nixosModules.default
        ];
      };
    };
}
