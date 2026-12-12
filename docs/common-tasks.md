# Common tasks

## Add a system package

- **Personal only:** add to `modules/darwin/packages-personal.nix`.
- **Work only:** add to `modules/darwin/packages-work.nix`.
- **Both hosts:** add to `modules/darwin/dev-tools.nix` (or another
  shared module), and ensure both aggregators import it.

If the package is unfree, also add its `lib.getName` to the matching
`unfree-personal.nix` / `unfree-work.nix` predicate(s). Packages pulled
from `pkgs.unstable.*` need to be whitelisted in the unstable-import
predicate (a separate nixpkgs evaluation — the stable
`allowUnfreePredicate` does not propagate to it).

## Add a Homebrew cask

Edit `homebrew-personal.nix` or `homebrew-work.nix`. Note
`homebrew.onActivation.cleanup = "zap"` (in `homebrew-base.nix`) means
casks not declared here are uninstalled on `darwin-rebuild switch`.

## Add a new host

1. Create `hosts/<name>.nix` modeled on `macmini.nix` / `work.nix`.
2. Add `./<name>.nix` to `hosts/default.nix`.
3. Add a `home-manager/machines/<name>.nix` and point `home =` at it.

That's it — `flake.nix` does not need editing (the host count is
discovered via `hosts/default.nix`).

## Edit the Frigate camera config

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
  want a history, treat it like a secret (see
  [Server secrets](server/secrets.md)).
- Bind sources that get replaced by an editor (write-and-rename) detach from the
  running container, so a restart is still the reliable way to apply edits.
- `users.users.<name>.home` (derived from `username` in `private.toml`) is
  what builds the path, so there is no `/home/<name>` literal in the repo.
- If the file is missing, `podman-frigate` refuses to start with an explicit
  message rather than letting podman create a directory in its place. This is
  also what a fresh host does until the operator writes the file.
- MQTT: the broker requires a password. Set `mqtt: user: frigate` and
  `password: "{FRIGATE_MQTT_PASSWORD}"` in the config. An anonymous MQTT block
  will be refused. See "[MQTT clients](server/secrets.md#mqtt-clients)".

## Add a new feature module

1. Create `modules/darwin/<feature>.nix` (or `modules/darwin/<profile>/<feature>.nix`
   for profile-specific).
2. Add it to the relevant aggregator's `imports` list
   (`personal/default.nix` and/or `work/default.nix`).

## Update flake inputs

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
