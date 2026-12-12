# Server secrets (sops-nix)

Service credentials on `hl` are managed with [sops-nix] Encrypted secrets live
in the **private** `brhutchins/nix-secrets` repo, wired in as the `nix-secrets`
flake input (`git+ssh`, so any machine that builds `hl` needs read access; a
read-only GitHub deploy key is enough). Plaintext exists only at activation
time under `/run/secrets` (tmpfs, root-owned).

Secrets are added and rotated **in nix-secrets, and not in this repo** — its
README covers the key ceremony (host key on the server, admin key on a machine
you trust), filling and encrypting values, and rotating users.

## MQTT clients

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

## Pi coding agent credentials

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
