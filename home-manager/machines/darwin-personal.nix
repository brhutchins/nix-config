{ username, ... }: {
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;
  home-manager.backupFileExtension = "bak";

  home-manager.users.${username} = { pkgs, ... }: {
    home = {
      stateVersion = "23.05";
      packages = with pkgs; [
        unstable.colima
        docker_29
      ];
    };

    imports = [ ../modules/core ];
    local = {
      core.gui.enable = true;
      editors.emacs.enable = true;
      tools.atuin.enable = true;
      tools.pi = {
        enable = true;
        searxngUrl = "https://macmini.tail09722.ts.net/searxng";
        degoogUrl = "https://macmini.tail09722.ts.net/degoog";
        # Kernel-enforced sandbox for the agent process. Personal hosts get
        # cwd only; PLN (work) adds ~/Hubs — see darwin-pln.nix.
        sandbox = {
          enable = true;
          # Read-only GitHub API via a fine-grained PAT stored as GH_TOKEN in
          # the `nono` keychain: gh can read PRs/issues, no push.
          githubRead = true;
          # oMLX serves on :8000. Loopback egress is denied by Seatbelt unless
          # granted; see openPorts in tools/pi/default.nix.
          openPorts = [ 8000 ];
        };
      };
    };
  };
}

