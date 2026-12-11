# `nix-config`

My multi-host Nix flake built with [flake-parts] and a dendritic module
layout. Manages several hosts from a single flake: personal macOS
machines and a work laptop (all via nix-darwin), plus a NixOS home
server. Host names below are this repo's flake keys; rename them when
adapting the config.

## Prerequisites

- Nix 2.18+ with flakes enabled, **or** [Determinate Systems]' Nix installer
  (used on the personal hosts, which rely on Determinate's `determinateNix`
  module).
- [nix-darwin] (pulled in as a flake input — no standalone install needed).
- macOS on Apple Silicon (`aarch64-darwin`). `x86_64-darwin` is declared in
  `flake/per-system.nix` but untested.
- For the NixOS host (`hl`): `x86_64-linux`, deployed locally on the server
  (see below).

## Before first build

Personal data (name, email, git usernames, SSH signing key names) is kept out of
version control. Before the first build:

```sh
mkdir -p ~/.config/nix-config
cp modules/data/private.toml.example ~/.config/nix-config/private.toml
```

Then edit `~/.config/nix-config/private.toml` with your actual values.

Build and switch with `--impure` so Nix can read the private file:

```sh
sudo darwin-rebuild switch --flake .#MacMini --impure
```

`switch`/`activate` must run as root. Once elevated, `darwin-rebuild` resets
`HOME` to root's home, so the private file is located via `SUDO_USER` (the
invoking user's home) rather than `$HOME`. That means
`sudo --preserve-env=HOME` does **not** help and is not needed. If the file
lives somewhere else, point at it explicitly with
`sudo --preserve-env=NIX_CONFIG_PRIVATE NIX_CONFIG_PRIVATE=/abs/path/private.toml ...`.

## Hosts

| Configuration key     | Host            | Profile   | Home-manager machine        | Nix install  |
| --------------------- | --------------- | --------- | --------------------------- | ------------ |
| `darwinConfigurations.MacMini`           | personal desktop | `personal` | `darwin-personal.nix`  | Determinate  |
| `darwinConfigurations.MBA`           | personal laptop  | `personal` | `darwin-personal.nix`  | Determinate  |
| `darwinConfigurations.PLN`  | work laptop       | `work`     | `darwin-pln.nix`       | system nix   |
| `nixosConfigurations.hl`    | NixOS home server | `nixos/server` | `nixos-hl.nix`         | Determinate  |

The `system.stateVersion` constraint is embedded in each host file and must not
be changed (6 on the personal hosts, 4 on the work host, `23.11` on `hl`).

### Git commit signing

`local.core.git.signing` picks the signing scheme per host.

## Server secrets (sops-nix)

Service credentials on `hl` are managed with [sops-nix] Encrypted secrets live
in the **private** `brhutchins/nix-secrets` repo, wired in as the `nix-secrets`
flake input (`git+ssh`, so any machine that builds `hl` needs read access; a
read-only GitHub deploy key is enough). Plaintext exists only at activation
time under `/run/secrets` (tmpfs, root-owned).

Secrets are added and rotated **in nix-secrets, and not in this repo** — its
README covers the key ceremony (host key on the server, admin key on a machine
you trust), filling and encrypting values, and rotating users.

### MQTT clients

The broker (`mqtt.nix`) allows no anonymous access. Every client is a user with
its own password and topic ACL:

| User            | Used by        | Password source                                      | ACL                                 |
|-----------------|----------------|------------------------------------------------------|-------------------------------------|
| `root`          | admin          | `mosquitto/root_hashed_password` (hash only)         | `#`                                 |
| `zigbee2mqtt`   | Zigbee2MQTT    | `mosquitto/zigbee2mqtt_password` via `zigbee2mqtt.env` | `zigbee2mqtt/#`, `homeassistant/#` |
| `frigate`       | Frigate        | `mosquitto/frigate_password` via `frigate.env`       | `frigate/#`, `homeassistant/#`      |
| `itho`          | Itho WiFi add-on | entered in the add-on's MQTT setup                 | `itho/#`, `homeassistant/#`         |
| `evcc`          | evcc, only while `local.nixos.evcc.enable` | `mosquitto/evcc_password` via `evcc.env` | `evcc/#` |
| `homeassistant` | Home Assistant | entered in HA's UI                                   | `#`                                 |

Add or rotate a user from a machine holding the admin key — the commands run
in the nix-secrets repo (see its README, "MQTT users"); then declare any new
user in `mqtt.nix` and `sops.nix`, bump the `nix-secrets` input
(`nix flake update nix-secrets`), and rebuild. Create the secrets before
rebuilding: sops-nix fails activation on a missing key.

Rotate the `<user>_password` and `<user>_hashed_password` keys **together**, in
one session, from one `$pw` value: they are independent keys, so updating only
one leaves the client presenting a password the broker does not accept
(`CONNACK 5`, "not authorised"). The rebuild then propagates the change by
itself — `sops.nix` sets `restartUnits` so the broker is restarted (it rebuilds
its password file from the hash only at start) and the env-template clients
(Frigate, Zigbee2MQTT) are recreated with the new value.

- **Frigate:** in `frigate.config.yaml`, set `mqtt: user: frigate` and
  `password: "{FRIGATE_MQTT_PASSWORD}"`. Frigate substitutes the value from the
  container environment (`frigate.env`).
- **Home Assistant:** add the `homeassistant` user and password under
  Settings → Devices & services → MQTT → Configure (read the password from
  the nix-secrets repo — see its README).
