# Home server profile for hl: everything from the former channel-based
# configuration, split into concern modules.
{
  imports = [
    ../common.nix
    ../hardware.nix
    ../networking.nix
    ../home-assistant.nix
    ../mqtt.nix
    ../media.nix
    ../sops.nix
  ];
}
