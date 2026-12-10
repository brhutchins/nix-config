# Home Assistant, the custom Tuiss2HA component and ESPHome.
# Coordinates and camera IPs are non-secret PII kept in the repo for now.
{ config, pkgs, ... }:

let
  # Must track the HA release in nixpkgs: 1.17.x is the first series built
  # against bleak 3 / bleak-retry-connector 4, which HA 2026.11 ships.
  tuiss2ha = pkgs.buildHomeAssistantComponent rec {
    owner = "pink88";
    domain = "tuiss2ha";
    version = "1.17.2";

    src = pkgs.fetchFromGitHub {
      owner = owner;
      repo = "Tuiss2HA";
      rev = version;
      sha256 = "sha256-mw1IqflypJYvcHbvShX45Prv5O+vgQoxRaYosFNsurI=";
    };

    # Use the exact Python package set home-assistant is built with, so the
    # component and HA can never drift onto different interpreters.
    propagatedBuildInputs = with pkgs.home-assistant.python3Packages; [
      bleak
      bleak-retry-connector
    ];
  };
in
{
  services.home-assistant = {
    enable = true;
    # 26.11 replaced `openFirewall` with `openFirewallForComponents`, which no
    # longer covers the UI port (it is not knowable at eval time). The firewall
    # is off on hl anyway; see modules/nixos/networking.nix.
    # Receives HA's own Python package set.
    extraPackages = ps: with ps; [
      aionut
      aiohomekit
      brother
      getmac
      gtts
      pyipp
      python-otbr-api
    ];
    extraComponents = [
      "apple_tv"
      "atag"
      "bluetooth"
      "dsmr"
      "ecovacs"
      "esphome"
      "default_config"
      "frontend"
      "goodwe"
      "google_wifi"
      "home_connect"
      "homekit"
      "homewizard"
      "image_upload"
      "matter"
      "met"
      "mqtt"
      "onboarding"
      "peblar"
      "person"
      "reolink"
      "ring"
      "samsungtv"
      "usb"
      "switchbot"
      "xiaomi_miio"
      "zha"
    ];
    customComponents = with pkgs.home-assistant-custom-components; [
      frigate
      nest_protect
      tuiss2ha
    ];
    config = {
      default_config = { };
      homeassistant = {
        name = "Home";
        unit_system = "metric";
        latitude = "53.223597";
        longitude = "6.541058";
        elevation = "2";
        time_zone = "Europe/Amsterdam";
        country = "NL";
        currency = "EUR";
      };
      frontend = { };
      # Tailscale Serve terminates TLS on loopback and forwards the client IP in
      # X-Forwarded-For. Home Assistant answers 400 Bad Request to XFF from a
      # proxy it does not trust (components/http/forwarded.py), so the tailnet
      # URL is unusable without this, while the plain LAN URL keeps working.
      # Trusting 127.0.0.1 also makes login rate limiting and ip_ban see real
      # client IPs instead of the proxy's.
      http = {
        # 26.11 no longer pins this in the module (it cannot be derived at
        # eval time), so state it here: the Serve route below reads it back.
        server_port = 8123;
        use_x_forwarded_for = true;
        trusted_proxies = [ "127.0.0.1/32" ];
      };
      mobile_app = { };
      "automation ui" = "!include automations.yaml";
      "script ui" = "!include scripts.yaml";
      logger = {
        default = "info";
      };
      zeroconf = { };
    };
  };

  services.esphome.enable = true;

  # Tailnet-only HTTPS in front of both UIs.
  local.nixos.tailscaleServe.routes = {
    home-assistant = {
      # 443: the hub is the one thing worth an unported URL.
      target = "http://127.0.0.1:${toString config.services.home-assistant.config.http.server_port}";
    };
    esphome = {
      httpsPort = 8446;
      target = "http://127.0.0.1:${toString config.services.esphome.port}";
    };
  };
}
