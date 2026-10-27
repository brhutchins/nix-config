---
name: pi-auth
description: Author or repair Pi provider credentials in ~/.pi/agent/auth.json and match them to a nono credential route. Use when a provider fails authentication inside or outside the nono sandbox, when adding a new API-key provider, or when a model is missing from /model.
---

# Pi provider credentials

`~/.pi/agent/auth.json` is user state, not Nix-managed. Pi rewrites it on
`/login` and `/logout`, and a stored entry outranks the environment, which is
what makes sandbox auth subtle.

## Resolution order

Pi resolves credentials in this order:

1. runtime `--api-key`
2. stored `auth.json` credential
3. `models.json` provider `apiKey`
4. provider environment variable or ambient cloud credentials

Inside nono the provider environment variable is a per-session phantom token
injected by the proxy. Because step 2 beats step 4, an `auth.json` entry that
does not consult the environment breaks sandboxed requests even though the
variable is set.

## Required shape for a routed provider

```json
{
  "<provider-id>": {
    "type": "api_key",
    "key": "!sh -c 'printenv <ENV_VAR> || security find-generic-password -s nono -a <ENV_VAR> -w'"
  }
}
```

- A leading `!` means "run this command and use its stdout". Pi runs it on first
  use and caches the output for the process lifetime. Empty output, a nonzero
  exit, or a timeout leaves the key unresolved until Pi restarts.
- `printenv` first: inside nono it returns the phantom token the proxy accepts;
  outside nono it fails and the keychain fallback supplies the real key.
- A plaintext key, or a bare `!security …` command, outranks the env var and
  fails inside the sandbox (`security` is denied). Replace it with the shape
  above.
- API-key entries use `"type": "api_key"`. OAuth entries have a different shape
  (`access` / `refresh` / `expires`) — never convert or rewrite those.
- `/login` can replace an entry with a plaintext key. The `nono-auth`
  extension rewrites plaintext keys for routed providers automatically (at
  session start, before each turn, on auth.json changes, and via `/nono-auth`),
  but only when the route's service name matches the provider id (see below).
  Automatic passes only run inside nono: an unsandboxed `PI_NO_SANDBOX=1`
  session keeps the key that `/login` stored (which works without a proxy) and
  is normalized on the next sandboxed start, or immediately with `/nono-auth`.
  Existing `!command` entries and OAuth credentials are left alone.

## Read and edit without leaking secrets

`auth.json` may hold plaintext keys for providers that were never converted.
Never dump the file (`cat`, `jq .`, a whole-file read). Inspect shape only:

```sh
jq 'to_entries | map({provider: .key, type: .value.type})' ~/.pi/agent/auth.json
```

Apply edits with a targeted `jq` written to a temp file and `mv`'d into place,
then report only provider names — never `.key` values.

## Store the real key

The proxy reads it from the login keychain, service `nono`, account
`<ENV_VAR>`:

```sh
security add-generic-password -U -s nono -a <ENV_VAR> -w
```

`-w` with no value prompts, so the secret stays out of shell history and argv.
Run this on the host, outside nono; keychain access is denied inside the
sandbox. Do not echo or print the value. `printenv <ENV_VAR>` inside nono is
safe — it is the phantom token, not the real key.

## Routes

Phantom injection only happens for providers the active nono profile routes.
The base `~/.config/nono/profiles/pi.json` is Nix-managed and read-only;
personal routes belong in the user-owned overlay
`~/.config/nono/profiles/pi-local.json`, which the `pi` wrapper uses
automatically:

```json
{
  "extends": "pi",
  "meta": { "name": "pi-local" },
  "network": {
    "credentials": ["<service>"],
    "custom_credentials": {
      "<service>": {
        "upstream": "https://api.example.com/v1",
        "credential_key": "<ENV_VAR>",
        "env_var": "<ENV_VAR>",
        "inject_header": "Authorization",
        "credential_format": "Bearer {}"
      }
    }
  }
}
```

- `credential_key` is the keychain account (the same string as `env_var` here).
- The route's service name is matched to the Pi provider id exactly, or with
  `_` and `-` treated as interchangeable (`opencode_go` -> `opencode-go`). A
  route named differently from the provider id will not be rewritten
  automatically; see `/nono-auth` output and fix the entry by hand or rename
  the service.
- `upstream` must be HTTPS; only requests under that origin/path are proxied
  and injected.
