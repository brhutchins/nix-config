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

## Documentation

| Document | Contents |
| -------- | -------- |
| [Architecture](docs/architecture.md) | Directory layout, flake-parts wiring, dendritic modules, personal/work split, home-manager |
| [Common tasks](docs/common-tasks.md) | Adding packages, casks, hosts and modules; editing the Frigate camera config; updating flake inputs |
| [Server secrets](docs/server/secrets.md) | sops-nix on `hl`, MQTT client accounts and rotation, Pi credentials on `hl` |
| [Tailnet access](docs/server/tailnet.md) | Tailnet-only Serve URLs, Frigate TLS, exit node / subnet router |
| [EV charging (evcc)](docs/server/evcc.md) | Enabling evcc, UI-kept devices, Home Assistant charger integration |
| [Meter readings](docs/server/meter.md) | Daily P1 register snapshots to a CSV evidence log, plus a dropout alert |
| [Runsten (EV logbook)](docs/server/runsten.md) | Enabling Runsten, account/instance setup, backup and rebuild |
| [Atuin sync + AI](docs/atuin.md) | Per-host Atuin endpoints and AI bridge keys in `private.toml` |
| [Web search](docs/web-search.md) | Self-hosted SearXNG + DeGoog backends for ketch |
| [Sandboxed Pi (nono)](docs/pi-sandbox.md) | nono grants, phantom credentials, read-only GitHub access, OAuth caveats |

[flake-parts]: https://github.com/hercules-ci/flake-parts
[Determinate Systems]: https://determinate.systems/
[nix-darwin]: https://github.com/LnL7/nix-darwin