- **Itho WiFi add-on:** in the add-on's web UI, point MQTT at `hl`/the host IP,
  port `1883`, username `itho`, and the password from the nix-secrets repo.
  Leave the base topic at its default `itho` and the HA discovery topic at
  `homeassistant`; the ACL above covers both.
- Passwords cross the LAN in cleartext on port 1883. Add a TLS listener if that
  matters to you.

### Pi coding agent credentials

`pi` on `hl` runs under nono, whose phantom-credential routes normally resolve
provider keys from the system keystore (macOS Keychain / Linux Secret Service,
service `nono`). A headless host has no Secret Service, so
`home-manager/machines/nixos-hl.nix` sets
`local.tools.pi.sandbox.credentialDir = ~/.config/nono/secrets` and the routes
read one plain file per account (`file://` references) instead.

These files are **not** managed by Nix, sops or git: nono's credential proxy
reads them at runtime, supervisor-side, so they are never needed at build time
and no ciphertext has to be committed. The directory is created by Home Manager
activation (mode `0700`); create the files by hand, `0600`:

| File in `~/.config/nono/secrets/` | Route                       | Notes |
| --------------------------------- | --------------------------- | ----- |
| `GH_TOKEN`                        | `github_api` (`githubRead`) | Fine-grained, read-only PAT. |
| `OPENCODE_API_KEY`                | `opencode_go`               | |
| `NEURALWATT_API_KEY`              | `neuralwatt`                | |
| `DEEPSEEK_API_KEY`                | `deepseek`                  | |

```sh
install -d -m 700 ~/.config/nono/secrets
install -m 600 /dev/null ~/.config/nono/secrets/GH_TOKEN
printf '%s' "$PAT" > ~/.config/nono/secrets/GH_TOKEN
```

A missing file just disables that route (nono warns "Credential not found" and
denies requests for it). Because the proxy reads them outside the sandbox and
the profile grants no access to that directory, the sandboxed agent cannot read
them — it only ever sees a per-session phantom token. Keys you also keep in
`~/.pi/agent/auth.json` keep working unsandboxed; the routes only matter for
calls made from inside the sandbox.

## Tailnet-only web access (hl)

| Tailnet URL                             | Service              | Loopback target                    |
| --------------------------------------- | -------------------- | ---------------------------------- |
| `https://hl.<tailnet>.ts.net/`          | Home Assistant       | `http://127.0.0.1:8123`            |
| `https://hl.<tailnet>.ts.net:8443`      | Frigate (auth UI)    | `https+insecure://127.0.0.1:8971`  |
| `https://hl.<tailnet>.ts.net:8444`      | go2rtc               | `http://127.0.0.1:1984`            |
| `https://hl.<tailnet>.ts.net:8445`      | Zigbee2MQTT          | `http://127.0.0.1:8080`            |
| `https://hl.<tailnet>.ts.net:8446`      | ESPHome dashboard    | `http://127.0.0.1:6052`            |
| `https://hl.<tailnet>.ts.net:8447`      | Deluge web           | `http://127.0.0.1:8112`            |
| `https://hl.<tailnet>.ts.net:8448`      | Homebridge UI        | `http://127.0.0.1:8581`            |
| `https://hl.<tailnet>.ts.net:8449`      | evcc (when enabled)  | `http://127.0.0.1:7070`            |
| `https://hl.<tailnet>.ts.net:8450`      | Runsten (when enabled) | `http://127.0.0.1:18082`         |

### Frigate over TLS

Two certificates, two audiences — both intentional:

| Where   | URL                                | Certificate                                     |
| ------- | ---------------------------------- | ----------------------------------------------- |
| LAN     | `https://<lan-ip>:8971`            | Frigate's self-signed, generated on first start |
| Tailnet | `https://hl.<tailnet>.ts.net:8443` | Let's Encrypt, via Tailscale Serve              |

The self-signed pair is generated into `/config/tls/` — on `hl` that is
`~/.config/frigate/tls/{privkey.pem,fullchain.pem}`, since `/config` is the
bind-mounted `~/.config/frigate` — so it is **stable across container recreates
and rebuilds** and the browser decision is one-time. It is issued with `openssl
... -days 365` and only regenerated when the files are missing, so it will pop
the warning again around a year on: delete `~/.config/frigate/tls` and restart
`podman-frigate` for a fresh one.

Frigate prefers real certs at `/etc/letsencrypt/live/frigate/{privkey.pem,fullchain.pem}`
over the self-signed pair. Mounting `tailscale cert` output (or a certbot live
directory, plus its `archive` for the symlinks) there makes the LAN port serve a
valid certificate too.

### EV charging (evcc)

