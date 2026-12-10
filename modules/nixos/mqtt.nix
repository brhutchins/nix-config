# MQTT concern: Mosquitto broker, Zigbee2MQTT and the Matter server.
#
# Every client authenticates as its own user, with a password and a topic ACL.
# Anonymous access is off. There is deliberately no listener-level `acl`: a
# pattern ACL there applies to every client, authenticated or not, and would
# override the per-user ACLs below.
#
# Broker hashes (`mosquitto/<user>_hashed_password`) and client passwords
# (`mosquitto/<user>_password`) are sops secrets; see sops.nix. Adding a user
# is described in README ("Server secrets (sops-nix)").
{ config, lib, ... }:
let
  brokerHash = user: config.sops.secrets."mosquitto/${user}_hashed_password".path;
in
{
  services.mosquitto = {
    enable = true;
    listeners = [
      {
        omitPasswordAuth = false;
        settings.allow_anonymous = false;
        users = {
          root = {
            acl = [ "readwrite #" ];
            hashedPasswordFile = brokerHash "root";
          };
          zigbee2mqtt = {
            acl = [
              "readwrite zigbee2mqtt/#"
              "readwrite homeassistant/#" # discovery
            ];
            hashedPasswordFile = brokerHash "zigbee2mqtt";
          };
          frigate = {
            acl = [
              "readwrite frigate/#"
              "readwrite homeassistant/#" # discovery
            ];
            hashedPasswordFile = brokerHash "frigate";
          };
          # Itho WiFi add-on: state/commands on `itho/#`, MQTT discovery on
          # `homeassistant/#`. Keep `mqtt_base_topic` on the add-on at its
          # default `itho` (or extend this ACL if that is changed).
          itho = {
            acl = [
              "readwrite itho/#"
              "readwrite homeassistant/#" # discovery
            ];
            hashedPasswordFile = brokerHash "itho";
          };
          # Home Assistant is the hub for everything on the broker.
          homeassistant = {
            acl = [ "readwrite #" ];
            hashedPasswordFile = brokerHash "homeassistant";
          };
        }
        # evcc only publishes (site/loadpoint state) under its own root topic;
        # see evcc.nix. Present only while that module is enabled, since the
        # broker cannot render its password file otherwise.
        // lib.optionalAttrs config.local.nixos.evcc.enable {
          evcc = {
            acl = [ "readwrite evcc/#" ];
            hashedPasswordFile = brokerHash "evcc";
          };
        };
      }
    ];
  };

  services.zigbee2mqtt = {
    enable = true;
    settings = {
      # `settings.homeassistant.enabled` is preset from
      # `services.home-assistant.enable` by the module (still on 26.11).
      frontend = {
        port = 8080;
      };
      mqtt = {
        server = "mqtt://localhost:1883";
        user = "zigbee2mqtt";
        # No password here: it comes from ZIGBEE2MQTT_CONFIG_MQTT_PASSWORD
        # (below), so it never reaches the world-readable Nix store.
      };
      permit_join = true;
      serial = {
        adapter = "zstack";
        port = "/dev/serial/by-id/usb-ITead_Sonoff_Zigbee_3.0_USB_Dongle_Plus_24e44b60e544ed11940ad2c90a86e0b4-if00-port0";
      };
      advanced = {
        log_level = "info";
      };
    };
  };

  # Zigbee2MQTT applies ZIGBEE2MQTT_CONFIG_<KEY> env overrides on top of its
  # config (dist/util/settings.js in 2.14.x). Fails closed: without the file
  # the broker rejects the client.
  systemd.services.zigbee2mqtt.serviceConfig.EnvironmentFile =
    config.sops.templates."zigbee2mqtt.env".path;

  services.matter-server = {
    enable = true;
    port = 5580;
    logLevel = "debug";
    # Attribute set of extra CLI args (26.05 changed this from a list).
    extraArgs = { };
  };

  # Tailnet-only HTTPS for the Zigbee2MQTT frontend (websockets included; Serve
  # proxies them). Mosquitto itself is deliberately not routed: its clients are
  # ESP/Itho devices on the LAN, and a `--tls-terminated-tcp` forward would need
  # Tailscale's CA installed on each of them for nothing.
  local.nixos.tailscaleServe.routes.zigbee2mqtt = {
    httpsPort = 8445;
    target = "http://127.0.0.1:${toString config.services.zigbee2mqtt.settings.frontend.port}";
  };
}
