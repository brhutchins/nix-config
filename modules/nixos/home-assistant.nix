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
  # nixos-26.11 still ships HA 2026.11.3, which is affected by the orjson
  # advisory. 2026.12.2 (replacing orjson with meteorjson) is on nixpkgs
  # master, which the unstable input tracks; borrow the whole HA stack from
  # there so HA, custom components and buildHomeAssistantComponent all use the
  # same Python package set. Drop this overlay once nixos-26.11 catches up.
  nixpkgs.overlays = [
    (final: prev: {
      home-assistant = final.unstable.home-assistant;
      buildHomeAssistantComponent = final.unstable.buildHomeAssistantComponent;
      home-assistant-custom-components =
        final.unstable.home-assistant-custom-components.extend (
          self: super: {
            # nest_protect 0.5.0's tests still use the deprecated DeviceInfo
            # mapping API, which HA 2026.12 reports as an error. Switch the
            # tests to attribute access / as_dict(); production code is clean.
            nest_protect = super.nest_protect.overrideAttrs (old: {
              postPatch = (old.postPatch or "") + ''
                substituteInPlace tests/test_lock.py \
                  --replace-fail 'entity.device_info.items()' \
                    'entity.device_info.as_dict().items()'
                substituteInPlace tests/test_entity.py \
                  --replace-fail 'device_info["connections"]' 'device_info.connections' \
                  --replace-fail 'device_info["identifiers"]' 'device_info.identifiers' \
                  --replace-fail 'device_info["name"]' 'device_info.name' \
                  --replace-fail 'device_info["model"]' 'device_info.model' \
                  --replace-fail 'device_info["sw_version"]' 'device_info.sw_version' \
                  --replace-fail 'device_info["hw_version"]' 'device_info.hw_version' \
                  --replace-fail 'device_info["suggested_area"]' 'device_info.suggested_area' \
                  --replace-fail 'device_info["configuration_url"]' 'device_info.configuration_url'
                substituteInPlace tests/test_safety_summary.py \
                  --replace-fail 'sensor.device_info["identifiers"]' 'sensor.device_info.identifiers' \
                  --replace-fail 'sensor.device_info["name"]' 'sensor.device_info.name'
              '';
            });
          }
        );
    })
  ];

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
        # The meter-snapshot automations live in a package: packages merge
        # list-wise into `automation`, and the automation config validator
        # collects every `automation*` key, so these merge with the
        # UI-managed `automation ui` include below instead of replacing
        # automations.yaml.
        # Package names must pass HA's slug validator, which rejects hyphens
        # ("invalid slug meter-snapshot (try meter_snapshot)") and drops the
        # whole package — hence the underscore here.
        packages.meter_snapshot.automation = [
          {
            alias = "Meter snapshot";
            # Daily at 00:05, plus on every HA start so a reboot around the
            # year boundary cannot skip the evidence row. The wait_template
            # covers the start case: entities restored after a restart may
            # still be unknown/unavailable until the P1 integration polls,
            # and a row of `unavailable` values would be worthless evidence.
            # It passes instantly on the daily trigger. A duplicate row when
            # both triggers fire close together is harmless — bracketing
            # rows are the point.
            triggers = [
              {
                trigger = "time";
                at = "00:05:00";
              }
              {
                trigger = "homeassistant";
                event = "start";
              }
            ];
            actions = [
              {
                wait_template = "{{ states('sensor.p1_meter_energy_import_tariff_1') not in ['unknown', 'unavailable'] }}";
                timeout = "00:10:00";
                continue_on_timeout = false;
              }
              {
                action = "shell_command.meter_snapshot";
              }
            ];
          }
          {
            # A silent HomeWizard dropout is exactly the failure a daily
            # snapshot cannot show. persistent_notification needs no device
            # name; add a mobile_app notify target here once one is known.
            alias = "P1 meter unavailable";
            triggers = [
              {
                trigger = "state";
                entity_id = "sensor.p1_meter_energy_import";
                to = "unavailable";
                "for" = {
                  hours = 1;
                };
              }
            ];
            actions = [
              {
                action = "persistent_notification.create";
                data = {
                  notification_id = "p1_meter_unavailable";
                  title = "P1 meter unavailable for over an hour";
                  message = "sensor.p1_meter_energy_import has been unavailable for over an hour — check the HomeWizard P1 meter.";
                };
              }
            ];
          }
        ];
      };
      # Append the P1 meter's own cumulative registers (the numbers a human
      # would write down, relayed by the meter — not live power and not a
      # computed estimate) to a CSV under the config dir, not to the
      # recorder: the recorder purges after ~10 days, so it cannot hold
      # year-boundary evidence. The config dir is /var/lib/hass here (not
      # /config as in a container install) and is the one path HA's systemd
      # unit may write (ReadWritePaths), so no allowlist is needed.
      # Templates render before bash sees the string, so the nested quotes
      # are harmless. The bash -c wrapper is load-bearing, not decorative:
      # HA's shell_command handler renders the template and then execs the
      # result directly (create_subprocess_exec after shlex.split, no shell)
      # whenever the command contained a template, so a bare compound
      # command (`mkdir ...; [ -s ... ] || printf ... > ...; echo ... >> ...`)
      # would be passed as literal arguments to mkdir and never run.
      #
      # Columns: snapshot time (with UTC offset), import t1/t2/total,
      # export t1/t2/total, gas, and a gas-reading timestamp — gas only
      # refreshes every few minutes, so that column is what documents the
      # reading as fresh rather than stuck. It uses the register's own
      # `timestamp` attribute when the entity exposes one; the current
      # HomeWizard external-gas entity does not (the underlying library has
      # the value, HA does not surface it), so it falls back to when HA last
      # reported the gas sensor, and to empty while that sensor is
      # unavailable. See docs/server/meter.md.
      #
      # The mkdir/header guard makes the command self-contained: the file
      # and its header are created on first run, and stay untouched after.
      shell_command.meter_snapshot =
        let
          file = "${config.services.home-assistant.configDir}/evidence/meter.csv";
          header = "timestamp,import_t1_kwh,import_t2_kwh,import_total_kwh,export_t1_kwh,export_t2_kwh,export_total_kwh,gas_m3,gas_reading_timestamp";
          row = "{{ now().strftime('%Y-%m-%dT%H:%M:%S%z') }},{{ states('sensor.p1_meter_energy_import_tariff_1') }},{{ states('sensor.p1_meter_energy_import_tariff_2') }},{{ states('sensor.p1_meter_energy_import') }},{{ states('sensor.p1_meter_energy_export_tariff_1') }},{{ states('sensor.p1_meter_energy_export_tariff_2') }},{{ states('sensor.p1_meter_energy_export') }},{{ states('sensor.gas_meter_gas') }},{{ state_attr('sensor.gas_meter_gas', 'timestamp') or (states.sensor.gas_meter_gas.last_reported.strftime('%Y-%m-%dT%H:%M:%S%z') if states('sensor.gas_meter_gas') not in ['unknown', 'unavailable'] else '') }}";
          script =
            "mkdir -p ${config.services.home-assistant.configDir}/evidence; "
            + "[ -s ${file} ] || printf '%s\\n' '${header}' > ${file}; "
            + "echo '${row}' >> ${file}";
        in
        "bash -c \"${script}\"";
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

  # shell_command execs `bash` by name, but the home-assistant module sets
  # the service PATH to only the binaries its components need (empty here:
  # no go2rtc/picotts/ping), so calls fail with "No such file or directory:
  # 'bash'". Put bash (and coreutils, for the script's mkdir) on PATH.
  systemd.services.home-assistant.path = with pkgs; [
    bash
    coreutils
  ];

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
