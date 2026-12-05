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
    ../tailscale-serve.nix
  ];

  # Concern modules above contribute their own routes; this only turns the
  # mechanism on (`tailscale serve`, i.e. tailnet-only, never `funnel`).
  local.nixos.tailscaleServe.enable = true;
}
