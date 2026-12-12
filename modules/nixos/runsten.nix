# Runsten concern: a self-hosted logbook for the household's electric cars —
# every trip and every charge, what each charge cost at your own tariff, the
# charging curve and the battery's health over time. It reads the cars through
# the makers' own APIs.
#
# **Off by default.** `local.nixos.runsten.enable` is the switch (set in
# modules/nixos/server/default.nix).
#
# Switching it on needs two keys in nix-secrets first (see sops.nix and
# docs/server/runsten.md): activation fails on a declared-but-missing key.
# A Polestar needs nothing else: its Data Portal credential is per
# account and pasted in the UI. A Volvo needs an application of its
# own — `local.nixos.runsten.volvo`, which declares two more keys.
#
# Upstream (AGPL, images on ghcr.io/runsten-app) ships four containers and
# documents Docker Compose only. Two deliberate deviations:
#
#   - the database is the host's own PostgreSQL rather than the postgres
#     container: declarative, in the host's data directory (dump it with
#     pg_dump as in docs/server/runsten.md — nothing here backs it up
#     automatically), and
#     no opaque volume of personal data under /var/lib/containers;
#   - the three binaries run with `--network=host` on pinned upstream images,
#     so every listener stays on the loopback Tailscale Serve proxies to. The
#     images are static, distroless and non-root; they keep no state of their
#     own, bar the account export archives, which live in the container's /tmp
#     and are rebuilt on demand (a recreate drops them: harmless).
#
# Everything the binaries need arrives through the environment; the secrets do
# so through a sops-rendered env file (`runsten.env`), never the Nix store.
#
# After the first switch the instance has a database but no account: create it
# once with `runsten-api user create <name>` (docs/server/runsten.md), which asks
# for the password without echo.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.local.nixos.runsten;

  # Loopback ports, deliberately out of the busy 8080-8091 block: upstream's
  # defaults (8081/8082, and 8091 for the collector's health endpoint, which
  # it refuses to start without — RUNSTEN_HEALTH_ADDR) collide on hl, where
  # 8080 is zigbee2mqtt and 8081 is taken by homebridge (host networking, so
  # its listeners are host sockets its host-local config chooses; the repo
  # only declares its UI on 8581 — media.nix). 18081/18082/18091 keep the
  # api/web/health-endpoint correspondence and stay out of the way.
  apiPort = 18081;
  webPort = 18082;
  collectorHealthPort = 18091;

  dbName = "runsten";
  dbUser = "runsten";

  image = component: "ghcr.io/runsten-app/runsten-${component}:${cfg.version}";

  # Idempotent bootstrap of the application's database, run as the postgres
  # superuser over the unix socket: upstream's deploy/postgres/init-runsten.sh,
  # made re-runnable (theirs only ever runs on an empty data directory, and the
  # compose stack's superuser password is not one we want to keep). The role is
  # not a superuser but owns the database, so it applies the migrations; the RLS
  # role runsten_app is created here with the admin option the migrations need
  # to hand it onwards — otherwise they would need CREATEROLE. The password is
  # read from the unit's credential, never from the store or the argv.
  dbInitSql = pkgs.writeText "runsten-db-init.sql" ''
    \getenv pw RUNSTEN_DB_PASSWORD

    DO $do$
    BEGIN
      IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = '${dbUser}') THEN
        CREATE ROLE ${dbUser} LOGIN;
      END IF;
      IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'runsten_app') THEN
        CREATE ROLE runsten_app NOLOGIN;
      END IF;
    END
    $do$;

    ALTER ROLE ${dbUser} LOGIN PASSWORD :'pw';
    GRANT runsten_app TO ${dbUser} WITH ADMIN OPTION;

    SELECT 'CREATE DATABASE ${dbName} OWNER ${dbUser}'
    WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = '${dbName}')\gexec
  '';
