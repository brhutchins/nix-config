# sops-nix wiring for server credentials. The encrypted file lives in the
# *private* nix-secrets repo (the `nix-secrets` flake input; this config repo
# is public, so no ciphertext is committed here). Plaintext is only ever
# materialised at activation time in /run/secrets (tmpfs, root-owned). The age
# private key is host-local at /var/lib/sops-nix/key.txt (0600, not in any
# repo — back it up).
#
# Recipients and creation rules for hl.yaml live in the nix-secrets repo's
# .sops.yaml.
{ config, inputs, lib, ... }:
let
  # evcc's keys only exist in hl.yaml once the module is actually switched on
  # (see evcc.nix); declaring them while it is off would make activation fail on
  # keys that were never created. Same for Runsten (see runsten.nix).
  evcc = config.local.nixos.evcc.enable;
  runsten = config.local.nixos.runsten.enable;
  runstenVolvo = runsten && config.local.nixos.runsten.volvo.enable;
in {
  imports = [ inputs.sops-nix.nixosModules.sops ];

  sops = {
    defaultSopsFile = "${inputs.nix-secrets}/hl.yaml";
    # Dedicated age key for this host (created with `age-keygen`), shared with
    # no other machine, so a compromised key only exposes hl's secrets.
    age.keyFile = "/var/lib/sops-nix/key.txt";

    secrets = {
      # MQTT: broker hashes (read by mqtt.nix) and client passwords (read by
      # the env templates below). Home Assistant and Itho plaintext passwords
      # are only needed in their UIs, so they are not declared here.
      #
      # `restartUnits` on a rotated hash is not cosmetic: mosquitto materialises
      # <dataDir>/passwd-0 from these credentials in preStart only, so without a
      # restart the broker keeps validating against the *old* hash while a
      # re-rendered client env file presents the new password — the client then
      # gets CONNACK 5 ("not authorised") even though both sides come from the
      # same sops file. Rotating a user therefore rotates the hash *and* the
      # client password here, restarts the broker, and lets the template's own
      # restartUnits recreate the client.
      "mosquitto/root_hashed_password" = {
        restartUnits = [ "mosquitto.service" ];
      };
      "mosquitto/zigbee2mqtt_hashed_password" = {
        restartUnits = [ "mosquitto.service" ];
      };
      "mosquitto/zigbee2mqtt_password" = { };
      "mosquitto/frigate_hashed_password" = {
        restartUnits = [ "mosquitto.service" ];
      };
      "mosquitto/frigate_password" = { };
      "mosquitto/homeassistant_hashed_password" = {
        restartUnits = [ "mosquitto.service" ];
      };
      "mosquitto/itho_hashed_password" = {
        restartUnits = [ "mosquitto.service" ];
      };
      # Camera RTSP credentials are consumed through the go2rtc template below.
      "go2rtc/front_entrance_pin" = { };
      "go2rtc/hallway_pin" = { };
      "rtsp/front_entrance_user" = { };
      "rtsp/front_entrance_password" = { };
      "rtsp/hallway_user" = { };
      "rtsp/hallway_password" = { };
    }
    # evcc (see evcc.nix): broker hash plus the client password that the
    # `evcc.env` template substitutes into its config, and the sponsorship token
    # the Peblar driver is gated on (without it the loadpoint stays
    # unavailable). Only declared when the module is enabled.
    // lib.optionalAttrs evcc {
      "mosquitto/evcc_hashed_password" = {
        restartUnits = [ "mosquitto.service" ];
      };
      "mosquitto/evcc_password" = { };
      "evcc/sponsortoken" = { };
    }
    # Runsten (see runsten.nix): the database role's password, and the key that
    # encrypts the Polestar credential (or a Volvo's tokens) in the database.
    # runsten.nix sets the role's password through `runsten-db-init`, which
    # restarts on this key's path changing. The Volvo application's pair only
    # exists for a household that reads a Volvo.
    // lib.optionalAttrs runsten {
      "runsten/db_password" = { };
      "runsten/token_key" = { };
    }
    // lib.optionalAttrs runstenVolvo {
      "runsten/volvo_client_id" = { };
      "runsten/volvo_client_secret" = { };
    };

    # Rendered at activation time with placeholder substitution, so no secret
    # is interpolated during evaluation or embedded in the Nix store.
    # Environment files for clients that take MQTT credentials from the env.
    # Zigbee2MQTT: ZIGBEE2MQTT_CONFIG_MQTT_PASSWORD (see mqtt.nix).
    # Frigate: referenced as {FRIGATE_MQTT_PASSWORD} in its config (see
    # docs/server/secrets.md).
    # `restartUnits`: the rendered file is rewritten at activation, but a
    # running container/process only picks the new value up when it is
    # recreated. Without this a rotation silently leaves the client on the old
    # password while the broker already expects the new one.
    templates =
      {
        "zigbee2mqtt.env" = {
          mode = "0400";
          restartUnits = [ "zigbee2mqtt.service" ];
          content = ''
            ZIGBEE2MQTT_CONFIG_MQTT_PASSWORD=${config.sops.placeholder."mosquitto/zigbee2mqtt_password"}
          '';
        };
        "frigate.env" = {
          mode = "0400";
          # Recreates the container (podman run --replace) with the new --env-file.
          restartUnits = [ "podman-frigate.service" ];
          content = ''
            FRIGATE_MQTT_PASSWORD=${config.sops.placeholder."mosquitto/frigate_password"}
          '';
        };
        # Camera credentials are substituted into URLs below, so they must not
        # contain URL-reserved characters (see docs/server/secrets.md).
        "go2rtc.yaml" = {
          mode = "0600";
          restartUnits = [ "go2rtc.service" ];
          content = ''
            homekit:
              front_entrance:
                pin: ${config.sops.placeholder."go2rtc/front_entrance_pin"}
              hallway:
                pin: ${config.sops.placeholder."go2rtc/hallway_pin"}
            streams:
              front_entrance: "rtsp://${config.sops.placeholder."rtsp/front_entrance_user"}:${config.sops.placeholder."rtsp/front_entrance_password"}@192.168.86.20:554/videoMain"
              front_entrance_sub: "rtsp://${config.sops.placeholder."rtsp/front_entrance_user"}:${config.sops.placeholder."rtsp/front_entrance_password"}@192.168.86.20:554/videoSub"
              # Keep the RTSP source the channel-based config used; the BCS
              # HTTP->FLV bridge is the older fallback and needs ffmpeg plus a
              # `#video=copy#audio=opus` fragment, so it is not the default here.
              hallway: "rtsp://${config.sops.placeholder."rtsp/hallway_user"}:${config.sops.placeholder."rtsp/hallway_password"}@192.168.86.34/Preview_01_main"
              hallway_sub: "rtsp://${config.sops.placeholder."rtsp/hallway_user"}:${config.sops.placeholder."rtsp/hallway_password"}@192.168.86.34/Preview_01_sub"
          '';
        };
      }
      # evcc: `${EVCC_SPONSOR_TOKEN}` / `${EVCC_MQTT_PASSWORD}` in evcc.nix are
      # substituted by the module's envsubst step at start-up. Declared only when
      # the module is enabled, with the secrets it reads.
      // lib.optionalAttrs evcc {
        "evcc.env" = {
          mode = "0400";
          restartUnits = [ "evcc.service" ];
          content = ''
            EVCC_SPONSOR_TOKEN=${config.sops.placeholder."evcc/sponsortoken"}
            EVCC_MQTT_PASSWORD=${config.sops.placeholder."mosquitto/evcc_password"}
          '';
        };
      }
      # Runsten: the environment of runsten-api and runsten-collector (podman
      # `--env-file`). Values are taken literally (no quoting, no expansion like
      # Compose's), so keep every one free of spaces, quotes and newlines; the
      # database password is hex, which also keeps it safe in a URL.
      # `restartUnits` recreates both containers when a value rotates (the web
      # container reads none of them). runsten-db-init is listed too, first:
      # sops-install-secrets try-restarts them all in one transaction, and the
      # containers are After= it, so a rotated db_password is applied to the
      # role before they start presenting it — otherwise they would boot
      # against the old password and flap until this unit re-runs via its own
      # restartTriggers (kept, for a rotation that bypasses the template).
      # Re-running it on a token-only rotation is harmless: the ALTER ROLE
      # sets the same password. The path is
      # /run/secrets/rendered/runsten.env, which the `user create` command
      # in docs/server/runsten.md passes to podman.
      // lib.optionalAttrs runsten {
        "runsten.env" = {
          mode = "0400";
          restartUnits = [
            "runsten-db-init.service"
            "podman-runsten-api.service"
            "podman-runsten-collector.service"
          ];
          content = ''
            RUNSTEN_DATABASE_URL=postgres://runsten:${config.sops.placeholder."runsten/db_password"}@127.0.0.1:5432/runsten?sslmode=disable
            RUNSTEN_TOKEN_KEY=${config.sops.placeholder."runsten/token_key"}
          ''
          # Empty is what a Volvo-less instance wants (the api refuses a client
          # ID without its secret, and vice versa); the lines appear only when
          # the application's keys are declared above.
          + lib.optionalString runstenVolvo ''
            RUNSTEN_VOLVO_CLIENT_ID=${config.sops.placeholder."runsten/volvo_client_id"}
            RUNSTEN_VOLVO_CLIENT_SECRET=${config.sops.placeholder."runsten/volvo_client_secret"}
          '';
        };
      };
  };
}
