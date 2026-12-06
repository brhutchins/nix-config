{ inputs, lib, pkgs, ... }: {
  nixpkgs.overlays = [
    (self: super: {
      unstable = import inputs.nixpkgs-unstable {
        localSystem = super.stdenv.hostPlatform.system;
        config.allowUnfreePredicate = pkg: builtins.elem (lib.getName pkg) [
          "claude-code"
          "cursor-cli"
        ];
        overlays = import ./unstable-overlays.nix;
      };
    })
  ];

  nixpkgs.config.allowUnfreePredicate = let
    # nixvim 26.11 maps `lsp.servers.copilot` to this package.
    whitelist = [ "copilot-language-server" ] ++ map lib.getName [
      pkgs.claude-code
      pkgs.code-cursor
      pkgs.vimPlugins.vim-choosewin
      pkgs.vimPlugins.blink-cmp-spell
    ];
  in
    pkg: builtins.elem (lib.getName pkg) whitelist;
}
