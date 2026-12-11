# EV charging concern: evcc in front of the Peblar Business wallbox, with the
# HomeWizard Wi-Fi P1 meter as the grid (EVU) meter.
#
# Split of concerns: the site title, sponsorship token and MQTT broker are
# declarative here; every device — grid meter, wallbox and loadpoint — is
# configured in the evcc UI and lives in evcc's own database (see the note in
# `settings`), so charging hardware can be added or re-addressed without a
# rebuild.
#
# **Off by default.** `local.nixos.evcc.enable` is the single switch (set in
# modules/nixos/server/default.nix): while it is false this file contributes
# nothing — no service, no Serve route, no MQTT user, and, importantly, no sops
# secrets, so a rebuild never demands keys that have not been created yet.
#
# Enabling it requires three new keys in the nix-secrets repo first (see
# sops.nix and README, "EV charging"); activation fails on a declared-but-missing
# key. `evcc/sponsortoken` is the blocker today: `type: peblar` is a
# sponsorship-gated driver (charger/peblar.go is not MIT licensed) and without a
# valid token evcc starts but refuses to construct the charger
# (api.ErrSponsorRequired), leaving the loadpoint unavailable.
#
# Two parts are *not* declarative on the device side either, so a rebuild alone
# does not make charging work:
#   - the Peblar only speaks Modbus TCP from firmware 1.6 on, and its Modbus
#     server must be switched on in the charger's own web UI. Its built-in smart
#     charging strategy has to be set to "Default" as well, otherwise the
#     charger's own logic fights evcc's current limits.
#   - the HomeWizard has to have "local API" enabled in the HomeWizard app;
#     without it `/api` answers 404 and evcc refuses the meter.
#
# evcc is not the only way in: Home Assistant ships a first-class Peblar
# integration (home-assistant.nix enables the component) that drives the local
# REST/web API and deliberately leaves the Modbus API alone, so both can run
# against the same charger without fighting over the current limit. That
# integration is the working setup while this module is off. See README,
# "EV charging".
{ config, lib, ... }:
let
  cfg = config.local.nixos.evcc;

  port = 7070;

  # `\${...}` is an escaped interpolation in Nix, i.e. the literal text
  # `${...}` lands in the store YAML: the NixOS module renders this config into
  # the store and runs it through envsubst with the EnvironmentFile from
  # sops.nix, so the secrets are substituted at start-up, never at build.
  settings = {
    network = {
      # mDNS announcement name; the UI itself listens on all interfaces.
      host = "hl";
      port = port;
    };

    log = "info";

    sponsortoken = "\${EVCC_SPONSOR_TOKEN}";

    site = {
      # Seed only: the UI can rename it, and that lands in the settings database,
      # which wins over this value at start-up.
      title = "Home";
      # No `meters.*` refs here: the grid meter is added in the UI
      # (*Configuration → Grid*), which stores the `site.meters.grid` ref in the
      # settings database as `db:<id>`. PV/battery can follow the same way; the
      # GoodWe inverter currently lives in Home Assistant only, and adding PV is
      # what makes the `pv`/`minpv` charge modes usable.
    };

    # Price-based charging is why evcc is here rather than the charger's own
    # solar modes or an HA automation: the charger knows nothing about tariffs,
    # and evcc's planner picks the cheapest slots for a target. Neither tariffs
    # nor the planner are sponsorship-gated — only the charger driver is.
    #
    # `epexprijzen-nl` needs no token and carries every Dutch supplier's
    # day-ahead prices including energy tax and provider charge; `entsoe` is the
    # token-based alternative (`domain = "BZN|NL"`). Prices are quarterly in NL,
    # which is also the template's default.
    #
    # tariffs.grid = {
    #   type = "template";
    #   template = "epexprijzen-nl";
    #   provider = "<provider>"; # as listed by the template, e.g. tibber, zonneplan
    #   "price-interval" = "quarterly";
    #   # Only set `charges` if your supplier's fee is not already in the price
    #   # above; anything set here is subtracted from the template's value first.
    #   charges = 0.02;
    # };
    #
    # Target charging is then a plan on the loadpoint: the cheapest slots that
    # fit `energy` (kWh) before `targetTime`. Energy rather than SoC keeps a
    # vehicle integration optional; add a vehicle in the UI later if you want
    # SoC-based planning. Tariffs are also editable in the UI (they land in the
    # same settings database), so a YAML block here is optional.

    # No `meters`, `chargers` or `loadpoints` here on purpose: all devices are
    # created in the UI (Configuration → Grid / Charger / Loadpoint) and stored
    # in evcc's own SQLite database. That keeps IP addresses, the wallbox's unit
    # id and the loadpoint's mode/plan editable from the browser instead of
    # needing a rebuild, at the cost of that state living outside Nix.
    #
    # They have to move together: UI-created devices are named `db:<id>`, so a
    # static reference here (`site.meters.grid`, a loadpoint's `charger`) could
    # only point at that unstable id. Everything above (site title, sponsorship,
    # MQTT) stays declarative and is merged with the database at start-up.
    #
    # Values to enter when adding the devices in the UI:
    #   grid meter: HomeWizard, uri http://<homewizard-p1-ip> (local API enabled
    #               in the HomeWizard app, else /api answers 404)
    #   charger:    Peblar, uri <peblar-ip>:502, id 255 (fixed by the driver)
    # The charger publishes meter values, CP state and its own current limit,
    # so it needs no separate charge meter. The UI's "test connection" button is
    # sponsorship-gated exactly like start-up: without an authorised token it
    # fails with "sponsorship required" rather than a network error.
    #
    # Persistence: HOME=/var/lib/evcc and StateDirectory=evcc, so the database
    # is /var/lib/evcc/.evcc/evcc.db — it survives restarts and rebuilds, but
    # not a wiped /var/lib, and it is not in git. Use the UI's config backup if
    # that matters.

    # Publishes site/loadpoint state to the local broker as `<topic>/site/...`,
    # `<topic>/loadpoint/...`. Password via envsubst (see sops.nix); the evcc
    # user's ACL in mqtt.nix is `evcc/#` only.
    mqtt = {
      broker = "127.0.0.1:1883";
      topic = "evcc";
      user = "evcc";
      password = "\${EVCC_MQTT_PASSWORD}";
    };
  };
