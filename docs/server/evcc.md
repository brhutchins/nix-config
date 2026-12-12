# EV charging (evcc)

`modules/nixos/evcc.nix` configures [evcc](https://evcc.io) for the wallbox,
with the P1 meter as grid meter. It is **off** by default —
`local.nixos.evcc.enable = false` in `modules/nixos/server/default.nix.

To switch it on:

1. Set `local.nixos.evcc.enable = true`.
2. Add `evcc/sponsortoken`, `mosquitto/evcc_password` and
   `mosquitto/evcc_hashed_password` to `nix-secrets`, then
   `nix flake update nix-secrets` and rebuild (= the [MQTT clients](secrets.md#mqtt-clients) rules;
   the keys are only declared while the module is on, because activation fails
   on a declared-but-missing one).
3. On the devices themselves, enable the interfaces the chosen drivers need —
   the module's header comment lists them, including the meter's local API in
   the vendor app.
4. In the UI: *Configuration → Grid* (HomeWizard, `http://<homewizard-p1-ip>`),
   then *Charger* (`Peblar`, `<peblar-ip>:502`, unit id `255`) and a *Loadpoint*
   on it. Nothing about the devices is in Nix.

The UI is then reachable at `https://hl.<tailnet>.ts.net:8449` (tailnet-only,
see `tailscale-serve.nix`), and evcc publishes its state to the local broker
under `evcc/#`. Credentials reach the YAML through a sops-rendered environment
file at start-up (`envsubst`), so they never enter the Nix store.

## Devices live in the UI

Only the site title, sponsorship token and MQTT broker are declared in Nix. The
UI-created devices are stored in evcc's SQLite database at
`/var/lib/evcc/.evcc/evcc.db` (`HOME` + `StateDirectory` from the module). They
are named `db:<id>`, which is why everything that references them (the site's
`meters.grid`, a loadpoint's `charger`) is set in the UI too instead of in
YAML.

```sh
# on hl, once enabled
systemctl status evcc
journalctl -u evcc -f                       # config errors surface here
curl -s localhost:7070/api/state | jq '.result.loadpoints[] | {mode, chargePower}'
```

## Charger in Home Assistant

Home Assistant has a native integration for the charger, enabled through the
component list in `modules/nixos/home-assistant.nix`. Add it in the UI
(*Settings → Devices & services → Add integration*): it is auto-discovered over
mDNS, or set up manually with the device's host and local web password, which is
then kept in HA's `.storage` instead of sops. It uses a different interface on
the charger than evcc, so the two can run side by side.
