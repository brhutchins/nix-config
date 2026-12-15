# Makes `pkgs.unstable` resolve for Home Manager core tools (`unstable.ketch`,
# `pkgs.unstable.atuin`, ...) and the Home Assistant override in
# home-assistant.nix, while the system packages stay on the stable
# `inputs.nixpkgs`. Mirrors modules/darwin/unfree-personal.nix and reuses the
# same Darwin overlay set, which only overrides cross-platform packages
# (ketch, atuin, curl-impersonate) that also exist on Linux.
{ inputs, ... }: {
  nixpkgs.overlays = [
    (final: super: {
      unstable = import inputs.nixpkgs-unstable {
        localSystem = super.stdenv.hostPlatform.system;
        overlays = import ../darwin/unstable-overlays.nix;
      };
    })
  ];

  # The Darwin side grants unfree via per-profile allow-lists; the server has
  # no profile-specific unfree needs, so just allow the general case.
  nixpkgs.config.allowUnfree = true;
}
