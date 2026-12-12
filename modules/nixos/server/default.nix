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
    ../runsten.nix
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
  # integration, which needs no secrets here. See docs/server/evcc.md.
  local.nixos.evcc.enable = true;

  # Runsten (modules/nixos/runsten.nix): the EV trip/charge logbook, reading the
  # Polestar through its Data Portal. Off until its two keys exist in nix-secrets
  # (`runsten/db_password`, `runsten/token_key`) — activation fails on a
  # declared-but-missing key, so flip this once they are in and
  # `nix flake update nix-secrets` has been run. See docs/server/runsten.md.
  local.nixos.runsten.enable = true;
}
