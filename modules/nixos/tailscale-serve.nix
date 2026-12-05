# Tailscale Serve concern: TLS termination (a real `*.ts.net` certificate) for
# the on-host web UIs, reachable *only* from tailnet devices.
#
# `tailscale serve` is not `tailscale funnel`. Serve never opens a public
# listener and uses no public ingress: tailscaled accepts connections only from
# tailnet peers over WireGuard, terminates TLS for <host>.<tailnet>.ts.net, and
# proxies to loopback. Funnel is a separate command with separate state and is
# the only one of the two that reaches the public internet (per `tailscale
# serve --help`: "To share a local server on the internet, use `tailscale
# funnel`").
#
# Routes are contributed by the concern modules that own each service (see
# home-assistant.nix, mqtt.nix, media.nix); this module only owns the mechanism
# and the node's Serve config as a whole.
{ config, lib, ... }:
let
  cfg = config.local.nixos.tailscaleServe;
  tailscale = config.services.tailscale.package;

  routeType = lib.types.submodule {
    options = {
      httpsPort = lib.mkOption {
        type = lib.types.port;
        default = 443;
        description = ''
          Tailnet-facing HTTPS port. There is one certificate per node, so the
          port is free-form; apps that cannot live under a path prefix each
          need their own.
        '';
      };

      path = lib.mkOption {
        type = lib.types.str;
        default = "/";
        description = ''
          Path to mount the service under. Serve strips the prefix before
          proxying, so only use this for apps with a real base-URL setting
          (e.g. SearXNG on the darwin side); most UIs here assume root.
        '';
      };

      target = lib.mkOption {
        type = lib.types.str;
        example = "http://127.0.0.1:8123";
        description = ''
          Loopback URL of the service. Use `https+insecure://` for a backend
          that serves a self-signed certificate (Frigate's 8971): the hop is
          loopback-only, so skipping verification there exposes nothing.
        '';
      };
    };
  };

  # `serve` config is keyed by (port, path), so one invocation per route; the
  # `reset` below makes re-running the whole set idempotent, including removals.
  serveRoutes = lib.mapAttrsToList (name: r: ''
    # ${name}
    "$TS" serve --bg --yes --https=${toString r.httpsPort}${
      lib.optionalString (r.path != "/") " --set-path=${r.path}"
    } ${r.target}
  '') cfg.routes;
in
{
  options.local.nixos.tailscaleServe = {
    enable = lib.mkEnableOption "Tailscale Serve in front of the on-host web UIs";

    routes = lib.mkOption {
      type = lib.types.attrsOf routeType;
      default = { };
      description = ''
        Attribute set of Serve routes, keyed by service name (used only for the
        log line). Each entry becomes one `tailscale serve --bg` mapping from
        `https://<host>.<tailnet>.ts.net:<httpsPort><path>` to `target`.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        # Two routes on the same (port, path) would silently overwrite each
        # other in Serve's state, since that pair is its key.
        assertion =
          let
            keys = lib.mapAttrsToList (name: r: "${toString r.httpsPort}${r.path}") cfg.routes;
          in
          lib.length keys == lib.length (lib.unique keys);
        message = "local.nixos.tailscaleServe.routes: two routes share the same httpsPort + path";
      }
    ];

    systemd.services.tailscale-serve = {
      description = "Tailscale Serve routes for the on-host web UIs";

      wantedBy = [ "multi-user.target" ];
      wants = [ "tailscaled.service" ];
      after = [ "tailscaled.service" ];

      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        # tailscaled can be up but not yet Running (e.g. waiting for a manual
        # `tailscale up` on a fresh install), so retry rather than staying
        # failed for the rest of the boot.
        Restart = "on-failure";
        RestartSec = "30s";
      };

      # Convergence: the route list is inlined into the script, and a daily
      # timer re-runs it. The timer is what makes this declarative without
      # depending on switch-to-configuration restarting a finished oneshot unit,
      # and it also repairs Serve state after a node re-registration. It is
      # cheap: `serve reset` plus one call per route, no traffic in between.
      script = ''
        TS="${tailscale}/bin/tailscale"

        for _ in $(seq 1 60); do
          "$TS" ip -4 >/dev/null 2>&1 && break
          sleep 2
        done
        if ! "$TS" ip -4 >/dev/null 2>&1; then
          echo "tailscale-serve: tailscaled is not up (still NeedsLogin?)" >&2
          exit 1
        fi

        # This module owns the node's whole Serve config, so converge from
        # empty: that is what makes a deleted route actually disappear.
        "$TS" serve reset

      ''
      + lib.concatStrings serveRoutes;
    };

    systemd.timers.tailscale-serve = {
      description = "Re-converge Tailscale Serve routes";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "daily";
        RandomizedDelaySec = "1h";
      };
    };
  };
}
