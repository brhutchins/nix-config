# Tailnet-only web access (hl)

| Tailnet URL                             | Service              | Loopback target                    |
| --------------------------------------- | -------------------- | ---------------------------------- |
| `https://hl.<tailnet>.ts.net/`          | Home Assistant       | `http://127.0.0.1:8123`            |
| `https://hl.<tailnet>.ts.net:8443`      | Frigate (auth UI)    | `https+insecure://127.0.0.1:8971`  |
| `https://hl.<tailnet>.ts.net:8444`      | go2rtc               | `http://127.0.0.1:1984`            |
| `https://hl.<tailnet>.ts.net:8445`      | Zigbee2MQTT          | `http://127.0.0.1:8080`            |
| `https://hl.<tailnet>.ts.net:8446`      | ESPHome dashboard    | `http://127.0.0.1:6052`            |
| `https://hl.<tailnet>.ts.net:8447`      | Deluge web           | `http://127.0.0.1:8112`            |
| `https://hl.<tailnet>.ts.net:8448`      | Homebridge UI        | `http://127.0.0.1:8581`            |
| `https://hl.<tailnet>.ts.net:8449`      | evcc (when enabled)  | `http://127.0.0.1:7070`            |
| `https://hl.<tailnet>.ts.net:8450`      | Runsten (when enabled) | `http://127.0.0.1:18082`         |

## Frigate over TLS

Two certificates, two audiences — both intentional:

| Where   | URL                                | Certificate                                     |
| ------- | ---------------------------------- | ----------------------------------------------- |
| LAN     | `https://<lan-ip>:8971`            | Frigate's self-signed, generated on first start |
| Tailnet | `https://hl.<tailnet>.ts.net:8443` | Let's Encrypt, via Tailscale Serve              |

The self-signed pair is generated into `/config/tls/` — on `hl` that is
`~/.config/frigate/tls/{privkey.pem,fullchain.pem}`, since `/config` is the
bind-mounted `~/.config/frigate` — so it is **stable across container recreates
and rebuilds** and the browser decision is one-time. It is issued with `openssl
... -days 365` and only regenerated when the files are missing, so it will pop
the warning again around a year on: delete `~/.config/frigate/tls` and restart
`podman-frigate` for a fresh one.

Frigate prefers real certs at `/etc/letsencrypt/live/frigate/{privkey.pem,fullchain.pem}`
over the self-signed pair. Mounting `tailscale cert` output (or a certbot live
directory, plus its `archive` for the symlinks) there makes the LAN port serve a
valid certificate too.

## Exit node (hl)

`hl` is also a tailnet *gateway*, so devices abroad can (a) reach the home LAN
and (b) send their internet traffic out through the NL connection:

| Requirement                     | Tailscale feature | Advertised on `hl`            |
| ------------------------------- | ----------------- | ----------------------------- |
| Reach `192.168.86.0/24`         | subnet router     | `--advertise-routes=...`      |
| Route internet traffic via NL   | exit node         | `--advertise-exit-node`       |

`modules/nixos/networking.nix` sets `services.tailscale.useRoutingFeatures =
"server"` (which makes NixOS enable IPv4/IPv6 forwarding) and passes both flags
through `services.tailscale.extraSetFlags`; the module's
`tailscaled-set.service` re-applies them at boot with `tailscale set`. No
custom unit is involved.

Advertised routes and the exit node stay **inert until approved**: the device
advertises, the tailnet policy decides. Approval is either a click in the admin
console (Machines → `hl` → *Edit route settings* / *Edit exit node*) or the
declarative equivalent below.

**Tailnet policy** (admin console → Access controls; `autogroup:owner` avoids
putting an email address in this public repo). Access is restricted to the
owner, and the first grant preserves today's behaviour — a tailnet with no
policy file is allow-all, and saving any policy with `grants` switches it to
**deny by default**, which would otherwise cut off the Serve routes above and
plain tailnet access:

```jsonc
{
  "grants": [
    // Owner -> own devices: Serve routes (443/844x), SSH, tailnet IPs.
    { "src": ["autogroup:owner"], "dst": ["autogroup:member"], "ip": ["*"] },
    // The home LAN, through hl's subnet route.
    { "src": ["autogroup:owner"], "dst": ["hl"], "ip": ["192.168.86.0/24"] },
    // Internet egress through hl's exit node.
    { "src": ["autogroup:owner"], "dst": ["autogroup:internet"], "ip": ["*"] }
  ],
  "autoApprovers": {
    "routes": { "192.168.86.0/24": ["autogroup:owner"] },
    "exitNode": ["autogroup:owner"]
  }
}
```

**Client side** (opt-in per device, nothing is pinned in this repo):

```sh
# macOS/Linux CLI: use hl as exit node, keep the local Wi-Fi LAN reachable
tailscale set --exit-node=hl --exit-node-allow-lan-access
tailscale set --exit-node=                      # back to normal routing
```

The Tailscale macOS app and the iOS/Android apps use the same setting (*Exit
nodes* in the menu). nix-darwin's `services.tailscale` only exposes `package`
and `overrideLocalDns`, so there is no declarative knob for it.

**Checks and gotchas**

```sh
# on hl
sysctl net.ipv4.conf.all.forwarding net.ipv6.conf.all.forwarding   # 1
sudo tailscale debug prefs | jq '.AdvertiseRoutes, .AdvertiseExitNode'
```

- A fresh login must pass the flags too: `sudo tailscale up
  --advertise-routes=192.168.86.0/24 --advertise-exit-node`. `tailscaled-set`
  runs `tailscale set` once at boot, which is a no-op while the node is
  `NeedsLogin`.
- Exit-node throughput is bounded by `hl`'s CPU and the WireGuard MTU (~1280),
  not by the Ziggo uplink (~1.28 Gbit/s up).
- mDNS/Avahi names (`.local`) don't cross the tailnet: use IPs or MagicDNS
  names for LAN hosts.
- `/mnt/nas` (NFS) is latency-sensitive and slow over WAN; use SSH/SFTP for
  bulk transfers.
- An exit node is all-or-nothing per device — there is no per-app split
  tunnelling.
