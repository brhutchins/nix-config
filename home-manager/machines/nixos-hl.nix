{ username, ... }: {
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;
  home-manager.backupFileExtension = "bak";

  home-manager.users.${username} = { config, osConfig, pkgs, ... }: {
    # Let Home Manager install and manage itself.
    programs.home-manager.enable = true;

    # Home Manager needs a bit of information about you and the
    # paths it should manage.
    home.username = username;
    # Same source as media.nix: the NixOS user's declared home.
    home.homeDirectory = osConfig.users.users.${username}.home;

    # Headless server variant of machines/nixos.nix: only the core module set,
    # no GUI packages and no sway window manager.
    imports = [ ../modules/core ];
    local = {
      core.gui.enable = false;
      # No gpg secret key on this headless host: sign with the SSH key it
      # already uses for `git+ssh` (nix-secrets input) instead.
      core.git.signing = "ssh";

      tools.atuin.enable = true;
      tools.pi = {
        enable = true;
        # Same search instances as the Macs. Both are served by the Mac Mini
        # over Tailscale Serve, so hl reaches them via the tailnet.
        searxngUrl = "https://macmini.tail09722.ts.net/searxng";
        degoogUrl = "https://macmini.tail09722.ts.net/degoog";
        sandbox = {
          enable = true;
          # Read-only GitHub API via a fine-grained PAT kept in a local file.
          # A headless server has no Secret Service (nono's Linux keystore), so
          # the credential routes read `file://` refs from this directory
          # instead. The files are created by hand (see
          # docs/server/secrets.md, "Pi coding agent credentials") and are
          # deliberately not managed by Nix/sops: nono reads them at
          # runtime, supervisor-side, so nothing about them is
          # needed at build time and no ciphertext needs to live in git.
          githubRead = true;
          credentialDir = config.home.homeDirectory + "/.config/nono/secrets";
        };
      };
    };

    # Packages to install
    home.packages = with pkgs; [
    ];

    home.sessionPath = [
      "$HOME/.emacs.d/bin"
    ];

    # This value determines the Home Manager release that your
    # configuration is compatible with. This helps avoid breakage
    # when a new Home Manager release introduces backwards
    # incompatible changes.
    #
    # You can update Home Manager without changing this value. See
    # the Home Manager release notes for a list of state version
    # changes in each release.
    home.stateVersion = "23.05";
  };
}
