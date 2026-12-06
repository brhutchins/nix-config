# Networking concern: NetworkManager, Avahi, Tailscale (autoconnect from the
# node state persisted in /var/lib/tailscale; no auth key is stored in the
# repo), the NAS NFS mount and the firewall/port list.
{ pkgs, ... }: {
  networking.networkmanager.enable = true;

  services.avahi = {
    enable = true;
    openFirewall = true;
    # 26.11 moved the old top-level `ipv4`/`ipv6`/`publish.*` options into
    # `settings` (avahi-daemon.conf keys). Publishing is off in Avahi's own
    # defaults, hence the explicit `disable-* = false`.
    settings = {
      server = {
        use-ipv4 = true;
        use-ipv6 = true;
      };
      publish = {
        disable-publishing = false;
        disable-user-service-publishing = false;
        publish-addresses = true;
      };
    };
  };

  fileSystems."/mnt/nas" = {
    device = "192.168.86.40:/Media";
    fsType = "nfs";
    options = [ "x-systemd.automount" "noauto" "nfsvers=4.2" ];
  };

  # `hl` is a gateway on the tailnet: it advertises the home LAN as a subnet
  # route and itself as an exit node.
  services.tailscale = {
    enable = true;
    # Enables IPv4/IPv6 forwarding (net.ipv4.conf.all.forwarding) for routing.
    useRoutingFeatures = "server";
    # Re-applied at boot by the module's `tailscaled-set.service` as
    # `tailscale set` (idempotent, no re-authentication). Advertised routes and
    # the exit node still need approval in the admin console, or `autoApprovers`
    # in the tailnet policy.
    extraSetFlags = [
      "--advertise-routes=192.168.86.0/24"
      "--advertise-exit-node"
    ];
  };

  systemd.services.tailscale-autoconnect = {
    description = "Automatic connection to Tailscale";

    # make sure tailscale is running before trying to connect to tailscale
    after = [ "network-pre.target" "tailscale.service" ];
    wants = [ "network-pre.target" "tailscale.service" ];
    wantedBy = [ "multi-user.target" ];

    # set this service as a oneshot job
    serviceConfig.Type = "oneshot";

    # have the job run this shell script
    script =
      let
        tailscale = pkgs.tailscale;
        jq = pkgs.jq;
      in
      ''
        # Wait for tailscaled to answer and settle. Restored node state (in
        # /var/lib/tailscale) brings the node to Running on its own.
        status=""
        for _ in $(seq 1 60); do
          status="$(${tailscale}/bin/tailscale status --json 2>/dev/null | ${jq}/bin/jq -r '.BackendState // empty')"
          case "$status" in
            Running) exit 0 ;;
            NeedsLogin|NoState) break ;;
          esac
          sleep 1
        done

        # No stored credentials: registering a new node is a manual step, so
        # fail visibly instead of looking for a key. Run interactively and
        # approve the login in a browser:
        #
        #   sudo tailscale up --advertise-routes=192.168.86.0/24 \
        #     --advertise-exit-node
        #
        # The flags must be passed here too: `tailscaled-set` only re-applies
        # extraSetFlags once the node is Running, so on a fresh login without
        # them the LAN route and exit node would not be advertised at all.
        case "$status" in
          NeedsLogin|NoState)
            echo "tailscale needs login (state: $status); run 'sudo tailscale up' manually" >&2
            exit 1 ;;
          *)
            echo "tailscaled did not reach Running (state: ''${status:-unknown})" >&2
            exit 1 ;;
        esac
      '';
  };

  # Enable container name DNS for non-default Podman networks.
  # https://github.com/NixOS/nixpkgs/issues/226365
  networking.firewall.interfaces."podman+".allowedUDPPorts = [ 53 ];
  # Frigate (podman bridge) -> MQTT broker. Bridge only, not the LAN.
  networking.firewall.interfaces."podman+".allowedTCPPorts = [ 1883 ];

  networking.nftables.enable = false;
  # Open ports in the firewall.
  networking.firewall = {
    allowedTCPPorts = [
      80
      1883
      1984
      34075
      34940
      36106
      39565
      48933
      5002
      5353
      8080
      8082
      8086
      8090
      8123
      8554
      8971
      10443
    ];
    # 8971 stays open: Frigate is deliberately reachable on the LAN with its
    # self-signed certificate. Tailnet devices use the Tailscale Serve route,
    # and 5000 (unauthenticated API) is loopback-only.
    allowedTCPPortRanges = [
      { from = 21063; to = 21066; }
      { from = 6881; to = 6889; }
    ];
    allowedUDPPorts = [
      5353
    ];
  };
  # TEMPORARILY DISABLED: the port list above is inert while this is off, as in
  # the channel-based conf.nix. Re-enable only after closing these gaps:
  #   - podman+ -> host 8554 (Frigate restreams from go2rtc on the LAN IP)
  #   - ESPHome dashboard 6052 (openFirewall defaults to false)
  #   - Homebridge HAP ports (host networking)
  #   - Matter/IPv6 commissioning
  # MQTT (1883) is LAN-reachable while this is off, but requires authentication.
  networking.firewall.enable = false;
  networking.firewall.trustedInterfaces = [ "tailscale0" ];
}