`modules/nixos/evcc.nix` configures [evcc](https://evcc.io) for the wallbox,
with the P1 meter as grid meter. It is **off** by default —
`local.nixos.evcc.enable = false` in `modules/nixos/server/default.nix.

To switch it on:

1. Set `local.nixos.evcc.enable = true`.
2. Add `evcc/sponsortoken`, `mosquitto/evcc_password` and
   `mosquitto/evcc_hashed_password` to `nix-secrets`, then
   `nix flake update nix-secrets` and rebuild (= the *MQTT clients* rules above;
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

#### Devices live in the UI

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

#### Charger in Home Assistant

Home Assistant has a native integration for the charger, enabled through the
component list in `modules/nixos/home-assistant.nix`. Add it in the UI
(*Settings → Devices & services → Add integration*): it is auto-discovered over
mDNS, or set up manually with the device's host and local web password, which is
then kept in HA's `.storage` instead of sops. It uses a different interface on
the charger than evcc, so the two can run side by side.

### Runsten (EV logbook)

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

### Exit node (hl)

`hl` is also a tailnet *gateway*, so devices abroad can (a) reach the home LAN
and (b) send their internet traffic out through the NL connection:

| Requirement                     | Tailscale feature | Advertised on `hl`            |
| ------------------------------- | ----------------- | ----------------------------- |
| Reach `192.168.86.0/24`         | subnet router     | `--advertise-routes=...`      |
| Route internet traffic via NL   | exit node         | `--advertise-exit-node`       |

`modules/nixos/networking.nix` sets `services.tailscale.useRoutingFeatures =
"server"` (which makes NixOS enable IPv4/IPv6 forwarding) and passes both flags
through `services.tailscale.extraSetFlags`; the module's
`tailscaled-set.service` re-applies them at boot with `tailscale set`. No
custom unit is involved.

Advertised routes and the exit node stay **inert until approved**: the device
advertises, the tailnet policy decides. Approval is either a click in the admin
console (Machines → `hl` → *Edit route settings* / *Edit exit node*) or the
declarative equivalent below.

**Tailnet policy** (admin console → Access controls; `autogroup:owner` avoids
putting an email address in this public repo). Access is restricted to the
owner, and the first grant preserves today's behaviour — a tailnet with no
policy file is allow-all, and saving any policy with `grants` switches it to
**deny by default**, which would otherwise cut off the Serve routes above and
plain tailnet access:

```jsonc
{
  "grants": [
    // Owner -> own devices: Serve routes (443/844x), SSH, tailnet IPs.
    { "src": ["autogroup:owner"], "dst": ["autogroup:member"], "ip": ["*"] },
    // The home LAN, through hl's subnet route.
    { "src": ["autogroup:owner"], "dst": ["hl"], "ip": ["192.168.86.0/24"] },
    // Internet egress through hl's exit node.
    { "src": ["autogroup:owner"], "dst": ["autogroup:internet"], "ip": ["*"] }
  ],
  "autoApprovers": {
    "routes": { "192.168.86.0/24": ["autogroup:owner"] },
    "exitNode": ["autogroup:owner"]
  }
}
```

**Client side** (opt-in per device, nothing is pinned in this repo):

```sh
# macOS/Linux CLI: use hl as exit node, keep the local Wi-Fi LAN reachable
tailscale set --exit-node=hl --exit-node-allow-lan-access
tailscale set --exit-node=                      # back to normal routing
```

The Tailscale macOS app and the iOS/Android apps use the same setting (*Exit
nodes* in the menu). nix-darwin's `services.tailscale` only exposes `package`
and `overrideLocalDns`, so there is no declarative knob for it.

**Checks and gotchas**

```sh
# on hl
sysctl net.ipv4.conf.all.forwarding net.ipv6.conf.all.forwarding   # 1
sudo tailscale debug prefs | jq '.AdvertiseRoutes, .AdvertiseExitNode'
```

- A fresh login must pass the flags too: `sudo tailscale up
  --advertise-routes=192.168.86.0/24 --advertise-exit-node`. `tailscaled-set`
  runs `tailscale set` once at boot, which is a no-op while the node is
  `NeedsLogin`.
- Exit-node throughput is bounded by `hl`'s CPU and the WireGuard MTU (~1280),
  not by the Ziggo uplink (~1.28 Gbit/s up).
- mDNS/Avahi names (`.local`) don't cross the tailnet: use IPs or MagicDNS
  names for LAN hosts.
- `/mnt/nas` (NFS) is latency-sensitive and slow over WAN; use SSH/SFTP for
  bulk transfers.
- An exit node is all-or-nothing per device — there is no per-app split
  tunnelling.

## Atuin sync + AI

Private values live under `[atuin]` in `~/.config/nix-config/private.toml`.
The file is per-host local config (not just secrets), so each machine points at
its own endpoints:

| Section / key            | Used by        | Notes                                                                 |
| ------------------------ | -------------- | --------------------------------------------------------------------- |
| `[atuin.sync] address`   | clients        | Sync server URL. Omit on hosts that don't sync (e.g. the work host).  |
| `[atuin.ai.client] endpoint` | clients    | AI bridge URL for this host's CLI.                                    |
| `[atuin.ai.client] key`  | clients        | Optional token the CLI presents; must match the bridge's server key.  |
| `[atuin.ai.server] models` | server       | Advertised models; without a non-empty list the AI bridge stays undeployed. |
| `[atuin.ai.server] key`  | server         | Optional `AUTH_TOKEN` the bridge requires from clients.               |
| `[atuin.ai.server] inferenceKey` | server | Optional token the bridge sends to the inference backend.            |

`hl` is history + sync only: it sets `local.tools.atuin.enable = true` but has
no `[atuin.ai.client]` block, so the Atuin AI settings stay off there. Its
`private.toml` only needs `[atuin.sync].address`.

## Web search (SearXNG + DeGoog + ketch)

ketch can query self-hosted search instances instead of paid backends. SearXNG
stays the default aggregator; DeGoog is an additive, reversible second backend
whose selling point is **per-engine transports** (headless browser, real
Firefox, FlareSolverr) for engines SearXNG's single global `curl_cffi` profile
cannot get past. Both run natively (no container) as launchd daemons.

SearXNG:

- **Work laptop:** loopback `127.0.0.1:9443`, JSON API only.
  `local.tools.pi.searxngUrl` points ketch at it.
- **Personal desktop:** loopback with the web UI plus the JSON API, exposed over
  the tailnet by Tailscale Serve as a `/searxng` path mount on 443 (shared with
  Atuin sync). Tailnet clients point ketch at
  `https://<host>.<tailnet>.ts.net/searxng`.

`modules/darwin/searxng.nix` runs `searxng-run` as a launchd daemon. The
`server.secret_key` is generated on first start into
`~/.config/searxng/secret` (substituted into a store-rendered settings
template), so no secret is written to the Nix store. Configure per host with
`local.darwin.searxng` — see `hosts/macmini.nix` and `hosts/work.nix`.

DeGoog (`modules/darwin/degoog.nix`, package in `packages/degoog/`):

- **Work laptop:** loopback `127.0.0.1:9444` (JSON/UI).
  `local.tools.pi.degoogUrl` points ketch at it. The Zscaler CA is passed via
  `extraEnvironment` so its outbound engines work.
- **Personal desktop:** loopback `127.0.0.1:4444`, exposed over the tailnet by
  Tailscale Serve as a `/degoog` path mount on 443. Tailscale Serve strips the
  mount path before proxying, so the Serve target re-adds it
  (`http://127.0.0.1:4444/degoog`) to match `DEGOOG_BASE_URL`'s path; tailnet
  clients point ketch at `https://<host>.<tailnet>.ts.net/degoog`.

The settings password is generated on first start into
`~/.config/degoog/settings-password` (0600); all mutable state lives under
`~/.config/degoog/data` (`DEGOOG_DATA_DIR`). DeGoog ships with **zero engines**,
so first run needs the web UI wizard to install engines and assign transports —
that part is not declarative. ketch is configured with `KETCH_BACKEND`
(`searchBackend`, default `auto`, which prefers the self-hosted instances) plus
whichever of `KETCH_SEARXNG_URL`/`KETCH_DEGOOG_URL` are set; A/B them with
`ketch search --multi=searxng,degoog`.

## Sandboxed Pi (nono)

On the personal hosts `pi` is a wrapper that runs the real Pi binary under
[nono](https://nono.sh). Seatbelt (macOS) / Landlock (Linux) enforces the policy
before Pi starts: only the working directory, `~/.pi` and `~/.plannotator` are
writable, keychains and `~/.ssh` stay denied, and every provider request
carries a per-session phantom token. The work host keeps the plain,
unsandboxed binary.

```sh
pi                      # sandboxed, with --rollback snapshots
PI_NO_SANDBOX=1 pi      # escape hatch: run Pi directly, no sandbox
nono audit list --command pi
nono rollback list
```

Launch from a repository, not `$HOME`: `workdir` is read-write, so a session
started in `$HOME` can write anywhere in the home directory (credential
directories remain denied).

Plannotator runs inside the sandbox too: `~/.plannotator` (config, drafts, plan
history) is writable, and its review server is pinned to ports 19432-19441 via
`PLANNOTATOR_PORT` — nono denies `listen()` unless the port is granted, and a
small range keeps concurrent sessions working. Unsandboxed sessions keep their
random port.

Nix works inside the sandbox: the profile includes the `nix_runtime` group and
grants connect-only access to the system daemon socket (`filesystem.unix_socket`
for `/private/var/run/nix-daemon.socket` on macOS), so `nix build`, `nix shell`,
`nix run` and flake fetches behave as they do outside it. Pure eval alone does
not need this; anything touching the store does.

### Grants

The base profile is generated at `~/.config/nono/profiles/pi.json` by
`home-manager/modules/tools/pi` — do not edit it by hand, and do not run
`nono profile init/promote` against it (the store symlink is read-only).
Extra access is granted in one of three ways:

1. **One-off session** (wrapper detects `NONO_CAP_FILE` and does not re-wrap):

   ```sh
   nono run --allow-cwd --profile pi-local --read ~/other-repo -- pi
   nono run --allow-cwd --profile pi-local --allow ~/scratch -- pi
   ```

   Use `--read-file` / `--allow-file` for a single file.
2. **`pi-local` overlay** — `~/.config/nono/profiles/pi-local.json` extends the
   managed `pi` profile and is seeded on activation only if missing. It is
   user-owned, so nono's "save suggestions" prompt and `nono profile promote`
   can write to it; add durable grants to its `filesystem.read` /
   `filesystem.allow` arrays. The wrapper uses it automatically when present.
3. **Declarative per-host** — `local.tools.pi.sandbox.readPaths` (read-only) or
   `allowPaths` (read-write) in a machine file, e.g.
   `home-manager/machines/darwin-personal.nix`; rebuild to apply.

Use `nono why --self --path <path> --op read` inside a session to diagnose a
denial. The nono Pi extension adds this guidance to the model's context and a
`/nono-status` command.

### Credentials

Pi's provider keys are injected by nono's L7 proxy: the sandbox only sees
`OPENCODE_API_KEY` / `NEURALWATT_API_KEY` / `DEEPSEEK_API_KEY` set to a phantom
token, and nono swaps in the real key from the `nono` keychain service when the
request reaches the provider.

`auth.json` stays user-owned; Nix does not rewrite it. A stored key outranks the
provider env var, so each routed provider needs an entry that resolves the
phantom env var first and falls back to the keychain outside the sandbox (so
`PI_NO_SANDBOX=1 pi` still works):

```json
{
  "<provider>": {
    "type": "api_key",
    "key": "!sh -c 'printenv <ENV_VAR> || security find-generic-password -s nono -a <ENV_VAR> -w'"
  }
}
```

A plaintext key or a bare `!security …` command wins over the env var and breaks
inside the sandbox. The `nono-auth` extension enforces the shape for routed
providers: it reads the enabled `custom_credentials` routes from `pi.json` and
`pi-local.json` (service name matched to the provider id, with `_` and `-`
interchangeable), and rewrites plaintext keys at session start, before each
turn, on `auth.json` changes, or via `/nono-auth`. It leaves existing
`!command` entries and OAuth credentials untouched, so a hand-written
`!security …` command must include the env-first step itself.

Automatic passes only run inside nono. An unsandboxed instance on the same host
(`PI_NO_SANDBOX=1 pi`) keeps whatever key `/login` stored, so it still works
without a proxy; the next sandboxed session (or `/nono-auth`) normalizes the
entry. Hosts without the sandbox do not install the extension, and after a
rewrite `PI_NO_SANDBOX=1 pi` resolves through the `nono` keychain, so the real
key must be stored there.

Sandboxed and unsandboxed sessions can run at the same time: both read the same
`auth.json`, the sandboxed one resolves the phantom token, the unsandboxed one
falls back to the `nono` keychain, and both share the provider account and its
quota. Pi caches a `!command` key for the process lifetime, so restart a running
unsandboxed session to pick up a rotated keychain item; and a `/login` in either
session is rewritten by a running sandboxed session's watcher, after which the
unsandboxed side resolves from the keychain.

Store each real key once under nono's keychain service:

```sh
security add-generic-password -U -s nono -a <ENV_VAR> -w
```

Inside nono a route validates one inbound auth shape. The configured routes
accept `Authorization: Bearer` (the `openai-completions` format used by the
default `opencode-go` / `deepseek-v4.1-flash` model). `opencode-go` models that
speak the `anthropic-messages` format (`x-api-key`) are not reachable through
the phantom route yet.

### GitHub access (read-only)

With `local.tools.pi.sandbox.githubRead = true` (set on the personal hosts) the
profile routes `https://api.github.com` through a fine-grained GitHub token, so
`gh` can read pull requests, issues and checks inside the sandbox. The token
never enters the sandbox: nono injects it at the proxy, and `gh` only sees the
per-session phantom in `GH_TOKEN`. `GH_CONFIG_DIR` points at
`~/.pi/agent/gh`, so the real `~/.config/gh` (and any token stored there) stays
unreadable.

Create a **fine-grained PAT with read-only permissions** (Contents, Pull
requests, Issues, Metadata — limited to the repos you need) and store it once:

```sh
security add-generic-password -U -s nono -a GH_TOKEN -w
```

The route injects the token for any `api.github.com` request, so the PAT's
scopes are the capability boundary — a read-only token means no comments,
merges or pushes even though `gh` could attempt them. Works inside the sandbox:
`gh pr view/diff/list/files/checks`, `gh issue view/list`, `gh api` GET calls,
and Plannotator's `/plannotator-review <PR URL> --no-local` (the default local
checkout needs git credentials). Still unavailable: `gh pr checkout` and private
git fetches, `git push`, commit signing, and `gh extensions` such as `gh copilot`
(the gh data directory is denied; use Pi's native `github-copilot` provider
instead). For GitHub Enterprise, add a separate route for the enterprise API
host and its origin.

### Not available inside the sandbox

These are credential denials, not network denials — the sandbox has outbound
network, but not the secrets these tools need:

- Private git remotes, `git fetch`/`git push` and commit signing: the keychain
  token and `~/.ssh` are denied. Local git operations and public HTTPS clones
  work; use `git commit --no-gpg-sign`.
- `gh pr checkout`, gh extensions (`gh copilot`), and any authenticated GitHub
  operation outside `api.github.com` (the read-only route above only covers the
  REST/GraphQL API).
- Any other keychain-backed CLI (`aws-vault`, credential helpers, …).

Do PR reviews, pushes and signed commits in an unsandboxed session
(`PI_NO_SANDBOX=1 pi`) or on a host without the sandbox.

### OAuth providers

OAuth providers (GitHub Copilot, Claude Pro/Max, ChatGPT/Codex) do not use
phantom routes: Pi runs the device/OAuth flow itself, stores `type: "oauth"`
credentials with a refresh token in `auth.json`, and refreshes them over direct
HTTPS. The `nono-auth` extension deliberately leaves those entries alone. This
works inside the sandbox — `auth.json` is writable and non-routed traffic is not
blocked — but the live access token sits inside the sandbox, where the agent can
read it. There is no phantom-token protection for OAuth, so treat a work
Copilot/Claude token as accessible to the sandboxed agent.

Use Pi's native `github-copilot` provider rather than `gh copilot` inside the
sandbox: the gh extension data directory is denied, and the Copilot token
exchange is a separate credential flow (the read-only GitHub route above only
covers `api.github.com` reads, and the PAT may not carry Copilot access). Run
`gh copilot` unsandboxed, or on the work host where the sandbox is off. For
GitHub Enterprise, the device-login verification URL belongs to the enterprise
domain; open it manually (or extend `open_urls.allow_origins` in the module).

Static API keys that need a non-Bearer shape are still routable: nono supports
`inject_mode` header/url_path/query_param/basic_auth with `inject_header`,
`query_param_name` and `credential_format`. One route injects one credential
shape. Ambient cloud credentials (Bedrock, Vertex) are denied by the base
profile (`~/.aws`, gcloud config) and are not routed.

## Usage

From this directory:

```sh
# Build / switch a host (run on the target machine).
# Private values (name, email, etc.) are loaded at eval time from
# ~/.config/nix-config/private.toml and require --impure.
# `switch` requires root; the file is found via SUDO_USER (the invoking
# user's home), because darwin-rebuild resets HOME to root's home. Do not
# bother with --preserve-env=HOME. Use NIX_CONFIG_PRIVATE=/abs/path to
# override the location:
#   sudo --preserve-env=NIX_CONFIG_PRIVATE ... darwin-rebuild switch ...
sudo darwin-rebuild switch --flake .#MacMini --impure
sudo darwin-rebuild switch --flake .#MBA --impure
sudo darwin-rebuild switch --flake .#PLN --impure

# NixOS host (run on hl).
sudo nixos-rebuild switch --flake .#hl --impure

# Evaluate a configuration without building
nix eval .#darwinConfigurations.MacMini.config.system.build.toplevel.drvPath
nix eval .#nixosConfigurations.hl.config.system.build.toplevel.drvPath --impure

# Build a configuration without switching
nix build .#darwinConfigurations.MacMini.config.system.build.toplevel

# Flake sanity check
nix flake check --no-build
```

## Directory layout

```
nix-config/
├── flake.nix              # Thin mkFlake wrapper; all inputs declared here
├── flake.lock             # Generated
├── flake/                 # flake-parts modules
│   ├── darwin-configurations.nix   # Declares the flake.darwinConfigurations option
│   ├── inputs.nix                  # Empty imports; home-manager wired via mk-darwin.nix
│   ├── packages.nix                # Exposes packages/<name> as self.packages.<system>.<name>
│   └── per-system.nix             # Supported systems list
├── hosts/                 # Per-host flake-parts modules (thin)
│   ├── default.nix        # Aggregator: imports each host file explicitly
│   ├── hl.nix             # NixOS home server
│   ├── hl/                # Host-local files (hardware scan)
│   │   └── hardware-configuration.nix
│   ├── macmini.nix
│   ├── macbook.nix
│   └── work.nix
├── modules/               # nix-darwin/nixos modules + the mkHost helpers + shared data
│   ├── mk-darwin.nix      # mkHost { profile, home, hostConfig } -> darwinSystem
│   ├── mk-nixos.nix       # mkHost { profile, home, hostConfig } -> nixosSystem
│   ├── overlays.nix       # Shared overlays (karabiner-elements pin)
│   ├── data/              # Per-user PII and config (private.toml from ~/.config/nix-config/ + --impure)
│   ├── nixos/             # NixOS concern modules
│   │   ├── server/default.nix  # Profile aggregator (all hl concerns)
│   │   ├── common.nix          # User, packages, nix settings, locale, SSH
│   │   ├── hardware.nix        # Bluetooth, Intel graphics/VAAPI
│   │   ├── networking.nix      # NetworkManager, Avahi, Tailscale (subnet router + exit node), NFS, firewall
│   │   ├── home-assistant.nix  # HA + custom Tuiss2HA component + ESPHome
│   │   ├── mqtt.nix            # Mosquitto, Zigbee2MQTT, Matter server
│   │   ├── media.nix           # go2rtc, Frigate/Podman, Jellyfin, Deluge, Homebridge
│   │   ├── sops.nix            # sops-nix: secrets + templates for hl
│   │   ├── tailscale-serve.nix # `tailscale serve` routes (tailnet-only TLS) for the hl UIs
│   │   └── unstable.nix        # pkgs.unstable overlay (HM core tools; system stays stable)
│   └── darwin/            # Feature-tree modules
│       ├── common.nix            # Shared: primaryUser, defaults, tailscale, EDITOR
│       ├── aerospace.nix         # Shared aerospace settings (per-host bits in hostConfig)
│       ├── jankyborders.nix      # Shared: unstable.jankyborders for both hosts
│       ├── touchid.nix           # Shared: PAM sudo_local touchId
│       ├── trackpad.nix          # Shared: trackpad defaults (tap, right-click, drag)
│       ├── homebrew-base.nix     # Shared: onActivation.cleanup = "zap"
│       ├── dev-tools.nix         # Shared: mole + gitu
│       ├── determinate.nix       # Personal only
│       ├── devenv.nix            # Shared: devenv for both profiles
│       ├── llm.nix               # Personal only (lmstudio)
│       ├── tsshd.nix             # Personal only (tsshd pkg + launchd agent)
│       ├── atuin-server.nix      # Personal desktop: Atuin sync server (launchd daemon)
│       ├── atuin-ai-server.nix   # Personal desktop + work host: Atuin AI bridge (gated on data.atuin.ai.server.models)
│       ├── tailscale-serve.nix   # Personal desktop: Tailscale Serve TLS -> loopback services
│       ├── searxng.nix           # Personal desktop + work host: loopback SearXNG (JSON API / web UI)
│       ├── degoog.nix            # Personal desktop + work host: loopback DeGoog (per-engine transports)
│       ├── homebrew-personal.nix # homebrew.enable = false + personal casks
│       ├── homebrew-work.nix     # homebrew.enable = true  + work casks
│       ├── unfree-personal.nix   # unstable overlay + allowUnfreePredicate
│       ├── unfree-work.nix       # unstable overlay + allowUnfreePredicate
│       ├── packages-personal.nix # Personal system packages
│       ├── packages-work.nix     # Work system packages + nix.settings + zsh
│       ├── gc.nix                # Work only: weekly nh clean launchd agent
│       ├── thaw.nix              # Thaw menu bar manager (shared module, work-enabled)
│       ├── personal/default.nix  # Aggregator: imports personal feature modules
│       └── work/                 # Work feature modules
│           ├── default.nix       # Aggregator: imports work feature modules
│           ├── zscaler.nix       # Zscaler CA bundle + all TLS env vars (one concern, one file)
│           ├── karabiner.nix     # services.karabiner-elements.enable
│           └── yabai.nix         # yabai + skhd (coupled, dormant — flip enable to activate)
├── home-manager/          # home-manager config (user-level)
│   ├── machines/          # Per-host home-manager entry points
│   │   ├── darwin-personal.nix
│   │   ├── darwin-pln.nix
│   │   ├── nixos.nix
│   │   ├── nixos-hl.nix
│   │   └── nixos-oracle.nix
│   └── modules/           # Shared home-manager modules
│       ├── core/          # Shell, prompt, git, editors, terminals, tmux, zellij
│       ├── darwin/core/   # Darwin-specific home-manager bits
│       ├── editors/       # helix, nvim
│       ├── terminals/     # kitty, wezterm
│       ├── tools/         # gh-dash, tuicr, atuin, pi
│       ├── linux/         # Linux-only (sway, gui) — unused on Darwin
│       └── window-managers/
└── packages/              # Custom package definitions (callPackage sources)
    ├── thaw/              # Thaw menu bar manager (consumed by modules/darwin/thaw.nix)
    ├── degoog/            # DeGoog search aggregator (bun2nix; consumed by modules/darwin/degoog.nix)
    ├── atuin-ai-server/   # Atuin AI bridge (Elixir + Gleam mix release)
    └── stackline/
```

## Architecture

### flake-parts

`flake.nix` is a four-line `mkFlake` wrapper. All flake inputs live
there (flake inputs are evaluated *before* `outputs` runs, so they
cannot be declared from inside flake-parts modules). Everything else is
split across `flake/`, `hosts/`, and `modules/`.

`flake/darwin-configurations.nix` declares the `flake.darwinConfigurations`
option with a proper `lazyAttrsOf raw` type. flake-parts ships a typed
`nixosConfigurations` option but not a `darwinConfigurations` one;
without this declaration, two host files setting
`flake.darwinConfigurations.<name>` collide on the freeform `unique`
type.

### Dendritic module layout

Each concern lives in its own module under `modules/darwin/`. Two
**aggregator** files pull feature modules together per profile:

- `modules/darwin/personal/default.nix`
- `modules/darwin/work/default.nix`

Host files (`hosts/*.nix`) are thin: they call `mkHost` with a
`profile` (an aggregator path), a `home` (home-manager machine path),
and a `hostConfig` attrset containing only per-host settings
(`stateVersion`, aerospace `on-window-detected` and
`workspace-to-monitor-force-assignment` lists).

`mkHost` (`modules/mk-darwin.nix`) wires the shared framework
modules (`overlays.nix`, `common.nix`), the profile, home-manager,
nixvim, and the per-host `hostConfig` into a `nix-darwin.lib.darwinSystem`
call. Window-manager and border-tool choices (`aerospace.nix`,
`jankyborders.nix`) live in the per-profile aggregators, so a future
host that doesn't want them simply omits the imports.

```mermaid
flowchart TD
    mkHost["mkHost<br/>modules/mk-darwin.nix"]

    mkHost --> overlays["overlays.nix"]
    mkHost --> common["common.nix"]
    mkHost --> home["home-manager machine"]
    mkHost --> hostConfig["hostConfig (per-host)"]
    mkHost --> personal["personal/default.nix"]
    mkHost --> work["work/default.nix"]

    personal --> P1["unfree-personal.nix"]
    personal --> P2["packages-personal.nix"]
    personal --> P3["llm.nix"]
    personal --> P4["tsshd.nix"]
    personal --> P5["devenv.nix"]
    personal --> P6["determinate.nix"]
    personal --> P7["homebrew-personal.nix"]
    personal --> P8["atuin-server.nix"]
    personal --> P9["atuin-ai-server.nix"]
    personal --> P10["tailscale-serve.nix"]

    work --> W1["unfree-work.nix"]
    work --> W2["packages-work.nix"]
    work --> W3["gc.nix"]
    work --> W4["zscaler.nix"]
    work --> W5["karabiner.nix"]
    work --> W6["yabai.nix"]
    work --> W7["homebrew-work.nix"]
    work --> W8["thaw.nix *"]
    work --> W9["devenv.nix"]
    work --> W10["atuin-ai-server.nix"]

    personal --> S1["dev-tools.nix"]
    work --> S1
    personal --> S2["touchid.nix"]
    work --> S2
    personal --> S3["homebrew-base.nix"]
    work --> S3
    personal --> S4["aerospace.nix"]
    work --> S4
    personal --> S5["jankyborders.nix"]
    work --> S5
    personal --> S6["trackpad.nix"]
    work --> S6

    classDef shared fill:#e8f5e9,stroke:#2e7d32;
    classDef always fill:#e3f2fd,stroke:#1565c0;
    class overlays,common always;
    class S1,S2,S3,S4,S5,S6 shared;
```

Blue nodes are wired into every host by `mkHost` itself. Green nodes
are imported by **both** aggregators (true sharing). `thaw.nix` (`*`)
is a reusable module but only the work aggregator imports it today,
with `programs.thaw.enable = true` set in `packages-work.nix`.

### Personal vs. work split

The split is by **concern**, not by host. Examples:

- `determinate.nix` — personal only (work uses system nix).
- `gc.nix` — work only (Determinate handles GC on personal hosts).
- `zscaler.nix` — work only (TLS interception trust bundle + env vars).
- `dev-tools.nix` — shared (`mole` + `gitu` on every host).
- `devenv.nix` — shared (imported by both aggregators).
- `touchid.nix`, `homebrew-base.nix` — shared.
- `thaw.nix` — shared module, but only the work aggregator sets
  `programs.thaw.enable = true`. Personal can opt in by adding the
  import + toggle.

### home-manager

Home-manager is wired in via `home-manager.darwinModules.home-manager`
in `mkHost`. The machine files (`home-manager/machines/*.nix`) set
`home-manager.useGlobalPkgs` / `useUserPackages` and declare
`home-manager.users.${username}` (username from `modules/data`). Shared home-manager config lives in
`home-manager/modules/core`, which branches on `local.core.work.enable`
and `local.core.zscaler.enable` (set per-machine) for things like git
identity, signing keys, and SSL cert paths.

## Common tasks

### Add a system package

- **Personal only:** add to `modules/darwin/packages-personal.nix`.
- **Work only:** add to `modules/darwin/packages-work.nix`.
- **Both hosts:** add to `modules/darwin/dev-tools.nix` (or another
  shared module), and ensure both aggregators import it.

If the package is unfree, also add its `lib.getName` to the matching
`unfree-personal.nix` / `unfree-work.nix` predicate(s). Packages pulled
from `pkgs.unstable.*` need to be whitelisted in the unstable-import
predicate (a separate nixpkgs evaluation — the stable
`allowUnfreePredicate` does not propagate to it).

### Add a Homebrew cask

Edit `homebrew-personal.nix` or `homebrew-work.nix`. Note
`homebrew.onActivation.cleanup = "zap"` (in `homebrew-base.nix`) means
casks not declared here are uninstalled on `darwin-rebuild switch`.

### Add a new host

1. Create `hosts/<name>.nix` modeled on `macmini.nix` / `work.nix`.
2. Add `./<name>.nix` to `hosts/default.nix`.
3. Add a `home-manager/machines/<name>.nix` and point `home =` at it.

That's it — `flake.nix` does not need editing (the host count is
discovered via `hosts/default.nix`).

