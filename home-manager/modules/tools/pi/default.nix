{ config, lib, pkgs, inputs, ... }:

let
  cfg = config.local.tools.pi;
  c = config.local.theme."rose-pine-slate".colors;

  # Point ketch (the agentic search CLI behind Pi's MCP tools) at the local
  # search instances. Applied to both the MCP server and the shell so the CLI
  # and the agent agree. KETCH_BACKEND is only exported when a self-hosted
  # instance is actually configured — `auto` then prefers it, and the export
  # overrides ketch's on-disk backend (which may say e.g. `tavily`). Hosts with
  # no search URLs keep whatever backend ketch has on disk.
  ketchEnv =
    (lib.optionalAttrs (cfg.searxngUrl != null) {
      KETCH_SEARXNG_URL = cfg.searxngUrl;
    })
    // (lib.optionalAttrs (cfg.degoogUrl != null) {
      KETCH_DEGOOG_URL = cfg.degoogUrl;
    })
    // (lib.optionalAttrs (cfg.searxngUrl != null || cfg.degoogUrl != null) {
      KETCH_BACKEND = cfg.searchBackend;
    });

  # rose-pine-slate theme, generated from the shared palette so it stays in sync
  # with the rest of the setup. Pi loads user themes from
  # ~/.pi/agent/themes/<name>.json and hot-reloads them on /reload.
  piTheme = {
    "$schema" = "https://raw.githubusercontent.com/earendil-works/pi/main/packages/coding-agent/src/modes/interactive/theme/theme-schema.json";
    name = "rose-pine-slate";
    appearance = "dark";
    vars = {
      inherit (c)
        base surface overlay text muted subtle iris pine foam rose gold love;
      # Accent tints blended onto base for panel backgrounds.
      pineBg = "#1d2f3a";
      irisBg = "#423b4f";
      loveBg = "#4b2e3a";
      goldBg = "#4e4233";
    };
    colors = {
      accent = "iris";
      border = "overlay";
      borderAccent = "iris";
      borderMuted = "muted";
      success = "foam";
      error = "love";
      warning = "gold";
      muted = "subtle";
      dim = "muted";
      text = "text";
      thinkingText = "subtle";
      selectedBg = "overlay";
      scrollbarTrack = "overlay";
      scrollbarThumb = "subtle";
      searchMatchBg = "goldBg";
      searchMatchText = "text";
      userMessageBg = "surface";
      userMessageText = "text";
      customMessageBg = "irisBg";
      customMessageText = "subtle";
      customMessageLabel = "iris";
      toolPendingBg = "surface";
      toolSuccessBg = "pineBg";
      toolErrorBg = "loveBg";
      toolTitle = "text";
      toolOutput = "subtle";
      mdHeading = "gold";
      mdLink = "pine";
      mdLinkUrl = "subtle";
      mdCode = "rose";
      mdCodeBlock = "foam";
      mdCodeBlockBorder = "muted";
      mdQuote = "subtle";
      mdQuoteBorder = "muted";
      mdHr = "muted";
      mdListBullet = "iris";
      toolDiffAdded = "foam";
      toolDiffRemoved = "love";
      toolDiffContext = "subtle";
      syntaxComment = "muted";
      syntaxKeyword = "pine";
      syntaxFunction = "gold";
      syntaxVariable = "foam";
      syntaxString = "rose";
      syntaxNumber = "foam";
      syntaxType = "iris";
      syntaxOperator = "subtle";
      syntaxPunctuation = "subtle";
      thinkingOff = "muted";
      thinkingMinimal = "pine";
      thinkingLow = "foam";
      thinkingMedium = "iris";
      thinkingHigh = "rose";
      thinkingXhigh = "love";
      thinkingMax = "gold";
      bashMode = "foam";
    };
    export = {
      pageBg = "base";
      cardBg = "surface";
      infoBg = "goldBg";
    };
  };

  piPkg = inputs.pi-nix.packages.${pkgs.stdenv.hostPlatform.system}.pi;
  nonoPkg = pkgs.unstable.nono;

  # Credential routes normally resolve from the system keystore (macOS Keychain
  # / Linux Secret Service) under the service name "nono". Headless Linux hosts
  # have no Secret Service, so `sandbox.credentialDir` points them at one file
  # per account instead (e.g. sops-nix's `/run/secrets/pi`). nono accepts
  # `file://` URIs in `credential_key` and reads them supervisor-side, outside
  # the sandbox, so the agent still only sees the phantom token.
  credRef =
    account:
    if cfg.sandbox.credentialDir == null then
      account
    else
      "file://${cfg.sandbox.credentialDir}/${account}";

  # Named phantom-credential routes for `custom_credentials`. Each route
  # defines the HTTPS upstream nono's L7 proxy matches, the credential
  # account (keychain service `nono`, or a `credentialDir` file via credRef),
  # and how the real credential is presented upstream. Hosts pick a subset
  # via `sandbox.credentials`; the nono-auth extension and the pi-auth skill
  # derive their provider mapping from the enabled routes, so nothing else
  # needs to know which providers a host uses.
  credentialRoutes = {
    opencode_go = {
      upstream = "https://opencode.ai/zen/go/v1";
      account = "OPENCODE_API_KEY";
      inject_header = "Authorization";
      credential_format = "Bearer {}";
    };
    neuralwatt = {
      upstream = "https://api.neuralwatt.com/v1";
      account = "NEURALWATT_API_KEY";
      inject_header = "Authorization";
      credential_format = "Bearer {}";
    };
    deepseek = {
      upstream = "https://api.deepseek.com";
      account = "DEEPSEEK_API_KEY";
      inject_header = "Authorization";
      credential_format = "Bearer {}";
    };
    # Read-only GitHub API for gh; selected by `sandbox.githubRead`.
    github_api = {
      upstream = "https://api.github.com";
      account = "GH_TOKEN";
      inject_header = "Authorization";
      credential_format = "Bearer {}";
    };
    # Anthropic API key, presented raw in `x-api-key` (the Anthropic SDK's
    # header); a bare `"{}"` credential_format passes nono's placeholder
    # validation.
    anthropic = {
      upstream = "https://api.anthropic.com";
      account = "ANTHROPIC_API_KEY";
      inject_header = "x-api-key";
      credential_format = "{}";
    };
    # OpenAI API key. Pi's base URL is https://api.openai.com/v1; the route
    # matches on the host prefix.
    openai = {
      upstream = "https://api.openai.com";
      account = "OPENAI_API_KEY";
      inject_header = "Authorization";
      credential_format = "Bearer {}";
    };
    # GitHub Copilot via COPILOT_GITHUB_TOKEN (PAT). Pi sends
    # `Authorization: Bearer` for every Copilot model type, including the
    # anthropic-messages ones. This only covers the PAT path: a `/login`
    # OAuth credential refreshes and lives in auth.json, which a static
    # route cannot phantom-wrap (the route then simply sits unused).
    copilot = {
      upstream = "https://api.individual.githubcopilot.com";
      account = "COPILOT_GITHUB_TOKEN";
      inject_header = "Authorization";
      credential_format = "Bearer {}";
    };
  };

  enabledCredentialRoutes =
    cfg.sandbox.credentials ++ lib.optional cfg.sandbox.githubRead "github_api";

  credentialRoute =
    name:
    let
      r = credentialRoutes.${name};
    in
    {
      inherit (r) upstream inject_header credential_format;
      credential_key = credRef r.account;
      env_var = r.account;
    };

  # Generated to ~/.config/nono/profiles/pi.json. Extends nono's built-in
  # `default` (which already denies keychains, ~/.ssh, cloud creds, ...) with
  # what Pi needs on this machine. ad-hoc grants live in the user-owned
  # pi-local.json overlay, created by activation; see the wrapper below.
  nonoProfile = {
    extends = "default";
    meta = {
      name = "pi";
      version = "1.0.0";
      description = "Pi coding agent sandbox managed by nix-config";
    };
    groups.include = [
      "node_runtime"
      "rust_runtime"
      "python_runtime"
      "nix_runtime"
      "git_config"
      "unlink_protection"
      {
        name = "user_caches_macos";
        when = "macos";
      }
      {
        name = "user_caches_linux";
        when = "linux";
      }
      {
        name = "linux_sysfs_read";
        when = "linux";
      }
    ];
    security = {
      signal_mode = "isolated";
      capability_elevation = false;
    };
    filesystem = {
      allow = [
        "$HOME/.pi"
        # Plannotator's data dir (config, drafts, plan history/archive). Its Pi
        # extension's review server writes here on every session, so without
        # the grant plan review fails mid-session.
        "$HOME/.plannotator"
        "$NONO_CONFIG/profile-drafts"
      ] ++ cfg.sandbox.allowPaths;
      read = [
        "$HOME/.config/nix"
        # ketch (the search MCP server) keeps its backend config here; the
        # sandboxed server reads it on startup. Harmless when absent.
        "$HOME/Library/Application Support/ketch"
        "$HOME/.config/ketch"
        "$NONO_CONFIG/profiles"
      ] ++ cfg.sandbox.readPaths;
      # Pi state lives under ~/.pi; don't prompt to save grants for its own
      # files (npm packages, sessions, ...).
      suppress_save_prompt = [ "$HOME/.pi" ];
    };
    # The `nix_runtime` group only grants read access to the store and profiles.
    # Anything that talks to the system Nix daemon (`nix build`, `nix shell`,
    # `nix run`, flake fetches, ...) also needs connect(2) on its AF_UNIX
    # socket. `unix_socket` grants exactly that (connect-only, implies read),
    # rather than read+write on the socket or its whole directory. The macOS
    # path is the canonical target of /nix/var/nix/daemon-socket/socket.
    # (`nono profile show` omits unix_socket grants; `nono run --dry-run` lists
    # them, and `nono why --path ... --op read` sees the implied read grant.)
    platform_overrides = {
      macos.filesystem.unix_socket = [ "/private/var/run/nix-daemon.socket" ];
      linux.filesystem.unix_socket = [ "/nix/var/nix/daemon-socket/socket" ];
    };
    workdir.access = "readwrite";
    # Secrets loaded from the login keychain (service `nono`, account = the key
    # on the left) and handed to the sandboxed process as plain environment
    # variables. Only entries listed here exist in the sandbox env; Pi's
    # `~/.pi/agent/auth.json` entry for the same provider prefers `printenv` and
    # falls back to `security` outside the sandbox. This route exists because a
    # phantom credential cannot cover oMLX: `custom_credentials.upstream` must
    # be HTTPS, and oMLX serves plain HTTP on loopback. The value is readable by
    # the agent, so restrict this to keys that guard loopback-only services.
    #
    # macOS only: oMLX is a Mac-local server, and `env_credentials` accepts only
    # bare keystore accounts / op://, apple-password:// and env:// references
    # (no `file://`), so there is nothing to point at on a Linux host.
    env_credentials = lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
      OMLX_API_KEY = "OMLX_API_KEY";
    };
    # Plannotator's review server binds a localhost port, and nono blocks
    # `listen()` unless the port is granted. Pin the session to a small granted
    # range instead of the default random ephemeral port (which could only be
    # granted by opening the whole range); Plannotator walks the range when a
    # port is busy, so concurrent sandboxed sessions still work. Outside the
    # sandbox the variable is unset, so those sessions keep random ports.
    #
    # `GH_CONFIG_DIR` (when githubRead is on) keeps gh away from the real
    # ~/.config/gh, which may hold a token or a broader host config.
    environment.set_vars = {
      PLANNOTATOR_PORT = "19432-19441";
    } // lib.optionalAttrs cfg.sandbox.githubRead {
      GH_CONFIG_DIR = "$HOME/.pi/agent/gh";
    };
    open_urls = {
      allow_origins = [
        "https://auth.openai.com"
        "https://claude.ai"
        "https://github.com"
      ];
      allow_localhost = true;
    };
    allow_launch_services = true;
    # Phantom-credential routes: the sandboxed process only ever sees a
    # per-session token. nono's L7 proxy validates it and injects the real key
    # (read from the `nono` keychain service) for requests to the route's
    # upstream. Pi honours HTTPS_PROXY + NODE_EXTRA_CA_CERTS, so no base-URL
    # rewriting is needed.
    network = {
      block = false;
      listen_port_range = [ [ 19432 19441 ] ];
      # Local inference servers (oMLX, llama.cpp, vLLM) are reached with a
      # plain outbound connect to a loopback port. `listen_port_range` above
      # only grants bind, so without this Seatbelt fails the connect with
      # EPERM and Pi reports "Connection error". `open_port` grants
      # connect+bind on macOS (== `nono run --open-port`); `connect_port` is
      # Linux-only because Seatbelt cannot filter outbound by TCP port alone.
      open_port = cfg.sandbox.openPorts;
      credentials = enabledCredentialRoutes;
      custom_credentials = lib.genAttrs enabledCredentialRoutes credentialRoute;
    };
    rollback = {
      exclude_patterns = [
        "node_modules"
        ".next"
        "__pycache__"
        "target"
        ".pi"
        ".direnv"
      ];
      exclude_globs = [ "*.tmp.[0-9]*.[0-9]*" ];
    };
  };

  # Replaces the `pi` binary on PATH on sandboxed hosts. The real pi-nix binary
  # stays a store path referenced here (not installed directly) so there is one
  # unambiguous `pi` command.
  piSandboxWrapper = pkgs.writeShellScriptBin "pi" ''
    real_pi=${lib.escapeShellArg "${piPkg}/bin/pi"}

    # Already inside nono, or explicitly opted out: run Pi directly. The
    # NONO_CAP_FILE check also prevents nested wrapping when `pi` is invoked
    # from a sandboxed session.
    if [ -n "''${NONO_CAP_FILE:-}" ] || [ "''${PI_NO_SANDBOX:-0}" = 1 ]; then
      exec "$real_pi" "$@"
    fi

    profile=pi
    # pi-local is user-owned (seeded on activation, never overwritten) and
    # extends the Nix-managed `pi` profile with ad-hoc grants accepted from
    # nono's save prompt or added by hand.
    if [ -f "''${HOME}/.config/nono/profiles/pi-local.json" ]; then
      profile=pi-local
    fi

    exec ${nonoPkg}/bin/nono run --allow-cwd ${lib.optionalString cfg.sandbox.rollback "--rollback"} \
      --profile "$profile" -- "$real_pi" "$@"
  '';

