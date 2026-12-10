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
  # keys that were never created.
  evcc = config.local.nixos.evcc.enable;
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
    };

    # Rendered at activation time with placeholder substitution, so no secret
    # is interpolated during evaluation or embedded in the Nix store.
    # Environment files for clients that take MQTT credentials from the env.
    # Zigbee2MQTT: ZIGBEE2MQTT_CONFIG_MQTT_PASSWORD (see mqtt.nix).
    # Frigate: referenced as {FRIGATE_MQTT_PASSWORD} in its config (see README).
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
        # contain URL-reserved characters (see README, "Server secrets").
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
      };
  };
}