### Edit the Frigate camera config

`hl` runs Frigate (see `modules/nixos/media.nix`) with its config bind-mounted
from a host-local file:

```
~/.config/nix-config/frigate.config.yaml
```

It sits next to `private.toml` because it is private rather than secret: the
camera list, motion masks and zone polygons describe the layout of the house,
so they are not committed. Everything repository-worthy (the Podman container,
go2rtc streams, RTSP credentials) lives in Nix and in sops.

To change cameras or zones you can either edit that file on `hl` and run
`systemctl restart podman-frigate`, or use Frigate's UI config editor — the
mount is writable and the UI writes straight back to this file. Notes:

- On a host migrating from the old channel-based config, move the file once
  (as the service user, before the first rebuild):

  ```sh
  install -d ~/.config/nix-config
  install -m 0644 ~/.config/frigate/config.yaml \
    ~/.config/nix-config/frigate.config.yaml
  ```

  The old copy is then shadowed and unused. Delete it once the new file is in
  place if it causes confusion. On a fresh host there is nothing to migrate:
  write the file directly, or copy it from another Frigate host you control.
- Nothing audits changes to the file: it is outside git and not in sops. If you
  want a history, treat it like a secret (see "Server secrets (sops-nix)").
- Bind sources that get replaced by an editor (write-and-rename) detach from the
  running container, so a restart is still the reliable way to apply edits.