- One route validates one inbound auth shape: `Authorization: Bearer` or
  `x-api-key`, not both. Anthropic-format models do not authenticate through a
  Bearer route.
- Validate and inspect:
  `nono profile validate ~/.config/nono/profiles/pi-local.json` and
  `nono profile show pi-local`.
- `~/.config/nono/profiles` is read-only inside nono. Do not hand-edit it from a
  session. Either write the complete proposed profile to
  `~/.config/nono/profile-drafts/<name>.json` (writable) and ask the user to run
  `nono profile promote <name>` outside the sandbox, or give the user the exact
  edit. Relaunch `pi` afterwards.
- Never edit the store path behind `pi.json`/`pi-local`, and never promote a
  draft over the base `pi` profile. If the routes are Nix-managed on this host,
  change `home-manager/modules/tools/pi/default.nix` and rebuild instead.

## Verify

Inside the sandbox:

```sh
/nono-auth                                       # force a rewrite pass and report
pi auth check --provider <provider-id> --json   # ready | not_ready | invalid
printenv <ENV_VAR>                              # nono_<hex> phantom, safe
nono audit list --command pi                    # proxied request after a test call
```

Avoid `pi auth print-api-key` and `pi auth print-bearer-token`: they write the
resolved credential to stdout. Inside nono that value is only the phantom
token, but never run them on the host.

## Mixed sandboxed and unsandboxed sessions

Both kinds can run at once against the same `auth.json`: the sandboxed session
resolves the phantom token, the unsandboxed session resolves the `nono` keychain
item, and both use the same provider account and quota. Two consequences:

- Pi caches a `!command` key for the process lifetime. A running unsandboxed
  session keeps the key it resolved first; restart it after rotating the
  keychain item.
- A `/login` in either session writes a literal key. A running sandboxed
  session's watcher rewrites it to the phantom form, so the unsandboxed side
  then resolves from the keychain — store the new key there before relying on
  it in either session.

## models.json

Custom (non-built-in) providers also need a `models.json` entry (`baseUrl`,
`api`, `models`). Auth still resolves in the order above, so keep the key
command in `auth.json`, not in `models.json`: a `models.json` `apiKey` with
`$ENV_VAR` interpolation has no keychain fallback and is outranked by any
`auth.json` entry.

## OAuth and non-API-key providers

- **OAuth** (GitHub Copilot, Claude Pro/Max, ChatGPT/Codex): Pi owns the flow
  and stores `type: "oauth"` credentials (access / refresh / expires) in
  `auth.json`; never convert one to `api_key`. Refresh and model-catalog calls
  go out over direct HTTPS, and `auth.json` is writable, so these work inside
  nono. But the live token is plaintext in the sandbox — the agent can read
  `auth.json` — and there is no phantom protection for OAuth. Device-flow
  browser opens are checked against `open_urls.allow_origins` (`github.com` is
  allowed); an enterprise domain must be opened manually or added to the
  profile.
- **`gh` / `gh copilot`**: core `gh` reads work when the profile enables the
  `github_api` route (`sandbox.githubRead`): `GH_TOKEN` is a phantom, the proxy
  injects a fine-grained read-only PAT, and `GH_CONFIG_DIR` points at
  `~/.pi/agent/gh` so `~/.config/gh` stays unreadable. That covers `gh pr
  view/diff/list/files/checks`, `gh issue view`, GET `gh api`, and Plannotator
  PR review with `--no-local` (the default local checkout needs git
  credentials). `gh pr checkout`, git push and gh extensions (`gh copilot`)
  still need real git credentials or the gh data dir and stay unsandboxed. The
  PAT's scopes are the capability boundary — keep it read-only and repo-limited.
- **Non-Bearer static keys**: `inject_mode` supports `header`, `url_path`,
  `query_param` and `basic_auth`, with `inject_header`, `query_param_name` and
  `credential_format`; a route injects one credential shape. The `nono-auth`
  extension handles these the same as Bearer routes (it only needs `env_var` and
  `credential_key`).
- **Ambient cloud credentials** (Bedrock, Vertex): denied by the base profile
  (`~/.aws`, gcloud config) and not routed; don't sandbox those workloads.

## Do not

- Put keys in shell profiles, `settings.json`, `models.json`, the Nix config, or
  a skill file.
- Grant keychain or `~/.ssh` access to the sandbox to make a command work; fix
  the credential source instead.
- Print resolved keys, keychain values, or full `auth.json` contents.
