# Web search (SearXNG + DeGoog + ketch)

ketch can query self-hosted search instances instead of paid backends. SearXNG
stays the default aggregator; DeGoog is an additive, reversible second backend
whose selling point is **per-engine transports** (headless browser, real
Firefox, FlareSolverr) for engines SearXNG's single global `curl_cffi` profile
cannot get past. Both run natively (no container) as launchd daemons.

SearXNG:

- **Work laptop:** loopback `127.0.0.1:9443`, JSON API only.
  `local.tools.pi.searxngUrl` points ketch at it.
- **Personal desktop:** loopback with the web UI plus the JSON API, exposed over
  the tailnet by Tailscale Serve as a `/searxng` path mount on 443 (shared with
  Atuin sync). Tailnet clients point ketch at
  `https://<host>.<tailnet>.ts.net/searxng`.

`modules/darwin/searxng.nix` runs `searxng-run` as a launchd daemon. The
`server.secret_key` is generated on first start into
`~/.config/searxng/secret` (substituted into a store-rendered settings
template), so no secret is written to the Nix store. Configure per host with
`local.darwin.searxng` — see `hosts/macmini.nix` and `hosts/work.nix`.

DeGoog (`modules/darwin/degoog.nix`, package in `packages/degoog/`):

- **Work laptop:** loopback `127.0.0.1:9444` (JSON/UI).
  `local.tools.pi.degoogUrl` points ketch at it. The Zscaler CA is passed via
  `extraEnvironment` so its outbound engines work.
- **Personal desktop:** loopback `127.0.0.1:4444`, exposed over the tailnet by
  Tailscale Serve as a `/degoog` path mount on 443. Tailscale Serve strips the
  mount path before proxying, so the Serve target re-adds it
  (`http://127.0.0.1:4444/degoog`) to match `DEGOOG_BASE_URL`'s path; tailnet
  clients point ketch at `https://<host>.<tailnet>.ts.net/degoog`.

The settings password is generated on first start into
`~/.config/degoog/settings-password` (0600); all mutable state lives under
`~/.config/degoog/data` (`DEGOOG_DATA_DIR`). DeGoog ships with **zero engines**,
so first run needs the web UI wizard to install engines and assign transports —
that part is not declarative. ketch is configured with `KETCH_BACKEND`
(`searchBackend`, default `auto`, which prefers the self-hosted instances) plus
whichever of `KETCH_SEARXNG_URL`/`KETCH_DEGOOG_URL` are set; A/B them with
`ketch search --multi=searxng,degoog`.