- `users.users.<name>.home` (derived from `username` in `private.toml`) is
  what builds the path, so there is no `/home/<name>` literal in the repo.
- If the file is missing, `podman-frigate` refuses to start with an explicit
  message rather than letting podman create a directory in its place. This is
  also what a fresh host does until the operator writes the file.
- MQTT: the broker requires a password. Set `mqtt: user: frigate` and
  `password: "{FRIGATE_MQTT_PASSWORD}"` in the config. An anonymous MQTT block
  will be refused. See "MQTT clients" under "Server secrets".

### Add a new feature module

1. Create `modules/darwin/<feature>.nix` (or `modules/darwin/<profile>/<feature>.nix`
   for profile-specific).
2. Add it to the relevant aggregator's `imports` list
   (`personal/default.nix` and/or `work/default.nix`).

### Update flake inputs

```sh
nix flake update              # all inputs
nix flake update nixpkgs      # one input
nix flake update --flake .    # from outside the directory
```

`nix-darwin`, `home-manager`, and `mole-nix` all
`follows = "nixpkgs"`, so updating `nixpkgs` moves them in lockstep. `nixvim`
pins its own nixpkgs (`nixos-26.05`), while `maki-nix`, `tiny-harness-nix`, and
`herdr-nix` deliberately follow `nixpkgs-unstable` (they build against a
separate nixpkgs evaluation). `flake-parts` does **not** have a `nixpkgs` input
(it uses `nixpkgs-lib`).

[flake-parts]: https://github.com/hercules-ci/flake-parts
[Determinate Systems]: https://determinate.systems/
[nix-darwin]: https://github.com/LnL7/nix-darwin