in
{
  options.local.nixos.evcc = {
    enable = lib.mkEnableOption "evcc, the EV charge controller for the Peblar wallbox";
  };

  config = lib.mkIf cfg.enable {
    services.evcc = {
      enable = true;
      environmentFile = config.sops.templates."evcc.env".path;
      inherit settings;
    };

    # evcc has no UI authentication (the `auth` in its source is provider OAuth
    # for vehicles, not a login), and it always listens on 0.0.0.0. While
    # networking.firewall is off on hl that makes 7070 reachable from the LAN,
    # where anyone could start a charge or edit the configuration. Nothing is
    # opened for it here on purpose: use the Serve route below, and keep 7070 out
    # of `networking.firewall.allowedTCPPorts` when the firewall is re-enabled.
    #
    # Tailnet-only HTTPS in front of the UI (see tailscale-serve.nix); the UI is
    # a websocket-backed SPA, which Serve proxies.
    local.nixos.tailscaleServe.routes.evcc = {
      httpsPort = 8449;
      target = "http://127.0.0.1:${toString port}";
    };

    # The module already wants/after network-online.target and orders against
    # mosquitto.target; merge in the broker itself so the first publish does not
    # race the listener (evcc reconnects either way, this just keeps the log
    # quiet on boot).
    systemd.services.evcc = {
      wants = [ "mosquitto.service" ];
      after = [ "mosquitto.service" ];
    };
  };
}
