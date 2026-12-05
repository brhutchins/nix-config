# Home Assistant, the custom Tuiss2HA component and ESPHome.
# Coordinates and camera IPs are non-secret PII kept in the repo for now.
{ config, pkgs, ... }:

let
  tuiss2ha = pkgs.buildHomeAssistantComponent rec {
    owner = "pink88";
    domain = "tuiss2ha";
    version = "1.6.0";

    src = pkgs.fetchFromGitHub {
      owner = owner;
      repo = "Tuiss2HA";
      rev = version;
      sha256 = "sha256-xRjJVNhIDX8rQvTsY7t/bx5e7uR0d8B9LrtIMLeN494=";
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
    openFirewall = true;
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
