# NixOS home server. Everything service-specific lives in
# modules/nixos/server; this file only declares the host surface: bootloader,
# hostname, hardware scan and stateVersion.
{ self, inputs, ... }:
let
  mkHost = (import ../modules/mk-nixos.nix { inherit inputs; }).mkHost;
in
{
  flake.nixosConfigurations.hl = mkHost {
    profile = ../modules/nixos/server;
    home = ../home-manager/machines/nixos-hl.nix;
    hostConfig =
      { ... }: {
        imports = [
          # Generated on hl with `nixos-generate-config`; contains filesystem
          # UUIDs, kernel modules and swap needed at build time.
          ./hl/hardware-configuration.nix
        ];

        boot.loader.systemd-boot.enable = true;
        boot.loader.efi.canTouchEfiVariables = true;

        zramSwap.enable = true;
        swapDevices = [ { device = "/var/lib/swapfile"; size = 8 * 1024; } ];

        networking.hostName = "hl";

        system.configurationRevision = self.rev or null;

        # First version of NixOS installed on this machine — do NOT change
        # (matches the channel-based configuration this host migrated from).
        system.stateVersion = "23.11";
      };
  };
}
