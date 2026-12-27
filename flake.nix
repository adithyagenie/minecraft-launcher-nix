{
  description = "Minecraft Launcher package";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
      pkgsFor = system: import nixpkgs {
        inherit system;
        config = {
          allowUnfree = true;
        };
      };
    in
    {
      packages = forAllSystems (system:
        let
          pkgs = pkgsFor system;
          minecraft-launcher = pkgs.callPackage ./package.nix { };
        in
        {
          inherit minecraft-launcher;
          minecraft-launcher-core = minecraft-launcher.core;
          default = minecraft-launcher;
        });

      overlays.default = final: prev: {
        minecraft-launcher = final.callPackage ./package.nix { };
      };
    };
}
