# Home server profile for hl: everything from the former channel-based
# configuration, split into concern modules.
{
  imports = [
    ../common.nix
    ../hardware.nix
    ../networking.nix
    ../home-assistant.nix
    ../mqtt.nix
    ../evcc.nix
    ../media.nix
    ../sops.nix
    ../tailscale-serve.nix
  ];

  # Concern modules above contribute their own routes; this only turns the
  # mechanism on (`tailscale serve`, i.e. tailnet-only, never `funnel`).
  local.nixos.tailscaleServe.enable = true;

  # evcc (modules/nixos/evcc.nix) stays off until a sponsorship token exists:
  # its Peblar driver is sponsorship-gated, and switching it on also requires
  # three new keys in nix-secrets (`evcc/sponsortoken`,
  # `mosquitto/evcc_{password,hashed_password}`) before the next activation.
  # Charging/monitoring in the meantime comes from the Home Assistant Peblar
  # integration, which needs no secrets here. See README, "EV charging".
  local.nixos.evcc.enable = false;
}
