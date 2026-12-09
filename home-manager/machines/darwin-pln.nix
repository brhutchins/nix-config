{ username, ... }: {
  home-manager.useGlobalPkgs = true;
  home-manager.useUserPackages = true;

  home-manager.users.${username} = { pkgs, ... }: {
    home = {
      stateVersion = "23.05";
      packages = with pkgs; [
        unstable.colima
        docker_29
        docker-buildx
        pgcli
        zed-editor
      ];
    };

    imports = [ ../modules/core ];
    local = {
      core.gui.enable = true;
      core.zscaler.enable = true;
      core.work.enable = true;
      editors.nvim.copilot.enable = true;
      tools.atuin = {
        enable = true;
        sync = false;
      };
      tools.pi = {
        enable = true;
        searxngUrl = "http://127.0.0.1:9443";
        # DeGoog is disabled on PLN; leave degoogUrl unset so ketch's
        # `auto` backend does not probe a dead instance.
        sandbox = {
          enable = true;
          # Work uses Copilot/OpenAI/Anthropic instead of the personal
          # providers; store each key in the `nono` keychain as
          # COPILOT_GITHUB_TOKEN / OPENAI_API_KEY / ANTHROPIC_API_KEY.
          credentials = [ "copilot" "openai" "anthropic" ];
          # Work hosts grant the work repos directory on top of the launch
          # cwd (the wrapper passes --allow-cwd; workdir is read-write).
          allowPaths = [ "$HOME/Hubs" ];
        };
      };
    };
  };
}
