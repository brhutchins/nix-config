let
  # Private values loaded from TOML at eval time (requires --impure).
  # File lives outside the repo (in ~/.config/nix-config/) so it's
  # never part of the flake source.
  #
  # Locating it is harder than `$HOME/.config/...` because `darwin-rebuild
  # switch|activate` now refuses to run without root and, once elevated,
  # rewrites HOME to root's home itself:
  #
  #   if [[ $(id -u) -eq 0 ]]; then HOME=~root; fi
  #
  # That is inside the darwin-rebuild script, so `sudo --preserve-env=HOME`
  # cannot defeat it and `builtins.getEnv "HOME"` resolves to
  # /private/var/root. Resolve the *invoking* user's home instead: sudo always
  # exports SUDO_USER, which survives the HOME reset. Try the conventional
  # macOS and NixOS layouts. NIX_CONFIG_PRIVATE overrides everything (also
  # handy for testing and for homes outside /Users or /home).
  env = builtins.getEnv;
  invokingUser = env "SUDO_USER";
  privateCandidates =
    (if env "NIX_CONFIG_PRIVATE" == "" then [ ] else [ (env "NIX_CONFIG_PRIVATE") ])
    ++ (if invokingUser == "" then [ ] else [
      "/Users/${invokingUser}/.config/nix-config/private.toml"
      "/home/${invokingUser}/.config/nix-config/private.toml"
    ])
    ++ [ "${env "HOME"}/.config/nix-config/private.toml" ];
  # First existing candidate wins. Deliberately not `builtins.filter`:
  # that stats every candidate, so one unreadable directory (e.g. a
  # non-existent /home under a sandbox) would abort even after a hit.
  firstExisting = candidates:
    if candidates == [ ] then null
    else if builtins.pathExists (builtins.head candidates)
    then builtins.head candidates
    else firstExisting (builtins.tail candidates);
  privateFile = firstExisting privateCandidates;
  private =
    if privateFile != null
    then fromTOML (builtins.readFile privateFile)
    else throw ''
      Private config not found. Looked for:
        ${builtins.concatStringsSep "\n  " privateCandidates}

      If you run `sudo darwin-rebuild`, the file must live in the invoking
      user's home (e.g. /Users/barnaby/.config/nix-config/private.toml);
      darwin-rebuild resets HOME to root's home once it is root, so $HOME is
      not consulted first. Set NIX_CONFIG_PRIVATE=/abs/path/private.toml to
      point at another location.

      Copy the template to get started:
        mkdir -p ~/.config/nix-config
        cp ${toString ./private.toml.example} ~/.config/nix-config/private.toml

      Then run with --impure:
        sudo darwin-rebuild switch --flake .#HOST --impure
    '';

  # Safely drill into the private attrset using or-default at each level.
  git        = private.git or {};
  userName   = git.userName or {};
  signingKey = git.signingKey or {};
  email      = private.email or {};
  atuin       = private.atuin or {};
  atuinSync   = atuin.sync or {};
  atuinAi     = atuin.ai or {};
  atuinAiClient = atuinAi.client or {};
  atuinAiServer = atuinAi.server or {};
in {

  username = private.username or "user";

  email = {
    personal = email.personal or "personal@example.com";
    work = email.work or "work@example.com";
  };

  git = {
    userName = {
      personal = userName.personal or "personal-username";
      work = userName.work or "work-username";
    };
    signingKey = {
      # Just the key name (e.g. "id_ed25519"), no path or .pub suffix.
      personal = signingKey.personal or "id_ed25519";
      work = signingKey.work or "id_ed25519_work";
    };
  };

  # Atuin, split by concern:
  #   sync.*        — this host's CLI sync target
  #   ai.client.*   — this host's CLI: the AI bridge it calls and the token it presents
  #   ai.server.*   — the AI bridge hosted here: advertised models, the token it
  #                   requires from clients, and the token it sends upstream
  # Missing keys stay null (absent, not "") so gated modules can detect
  # "not configured" rather than deploying a broken value.
  atuin = {
    sync = {
      address = atuinSync.address or null;
    };
    ai = {
      client = {
        endpoint = atuinAiClient.endpoint or null;
        key = atuinAiClient.key or null;
      };
      server = {
        models = atuinAiServer.models or [];
        upstream = atuinAiServer.upstream or "http://localhost:8001/v1";
        key = atuinAiServer.key or null;
        inferenceKey = atuinAiServer.inferenceKey or null;
      };
    };
  };
}
