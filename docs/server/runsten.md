# Runsten (EV logbook)

`modules/nixos/runsten.nix` runs [Runsten](https://runsten.app), an open-source
trip and charge logbook: the collector polls the manufacturer's API — the
**Polestar Data Portal** here — through a credential of your own, stores every
response in PostgreSQL, and works trips, charges, their cost at your tariff, the
charging curve and an estimate of the battery's capacity out of them. Upstream
ships four containers and documents Compose only; here the database is
`services.postgresql` on `hl` itself, and the three binaries (`api`, `collector`,
`web`) run as pinned `ghcr.io/runsten-app/runsten-*` images with
`--network=host`, so their only listeners are on loopback.

**Off** by default (`local.nixos.runsten.enable = false` in
`modules/nixos/server/default.nix`). To switch it on:

1. Add two keys to `nix-secrets/hl.yaml` (its README has the ceremony), then
   `nix flake update nix-secrets`, set `local.nixos.runsten.enable = true` and
   rebuild — the keys are only declared while the module is on, because
   activation fails on a declared-but-missing one:
   - `runsten/db_password` — `openssl rand -hex 24`. Hex because it goes into
     the database URL, where reserved characters would need escaping.
   - `runsten/token_key` — `openssl rand -base64 32`. **Keep a copy in your
     password manager, apart from the backups**: it encrypts the Polestar
     credential in the database. A dump restored without it keeps every trip and
     charge but loses the connection, which is then made again.
2. Create the instance's single account, once, after the first switch — it asks
   for the password twice, without echo (15 characters or more):

   ```sh
   sudo podman run --rm -it --network=host \
     --env-file /run/secrets/rendered/runsten.env \
     ghcr.io/runsten-app/runsten-api:<version> user create <name>
   ```

   `<version>` is `local.nixos.runsten.version` — currently `0.47.0`; the
   placeholder keeps the commands correct when the pin is bumped (likewise
   the `rebuild` command below).
3. Open `https://hl.<tailnet>.ts.net:8450`, sign in, and connect the car on
   **Connection**: paste the credential you create in Polestar's Data Portal
   (the five domains it must grant are in [Runsten's Polestar
   guide](https://runsten.app/docs/guide/polestar)). That credential reads for
   **90 days**; Runsten reminds you two weeks before it expires, and a fresh
   one is pasted on the same page. The collector reads the first data a few
   minutes later.

Maps, reverse geocoding and the update check are off by default: tiles are
fetched by the browser from a third party, addresses from a geocoder, and the
check asks GitHub for the latest release. The options in `runsten.nix` turn
them on — `local.nixos.runsten.mapTiles` (with `mapAttribution` if the
provider requires more than the © OpenStreetMap default; given to both `api`
and `web`, as upstream's Compose does), `geocoderUrl` (a Nominatim-speaking
endpoint, given to `api` and `collector`), and `updateCheck = true` (`api`
only).

```sh
# on hl
systemctl status runsten-db-init podman-runsten-api podman-runsten-collector podman-runsten-web
journalctl -u podman-runsten-collector -f        # API errors, quota, token refreshes

# work trips and charges out again from the stored responses (after a restore,
# or an update that improves how they are found); manual costs are kept
sudo podman run --rm --network=host \
  --env-file /run/secrets/rendered/runsten.env \
  ghcr.io/runsten-app/runsten-collector:<version> rebuild

# backup: it holds VINs and locations, so treat the dump as personal data
sudo -u postgres pg_dump --format=custom runsten > runsten-$(date +%F).dump
```

Updates are a bump of `local.nixos.runsten.version` plus a rebuild (the units
pull the tag they name on their next start). Take a dump first — the upstream
`deploy/update.sh` does, and it also runs the restart in order.
