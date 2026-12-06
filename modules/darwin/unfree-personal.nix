{ inputs, lib, ... }: {
  nixpkgs.overlays = [
    (self: super: {
      unstable = import inputs.nixpkgs-unstable {
        localSystem = super.stdenv.hostPlatform.system;
        config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [
          "lmstudio"
        ];
        overlays = import ./unstable-overlays.nix;
      };
    })
    (self: super: {
      direnv = super.unstable.direnv;
    })
  ];

  nixpkgs.config.allowUnfreePredicate = pkg:
    builtins.elem (lib.getName pkg) [
      # nixvim 26.11 maps `lsp.servers.copilot` to this package.
      "copilot-language-server"
      "lmstudio"
      "raycast"
      "vim-choosewin"
      "blink-cmp-spell"
    ];
}
