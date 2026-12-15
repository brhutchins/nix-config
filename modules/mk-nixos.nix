# NixOS counterpart of ./mk-darwin.nix. Builds a `nixosSystem` from the stable
# `inputs.nixpkgs` (nixos-26.11); `nixpkgs-unstable` is exposed only as the
# `pkgs.unstable` instance consumed by Home Manager core tools (see
# ./nixos/unstable.nix) and the temporary Home Assistant override.
{ inputs }:
let
  system = "x86_64-linux";
  data = import ./data;
in
{
  mkHost =
    {
      profile,
      home,
      hostConfig,
    }:
    let
      username = data.username;
    in
    inputs.nixpkgs.lib.nixosSystem {
      specialArgs = { inherit inputs system username; };
      modules = [
        # `pkgs.unstable.*` for HM core tools; the system itself stays on stable.
        ./nixos/unstable.nix
        profile
        hostConfig
        inputs.home-manager.nixosModules.home-manager
        {
          home-manager.extraSpecialArgs = { inherit inputs system username; };
          home-manager.sharedModules = [
            inputs.nixvim.homeModules.nixvim
            inputs.nix-index-database.homeModules.default
          ];
        }
        home
      ];
    };
}