in
{
  options.local.tools.pi = {
    enable = lib.mkEnableOption "Pi coding agent config (extensions, theme, Plannotator)";

    searxngUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        When set, point ketch at a SearXNG instance via KETCH_SEARXNG_URL for
        both the Pi MCP server and the ketch CLI.
      '';
    };

    degoogUrl = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        When set, point ketch at a DeGoog instance via KETCH_DEGOOG_URL for
        both the Pi MCP server and the ketch CLI.
      '';
    };

    searchBackend = lib.mkOption {
      type = lib.types.enum [ "auto" "searxng" "degoog" ];
      default = "auto";
      description = ''
        KETCH_BACKEND. `auto` prefers the configured self-hosted instances.
      '';
    };

    sandbox = {
      enable = lib.mkEnableOption ''
        running Pi under nono (Seatbelt on macOS, Landlock on Linux). Installs
        nono, replaces the `pi` binary with a sandboxing wrapper, and manages
        the nono profile, phantom-credential routes and the nono Pi extension.
      '';

      readPaths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "$HOME/other-repo" ];
        description = ''
          Extra directories (or `$HOME/...` paths) granted read-only access to
          the sandboxed Pi process everywhere. Per-session, one-off grants are
          better done with `nono run --profile pi-local --read <dir> -- pi`.
        '';
      };

      allowPaths = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = [ ];
        example = [ "$HOME/scratch" ];
        description = ''
          Extra directories granted read-write access (recursive) to the
          sandboxed Pi process everywhere.
        '';
      };

      credentialDir = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "$HOME/.config/nono/secrets";
        description = ''
          Directory holding one file per credential account (`GH_TOKEN`,
          `OPENCODE_API_KEY`, ...), used instead of the system keystore. Set on
          hosts without a keystore — Linux Secret Service on a headless server,
          for example — and put the files there yourself: nono accepts
          `file://` references in `credential_key` and reads them at runtime
          from its supervisor process, so they never need to be managed by Nix,
          sops or git. Files must be readable by the user running Pi (nono
          reads them outside the sandbox, so the agent cannot). When the path
          is inside the home directory, activation creates it (mode 0700).
        '';
      };

      openPorts = lib.mkOption {
        type = lib.types.listOf lib.types.port;
        default = [ ];
        example = [ 8000 ];
        description = ''
          Localhost TCP ports the sandboxed Pi may connect to and bind, for
          inference servers running on this machine (oMLX `:8000`, llama.cpp
          `:8080`, vLLM `:8000`). `listen_port_range` only grants bind, so
          without an entry here Pi's client connections to the port fail with
          EPERM and surface as "Connection error". Prefer a couple of exact
          ports over port 0 (all localhost outbound): macOS enforces a
          16,384-port budget across all granted ranges.
        '';
      };

      rollback = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Pass `--rollback` to nono: snapshot the working directory before the
          session and offer to restore changed/deleted files on exit. Set to
          false to skip the snapshot and the review prompt.
        '';
      };

      credentials = lib.mkOption {
        type = lib.types.listOf (lib.types.enum (builtins.attrNames credentialRoutes));
        default = [ "opencode_go" "neuralwatt" "deepseek" ];
        example = [ "copilot" "openai" "anthropic" ];
        description = ''
          Named phantom-credential routes enabled on this host (see
          `credentialRoutes` in the module): the sandboxed Pi only sees a
          per-session token per route, and nono injects the real credential
          (keychain account, or `<credentialDir>` file) for requests to the
          route's upstream. Store each account's key in the `nono` keychain
          (`security add-generic-password -U -s nono -a <ACCOUNT> -w`), or as
          `<credentialDir>/<ACCOUNT>` when `sandbox.credentialDir` is set.
          `github_api` is managed by `sandbox.githubRead` instead.
        '';
      };

      githubRead = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Route `https://api.github.com` through a read-only GitHub token so
          `gh` can read pull requests, issues and checks inside the sandbox.
          Store a fine-grained read-only PAT as `GH_TOKEN` in the `nono`
          keychain (`security add-generic-password -U -s nono -a GH_TOKEN -w`),
          or as the file `<credentialDir>/GH_TOKEN` when
          `sandbox.credentialDir` is set;
          the real token never enters the sandbox, and `gh` is pointed at a
          sandbox-private `GH_CONFIG_DIR`. Does not grant git push,
          `gh pr checkout`, or gh extensions (git credentials and the gh data
          directory stay denied).
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # Pi itself. It is a per-user agent (talks to ~/.pi, the user's repos and
    # auth), so it lives in the home profile with the rest of the config rather
    # than as a system package. All hosts track the upstream pi-nix flake.
    #
    # With the sandbox enabled, only the wrapper is exposed: it execs the pi-nix
    # store path directly when already inside nono or when PI_NO_SANDBOX=1.
    home.packages = lib.optionals cfg.sandbox.enable [
      nonoPkg
      piSandboxWrapper
    ] ++ lib.optionals (!cfg.sandbox.enable) [ piPkg ];

    # nono profile for the sandboxed Pi. Declarative (read-only store symlink):
    # edit this module, not the generated file. Per-machine extras go through
    # `sandbox.readPaths`/`allowPaths`; runtime grants go in the writable
    # `pi-local` overlay created by the activation below.
    home.file.".config/nono/profiles/pi.json" = lib.mkIf cfg.sandbox.enable {
      text = builtins.toJSON nonoProfile + "\n";
    };

    home.activation.nonoPiProfile =
      lib.mkIf cfg.sandbox.enable
        (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          drafts="${config.home.homeDirectory}/.config/nono/profile-drafts"
          profiles="${config.home.homeDirectory}/.config/nono/profiles"
          mkdir -p "$drafts" "$profiles"
          # Never overwrite: pi-local holds grants the user accepted at runtime
          # (nono's save prompt) or added by hand.
          if [ ! -f "$profiles/pi-local.json" ]; then
            printf '%s\n' '{ "extends": "pi", "meta": { "name": "pi-local" } }' > "$profiles/pi-local.json"
          fi
        '');

    # Credential files live outside the Nix store: nono reads them at runtime,
    # so they are user-managed plain files (no sops ciphertext in git, no
    # plaintext in /nix/store). Only the directory is created here, and only
    # when `credentialDir` is inside the home directory — a system path like
    # /run/secrets/pi belongs to whoever renders it (sops-nix, tmpfiles, ...).
    home.activation.piCredentialDir =
      lib.mkIf (
        cfg.sandbox.enable
        && cfg.sandbox.credentialDir != null
        && lib.hasPrefix (config.home.homeDirectory + "/") cfg.sandbox.credentialDir
      )
        (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run mkdir -p ${lib.escapeShellArg cfg.sandbox.credentialDir}
          run chmod 700 ${lib.escapeShellArg cfg.sandbox.credentialDir}
        '');

    # ketch CLI env; the MCP entry below gets the same values.
    home.sessionVariables = ketchEnv;

    # Also persist the managed values via ketch itself. Session variables only
    # reach newly started shells; ketch's config file makes the URL effective
    # immediately after a switch and for any other invocation of this binary.
    home.activation.ketchConfig = lib.mkIf (cfg.searxngUrl != null)
      (lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        KETCH="${pkgs.unstable.ketch}/bin/ketch"
        "$KETCH" config set backend searxng
        "$KETCH" config set searxng_url ${lib.escapeShellArg cfg.searxngUrl}
      '');

    # Vim-style modal editing for the pi prompt editor. Toggle at runtime with /vim.
    # Source lives in github:brhutchins/pi-vim (pinned in flake.lock).
    # The entry file imports the modules in extensions/vim-editor/, so that
    # directory must be linked too (it intentionally has no index.ts, which
    # would make Pi load it as a second extension).
    home.file.".pi/agent/extensions/vim-editor.ts" = {
      source = "${inputs.pi-vim}/extensions/vim-editor.ts";
      force = true;
    };
    home.file.".pi/agent/extensions/vim-editor" = {
      source = "${inputs.pi-vim}/extensions/vim-editor";
      force = true;
    };

    # Research mode: a read-only session mode (/research or --research) that
    # disables write tools, restricts bash to read-only commands, and declares
    # the ketch MCP tools directly to the model while active. Source lives in
    # github:brhutchins/pi-research-mode (pinned in flake.lock); Pi loads the
    # directory because it contains an index.ts entry point.
    home.file.".pi/agent/extensions/research-mode" = {
      source = "${inputs.pi-research-mode}/extensions/research-mode";
      force = true;
    };

    # Nix-first dependency policy: a `nix` tool (ephemeral packages, package
    # discovery) plus a guard that blocks non-nix installs in the model's bash
    # tool. Source lives in github:brhutchins/pi-nixify (pinned in
    # flake.lock); Pi loads the directory because it contains index.ts.
    home.file.".pi/agent/extensions/nixify" = {
      source = "${inputs.pi-nixify}/extensions/nixify";
      force = true;
    };

    # nono's sandbox-diagnostics extension and skill, from the registry pack
    # source pinned in flake.nix (github:nolabs-ai/nono-packs, pi-v0.2.2). The
    # extension is inert outside nono (it checks NONO_CAP_FILE) and, inside,
    # adds a "nono sandbox" status, denial guidance in the system prompt and
    # /nono-status. The skill gives the model the same playbook on demand.
    # The pack's own profile is reimplemented above instead of being pulled into
    # a mutable $NONO_CONFIG, so only these two artifacts are linked.
    home.file.".pi/agent/extensions/nono-sandbox.ts" = lib.mkIf cfg.sandbox.enable {
      source = "${inputs.nono-packs}/pi/extensions/nono-sandbox.ts";
      force = true;
    };
    home.file.".pi/agent/skills/nono-sandbox" = lib.mkIf cfg.sandbox.enable {
      source = "${inputs.nono-packs}/pi/skills/nono-sandbox";
      force = true;
    };

    # Keeps auth.json on the phantom-token form: a `/login` inside the sandbox
    # stores a plaintext key, which outranks nono's injected env var. The
    # extension derives the provider -> env var/account mapping from the enabled
    # custom_credentials routes in pi.json + pi-local.json, so no provider list
    # lives in this file. See extensions/nono-auth.ts and the `pi-auth` skill.
    home.file.".pi/agent/extensions/nono-auth.ts" = lib.mkIf cfg.sandbox.enable {
      source = ./extensions/nono-auth.ts;
      force = true;
    };
    home.file.".pi/agent/skills/pi-auth" = lib.mkIf cfg.sandbox.enable {
      source = ./skills/pi-auth;
      force = true;
    };

    # rose-pine-slate theme for pi, generated from the shared palette (piTheme
    # is defined in the let block above).
    home.file.".pi/agent/themes/rose-pine-slate.json".text =
      builtins.toJSON piTheme + "\n";

    # Plannotator's Pi extension. It is an ordinary npm pi-package with runtime
    # dependencies, so instead of vendoring its dependency tree in the Nix
    # store we declare it in Pi's settings and let Pi install/resolve it.
    # settings.json is owned and mutated by Pi (lastChangelogVersion, /settings),
    # so merge the entry in idempotently rather than taking the file over with
    # home.file (a read-only store symlink Pi could not write to).
    home.activation.plannotatorPiExtension =
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        settings="${config.home.homeDirectory}/.pi/agent/settings.json"
        pkg="npm:@plannotator/pi-extension@0.27.25"
        mkdir -p "$(dirname "$settings")"
        [ -f "$settings" ] || printf '{}\n' > "$settings"
        if ! ${pkgs.jq}/bin/jq -e --arg p "$pkg" '(.packages // []) | index($p)' "$settings" >/dev/null; then
          tmp="$(mktemp)"
          ${pkgs.jq}/bin/jq --arg p "$pkg" '.packages = ((.packages // []) + [$p])' "$settings" > "$tmp"
          mv "$tmp" "$settings"
        fi
      '';

    # ketch's MCP server: search / code / docs / scrape / crawl / tag as MCP
    # tools over stdio, on the same config and backends as the CLI. Like
    # settings.json, mcp.json is owned and mutated by Pi (`/mcp`, `pi mcp
    # add`), so merge the entry in idempotently rather than taking the file
    # over with home.file. The command is the Nix store path, so the server
    # does not depend on Pi inheriting a PATH that contains ketch.
    home.activation.ketchMcpServer =
      lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        mcp="${config.home.homeDirectory}/.pi/agent/mcp.json"
        cmd="${pkgs.unstable.ketch}/bin/ketch"
        env='${builtins.toJSON ketchEnv}'
        mkdir -p "$(dirname "$mcp")"
        [ -f "$mcp" ] || printf '{"mcpServers":{}}\n' > "$mcp"
        if ! ${pkgs.jq}/bin/jq -e --arg cmd "$cmd" --argjson env "$env" \
              '(.mcpServers.ketch.command == $cmd) and (.mcpServers.ketch.args == ["mcp", "serve"]) and ((.mcpServers.ketch.env // {}) == $env)' \
              "$mcp" >/dev/null 2>&1; then
          tmp="$(mktemp)"
          ${pkgs.jq}/bin/jq --arg cmd "$cmd" --argjson env "$env" \
            '.mcpServers = ((.mcpServers // {}) + { ketch: ({ command: $cmd, args: ["mcp", "serve"] } + (if ($env | length) > 0 then { env: $env } else {} end)) })' \
            "$mcp" > "$tmp" && mv "$tmp" "$mcp"
        fi
      '';
  };
}