in
{
  options.local.nixos.runsten = {
    enable = lib.mkEnableOption "Runsten, the EV trip and charge logbook";

    version = lib.mkOption {
      type = lib.types.str;
      default = "0.47.0";
      description = ''
        Upstream release whose images are pinned
        (ghcr.io/runsten-app/runsten-{api,collector,web}). Bumping it is the
        update: the units pull the tag they name on their next start.
      '';
    };

    httpsPort = lib.mkOption {
      type = lib.types.port;
      default = 8450;
      description = ''
        Tailnet-facing HTTPS port of the Serve route (see tailscale-serve.nix).
        Each app that assumes the root path needs its own; 8443–8449 are taken.
      '';
    };

    volvo.enable = lib.mkEnableOption ''
      the Volvo application whose client ID and secret Runsten signs a Volvo ID
      in with (two more nix-secrets keys, `runsten/volvo_{client_id,client_secret}`).
      Off: the instance reads no Volvo, which a Polestar-only household wants —
      its credential comes from the Polestar Data Portal and is pasted in the UI.'';

    appUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://${config.networking.hostName}.tail09722.ts.net:${toString config.local.nixos.runsten.httpsPort}";
      description = ''
        The address Runsten is opened at (`RUNSTEN_APP_URL`). The default
        takes the host name from `networking.hostName` and assumes the
        tail09722 tailnet: if either differs, set this explicitly. A Volvo
        needs it to be https (asserted below), and the Volvo application's
        redirect URI is this address plus `/auth/volvo/callback` — which
        cannot be changed once the application is published, so settle this
        before creating it.
      '';
    };

    # The privacy-sensitive extras, all off by default (see docs/server/runsten.md):
    # each one sends something to a third party — map tiles are fetched by the
    # reader's browser, positions by the geocoder, and the update check asks
    # GitHub. They are plain (non-secret) strings, so they land in the units
    # in the world-readable store: never put a credential in them.
    mapTiles = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        Tile server for the maps: a URL with {z}, {x} and {y} placeholders, or
        a .pmtiles URL, e.g. https://tile.openstreetmap.org/{z}/{x}/{y}.png.
        Passed to both api (which tells its clients) and web. Empty (default):
        no maps — positions show as coordinates with an OpenStreetMap link.
      '';
    };

    mapAttribution = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        Attribution text the tile provider requires, shown on the maps; given
        to api and web with `mapTiles`. Empty leaves upstream's default
        (© OpenStreetMap contributors).
      '';
    };

    geocoderUrl = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = ''
        Reverse geocoder that names trip and charge positions, speaking
        Nominatim's API (upstream's default), e.g.
        https://nominatim.openstreetmap.org. Given to api and collector.
        Empty (default): no addresses. Keyed providers (OpenCage, Geoapify)
        are not supported here: their key would ride in this URL, and a plain
        option value is world-readable in the store.
      '';
    };

    updateCheck = lib.mkEnableOption ''
      the daily check of GitHub (`api.github.com`) for a newer Runsten
      release, announced in Settings → Account → About Runsten. Off: nothing
      leaves the instance for this.'';
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !cfg.volvo.enable || lib.hasPrefix "https://" cfg.appUrl;
        message = "local.nixos.runsten.volvo requires appUrl to be https (the Volvo redirect URI is derived from it)";
      }
    ];

    #####
    # Database

    services.postgresql = {
      enable = true;
      package = pkgs.postgresql_18;
    };

    # psql/pg_dump for the admin commands in docs/server/runsten.md (backup,
    # inspecting a migration); nothing on hl serves PostgreSQL otherwise.
    environment.systemPackages = [ config.services.postgresql.package ];

    systemd.services.runsten-db-init = {
      description = "Runsten: application role, database and RLS role";
      wantedBy = [ "multi-user.target" ];
      wants = [ "postgresql.service" ];
      after = [ "postgresql.service" ];
      # A rotated password is only in the rendered env file otherwise: the
      # containers would present the new one to a role that still has the old.
      # The runsten.env template also lists this unit in restartUnits (sops.nix)
      # so the password is applied in the same try-restart transaction that
      # recreates the containers, ordered by their After= on this unit.
      restartTriggers = [ config.sops.secrets."runsten/db_password".path ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # Peer authentication over the unix socket: the postgres OS user is the
        # only one that may connect as the superuser.
        User = "postgres";
        LoadCredential = "db_password:${config.sops.secrets."runsten/db_password".path}";
      };

      path = [ config.services.postgresql.package ];
      script = ''
        RUNSTEN_DB_PASSWORD="$(cat "$CREDENTIALS_DIRECTORY/db_password")"
        export RUNSTEN_DB_PASSWORD
        psql --no-psqlrc --quiet --set=ON_ERROR_STOP=1 --dbname=postgres \
          --file ${dbInitSql}
      '';
    };

    #####
    # Containers
    #
    # mkDefault so a host that wants Runsten without Podman already configured
    # (hl has it via media.nix, for Frigate) fails on the option rather than at
    # start-up with `podman: command not found`. The backend is set for the
    # same reason: the unit names used below (`podman-runsten-*`, and the sops
    # template's restartUnits) only exist when it is podman.
    virtualisation.podman.enable = lib.mkDefault true;
    virtualisation.oci-containers.backend = lib.mkDefault "podman";

    # `--network=host` instead of published ports: with the addresses below, the
    # only listeners are 127.0.0.1:18081 (api), 127.0.0.1:18091 (collector
    # health) and 127.0.0.1:18082 (web, the one Serve proxies). Nothing on a
    # bridge.

    virtualisation.oci-containers.containers = {
      runsten-api = {
        image = image "api";
        # The database URL (with the role's password) and the token encryption
        # key, plus the Volvo application only if `volvo.enable` is set: all
        # rendered from sops at activation time.
        environmentFiles = [ config.sops.templates."runsten.env".path ];
        environment = {
          RUNSTEN_API_ADDR = "127.0.0.1:${toString apiPort}";
          RUNSTEN_APP_URL = cfg.appUrl;
          # The off-by-default extras (see options): empty is upstream's off
          # switch for each, matching its Compose `${VAR:-}`.
          RUNSTEN_WEB_MAP_TILES = cfg.mapTiles;
          RUNSTEN_WEB_MAP_ATTRIBUTION = cfg.mapAttribution;
          RUNSTEN_GEOCODER_URL = cfg.geocoderUrl;
          RUNSTEN_UPDATE_CHECK = lib.optionalString cfg.updateCheck "true";
        };
        networks = [ "host" ];
        capabilities.ALL = false;
        extraOptions = [ "--security-opt=no-new-privileges:true" ];
      };

      runsten-collector = {
        image = image "collector";
        environmentFiles = [ config.sops.templates."runsten.env".path ];
        environment = {
          # Required, and loopback-only: the probe that `-healthcheck` runs
          # inside the container reads it.
          RUNSTEN_HEALTH_ADDR = "127.0.0.1:${toString collectorHealthPort}";
          # As the api's: set, the collector knows the instance resolves
          # addresses (for its webhooks); empty = off.
          RUNSTEN_GEOCODER_URL = cfg.geocoderUrl;
        };
        networks = [ "host" ];
        capabilities.ALL = false;
        extraOptions = [ "--security-opt=no-new-privileges:true" ];
      };

      # The front end, relaying /api/ and /auth/ to the api at the same origin:
      # it needs neither the database nor a secret.
      runsten-web = {
        image = image "web";
        environment = {
          RUNSTEN_WEB_ADDR = "127.0.0.1:${toString webPort}";
          RUNSTEN_WEB_API_URL = "http://127.0.0.1:${toString apiPort}";
          RUNSTEN_WEB_MAP_TILES = cfg.mapTiles;
          RUNSTEN_WEB_MAP_ATTRIBUTION = cfg.mapAttribution;
        };
        networks = [ "host" ];
        capabilities.ALL = false;
        extraOptions = [ "--security-opt=no-new-privileges:true" ];
      };
    };

    # api and collector exit (and are restarted) while the role or the schema is
    # missing, so this only keeps the first boot's log quiet.
    systemd.services.podman-runsten-api = {
      wants = [
        "postgresql.service"
        "runsten-db-init.service"
      ];
      after = [
        "postgresql.service"
        "runsten-db-init.service"
      ];
    };
    systemd.services.podman-runsten-collector = {
      wants = [
        "postgresql.service"
        "runsten-db-init.service"
      ];
      after = [
        "postgresql.service"
        "runsten-db-init.service"
      ];
    };
    systemd.services.podman-runsten-web.after = [ "podman-runsten-api.service" ];

    #####
    # Tailnet HTTPS (see tailscale-serve.nix)

    local.nixos.tailscaleServe.routes.runsten = {
      inherit (cfg) httpsPort;
      target = "http://127.0.0.1:${toString webPort}";
    };
  };
}
