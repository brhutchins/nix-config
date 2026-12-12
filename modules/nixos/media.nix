# Media concern: go2rtc (camera gateway), the Frigate Podman container
# (compose2nix-generated units), Jellyfin, Deluge and the Homebridge container.
{
  config,
  lib,
  pkgs,
  username,
  ...
}:
let
  # Host paths come from the target system's declared user rather than a
  # hardcoded /home/<name>: `username` is a specialArg fed by private.toml, and
  # users.users.<name>.home defaults to /home/<name> (see modules/nixos/common.nix).
  home = config.users.users.${username}.home;

  # Non-secret but host-local: the camera list, motion masks and zone geometry
  # stay out of the repo, next to private.toml. A plain string, not a Nix path,
  # so it is never copied into the world-readable Nix store.
  frigateConfig = "${home}/.config/nix-config/frigate.config.yaml";
in {

  # go2rtc reads a config rendered from sops templates (camera pins + RTSP
  # credentials), mounted as a systemd credential so no secret reaches the
  # Nix store. The module's own store-rendered settings file is bypassed.
  services.go2rtc.enable = true;
  systemd.services.go2rtc = {
    # go2rtc resolves `ffmpeg:` sources through PATH. The module-generated
    # config used to embed an absolute ffmpeg path; the sops template does not,
    # so keep ffmpeg on the service PATH.
    path = [ pkgs.ffmpeg-headless ];
    serviceConfig = {
      LoadCredential = "go2rtc.yaml:${config.sops.templates."go2rtc.yaml".path}";
      ExecStart = lib.mkForce "${pkgs.go2rtc}/bin/go2rtc -config %d/go2rtc.yaml";
    };
  };

  #####
  # Frigate

  virtualisation.podman = {
    enable = true;
    autoPrune.enable = true;
    dockerCompat = true;
    defaultNetwork.settings = {
      # Required for container networking to be able to use names.
      dns_enabled = true;
    };
  };
  virtualisation.oci-containers.backend = "podman";

  virtualisation.oci-containers.containers."frigate" = {
    # Pinned release rather than the moving `stable` tag: the running version
    # is then visible in the repo instead of only on the host. Bump this and
    # the HA integration (home-assistant-custom-components.frigate, from the
    # same nixpkgs revision) together, then check `podman logs frigate` for
    # config deprecations — a new tag is pulled when the unit starts (the pull
    # policy is `missing`).
    image = "ghcr.io/blakeblackshear/frigate:0.18.3";
    volumes = [
      "/tmp/cache:/tmp/cache:rw"
      "/etc/localtime:/etc/localtime:ro"
      # Writable app data (frigate.db, cache); the bind below shadows the
      # config.yaml copy that used to live in here.
      "${home}/.config/frigate:/config:rw"
      # Writable so Frigate's UI config editor can save; that writes straight to
      # this host-local file, which is outside git — see
      # docs/common-tasks.md, "Edit the Frigate camera config".
      "${frigateConfig}:/config/config.yaml:rw"
      "/media/frigate:/media/frigate:rw"
    ];
    # FRIGATE_MQTT_PASSWORD for the `{FRIGATE_MQTT_PASSWORD}` reference in the
    # host-local config (sops-rendered, see sops.nix).
    environmentFiles = [ config.sops.templates."frigate.env".path ];
    ports = [
      # 8971 is published on the LAN on purpose: local access is wanted even
      # though it means Frigate's own self-signed certificate. That cert is
      # generated once into /config/tls (here ~/.config/frigate/tls), so it
      # survives container recreates and a browser exception keeps working;
      # see docs/server/tailnet.md, "Frigate over TLS". Tailnet devices use
      # the Serve route (tailscale-serve.nix) instead and never see this
      # certificate.
      "8971:8971/tcp"
      # 5000 is the *unauthenticated* internal API. Only Home Assistant on this
      # host needs it (the server-side integration), so keep it off the LAN.
      "127.0.0.1:5000:5000/tcp"
      # Not published: 1984 (go2rtc UI, served via Serve), 8554/8555 (go2rtc
      # RTSP/WebRTC, pulled by Frigate in-container over the podman network).
    ];
    log-driver = "journald";
    extraOptions = [
      "--device=/dev/dri/renderD128:/dev/dri/renderD128:rwm"
      "--network-alias=frigate"
      "--network=frigate_default"
      "--privileged"
      "--shm-size=67108864"
    ];
  };
  systemd.services."podman-frigate" = {
    serviceConfig = {
      Restart = lib.mkOverride 90 "always";
      # A missing bind source makes podman's -v create a *directory* there, so
      # fail early with a readable message instead of a confusing startup error.
      # Seeding the host-local file is an operator migration step (see
      # docs/common-tasks.md, "Edit the Frigate camera config");
      # the flake must not mutate user state to paper over a missing config.
      ExecStartPre = lib.mkBefore [
        (pkgs.writeShellScript "frigate-config-guard" ''
          if [ ! -f ${lib.escapeShellArg frigateConfig} ]; then
            echo "frigate: no config at ${frigateConfig}" >&2
            echo "frigate: create it on this host (see docs/common-tasks.md, 'Edit the Frigate camera config')" >&2
            exit 1
          fi
        '')
      ];
    };
    after = [
      "podman-network-frigate_default.service"
    ];
    requires = [
      "podman-network-frigate_default.service"
    ];
    partOf = [
      "podman-compose-frigate-root.target"
    ];
    wantedBy = [
      "podman-compose-frigate-root.target"
    ];
  };

  # Networks
  systemd.services."podman-network-frigate_default" = {
    path = [ pkgs.podman ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStop = "podman network rm -f frigate_default";
    };
    script = ''
      podman network inspect frigate_default || podman network create frigate_default
    '';
    partOf = [ "podman-compose-frigate-root.target" ];
    wantedBy = [ "podman-compose-frigate-root.target" ];
  };

  # Root service
  # When started, this will automatically create all resources and start
  # the containers. When stopped, this will teardown all resources.
  systemd.targets."podman-compose-frigate-root" = {
    unitConfig = {
      Description = "Root target generated by compose2nix.";
    };
    wantedBy = [ "multi-user.target" ];
  };

  #####

  services.deluge = {
    enable = true;
    openFirewall = true;
    web = {
      enable = true;
      openFirewall = true;
    };
  };

  # Tailnet-only HTTPS in front of the hl web UIs (see tailscale-serve.nix).
  # Frigate is reachable both ways: on the LAN as https://<lan-ip>:8971 with its
  # own self-signed cert, and on the tailnet as https://<host>.<tailnet>.ts.net:8443
  # with a real one. Serve talks to 8971 with verification off over loopback, so
  # the tailnet path never exposes that certificate. The other apps assume they
  # are mounted at root, hence a port each.
  local.nixos.tailscaleServe.routes = {
    frigate = {
      httpsPort = 8443;
      target = "https+insecure://127.0.0.1:8971";
    };
    go2rtc = {
      httpsPort = 8444;
      target = "http://127.0.0.1:1984";
    };
    deluge = {
      httpsPort = 8447;
      target = "http://127.0.0.1:${toString config.services.deluge.web.port}";
    };
    homebridge = {
      # Container UI; host networking, so it answers on loopback too.
      httpsPort = 8448;
      target = "http://127.0.0.1:8581";
    };
  };

  # Containers
  virtualisation.oci-containers.containers."homebridge-homebridge" = {
    # Upstream publishes no semver tags for this image — only `latest`,
    # date-stamped builds, and `beta`/`alpha` — so pin the build date. `latest`
    # currently resolves to this same image; pinning keeps a redeploy from
    # silently jumping to a newer build.
    image = "homebridge/homebridge:2026-12-03";
    volumes = [
      "${home}/volumes/homebridge:/homebridge:rw"
    ];
    log-driver = "journald";
    extraOptions = [
      "--log-opt=max-file=1"
      "--log-opt=max-size=10mb"
      "--network=host"
    ];
  };
  systemd.services."podman-homebridge-homebridge" = {
    serviceConfig = {
      Restart = lib.mkOverride 500 "always";
    };
    partOf = [
      "podman-compose-homebridge-root.target"
    ];
    wantedBy = [
      "podman-compose-homebridge-root.target"
    ];
  };

  # Root service for the (single-container) homebridge compose project.
  systemd.targets."podman-compose-homebridge-root" = {
    unitConfig = {
      Description = "Root target generated by compose2nix.";
    };
    wantedBy = [ "multi-user.target" ];
  };
}
