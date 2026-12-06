{
  description = "Multi-host flake (macOS via nix-darwin, NixOS servers)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs";
    nix-darwin.url = "github:nix-darwin/nix-darwin/nix-darwin-26.11";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";
    home-manager = {
      url = "github:nix-community/home-manager/release-26.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Server credentials (hl): age-encrypted YAML in the *private*
    # brhutchins/nix-secrets repo (this repo is public, so no ciphertext lives
    # here), decrypted at activation time into /run/secrets. Follows nixpkgs so
    # it never pulls a second nixpkgs into the lock file.
    sops-nix = {
      # Pinned by rev: flake.lock generation from the sandbox cannot resolve
      # branch HEADs (api.github.com is blocked); retag freely later.
      url = "github:Mic92/sops-nix/60182817ee048ac94b4c68ea76d5ef2e8aac730d";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # The encrypted secrets themselves, consumed by modules/nixos/sops.nix as
    # the defaultSopsFile. Private repo: git+ssh, so every machine that builds
    # hl (and every `nix flake lock`) needs a GitHub key with read access —
    # a read-only deploy key is enough. Source only, no flake outputs.
    nix-secrets = {
      url = "git+ssh://git@github.com/brhutchins/nix-secrets.git";
      flake = false;
    };
    nixvim = {
      url = "github:nix-community/nixvim/nixos-26.11";
    };
    mole-nix = {
      url = "github:brhutchins/mole-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    maki-nix = {
      url = "github:tontinton/maki/";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    tiny-harness-nix = {
      url = "github:PTFOPlayer/TinyHarness/";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/3";
    flake-parts.url = "github:hercules-ci/flake-parts";
    bun2nix = {
      url = "github:nix-community/bun2nix";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # Source only: DeGoog's own flake outputs are Linux-only (its checks/apps
    # are a NixOS VM test), but the Bun app builds and runs natively on
    # aarch64-darwin via packages/degoog.
    degoog = {
      url = "github:degoog-org/degoog/1.0.0";
      flake = false;
    };
    herdr-nix = {
      url = "github:ogulcancelik/herdr";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };
    # Prebuilt nix-index database (and the `nix-locate` wrapper that uses it),
    # so `nix-locate` works without building an index locally. Consumed by
    # pi-nixify's `nix` tool (`provides` action).
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    pi-nix = {
      url = "github:earendil-works/pi/stable";
    };
    pi-vim = {
      url = "github:brhutchins/pi-vim";
      flake = false;
    };
    pi-research-mode = {
      url = "github:brhutchins/pi-research-mode";
      flake = false;
    };
    pi-nixify = {
      url = "github:brhutchins/pi-nixify";
      flake = false;
    };
    # Source only: the nono Pi package (sandbox-diagnostics extension + skill).
    # Pinned to the pi-v0.2.2 tag that matches nono's registry pack; the pack's
    # profile is reimplemented in home-manager/modules/tools/pi instead of being
    # pulled into a mutable $NONO_CONFIG at activation time.
    nono-packs = {
      url = "github:nolabs-ai/nono-packs/pi-v0.2.2";
      flake = false;
    };
    plannotator-tui = {
      url = "github:plannotator/plannotator-tui/v0.9.4";
      flake = false;
    };
    herdr-annotate = {
      url = "github:plannotator/herdr-annotate/cbba4732229191347ff5128e3da71f64474a6a49";
      flake = false;
    };
  };

  outputs = inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [
        ./flake/darwin-configurations.nix
        ./flake/inputs.nix
        ./flake/packages.nix
        ./flake/per-system.nix
        ./hosts/default.nix
      ];
    };
}
