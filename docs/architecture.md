# Architecture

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

## flake-parts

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

## Dendritic module layout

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

## Personal vs. work split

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

## home-manager

Home-manager is wired in via `home-manager.darwinModules.home-manager`
in `mkHost`. The machine files (`home-manager/machines/*.nix`) set
`home-manager.useGlobalPkgs` / `useUserPackages` and declare
`home-manager.users.${username}` (username from `modules/data`). Shared home-manager config lives in
`home-manager/modules/core`, which branches on `local.core.work.enable`
and `local.core.zscaler.enable` (set per-machine) for things like git
identity, signing keys, and SSL cert paths.

[flake-parts]: https://github.com/hercules-ci/flake-parts
