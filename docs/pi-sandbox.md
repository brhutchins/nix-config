# Sandboxed Pi (nono)

On the personal hosts `pi` is a wrapper that runs the real Pi binary under
[nono](https://nono.sh). Seatbelt (macOS) / Landlock (Linux) enforces the policy
before Pi starts: only the working directory, `~/.pi` and `~/.plannotator` are
writable, keychains and `~/.ssh` stay denied, and every provider request
carries a per-session phantom token. The work host keeps the plain,
unsandboxed binary.

```sh
pi                      # sandboxed, with --rollback snapshots
PI_NO_SANDBOX=1 pi      # escape hatch: run Pi directly, no sandbox
nono audit list --command pi
nono rollback list
```

Launch from a repository, not `$HOME`: `workdir` is read-write, so a session
started in `$HOME` can write anywhere in the home directory (credential
directories remain denied).

Plannotator runs inside the sandbox too: `~/.plannotator` (config, drafts, plan
history) is writable, and its review server is pinned to ports 19432-19441 via
`PLANNOTATOR_PORT` — nono denies `listen()` unless the port is granted, and a
small range keeps concurrent sessions working. Unsandboxed sessions keep their
random port.

Nix works inside the sandbox: the profile includes the `nix_runtime` group and
grants connect-only access to the system daemon socket (`filesystem.unix_socket`
for `/private/var/run/nix-daemon.socket` on macOS), so `nix build`, `nix shell`,
`nix run` and flake fetches behave as they do outside it. Pure eval alone does
not need this; anything touching the store does.

## Grants

The base profile is generated at `~/.config/nono/profiles/pi.json` by
`home-manager/modules/tools/pi` — do not edit it by hand, and do not run
`nono profile init/promote` against it (the store symlink is read-only).
Extra access is granted in one of three ways:

1. **One-off session** (wrapper detects `NONO_CAP_FILE` and does not re-wrap):

   ```sh
   nono run --allow-cwd --profile pi-local --read ~/other-repo -- pi
   nono run --allow-cwd --profile pi-local --allow ~/scratch -- pi
   ```

   Use `--read-file` / `--allow-file` for a single file.
2. **`pi-local` overlay** — `~/.config/nono/profiles/pi-local.json` extends the
   managed `pi` profile and is seeded on activation only if missing. It is
   user-owned, so nono's "save suggestions" prompt and `nono profile promote`
   can write to it; add durable grants to its `filesystem.read` /
   `filesystem.allow` arrays. The wrapper uses it automatically when present.
3. **Declarative per-host** — `local.tools.pi.sandbox.readPaths` (read-only) or
   `allowPaths` (read-write) in a machine file, e.g.
   `home-manager/machines/darwin-personal.nix`; rebuild to apply.

Use `nono why --self --path <path> --op read` inside a session to diagnose a
denial. The nono Pi extension adds this guidance to the model's context and a
`/nono-status` command.

## Credentials

Pi's provider keys are injected by nono's L7 proxy: the sandbox only sees
`OPENCODE_API_KEY` / `NEURALWATT_API_KEY` / `DEEPSEEK_API_KEY` set to a phantom
token, and nono swaps in the real key from the `nono` keychain service when the
request reaches the provider.

`auth.json` stays user-owned; Nix does not rewrite it. A stored key outranks the
provider env var, so each routed provider needs an entry that resolves the
phantom env var first and falls back to the keychain outside the sandbox (so
`PI_NO_SANDBOX=1 pi` still works):

```json
{
  "<provider>": {
    "type": "api_key",
    "key": "!sh -c 'printenv <ENV_VAR> || security find-generic-password -s nono -a <ENV_VAR> -w'"
  }
}
```

A plaintext key or a bare `!security …` command wins over the env var and breaks
inside the sandbox. The `nono-auth` extension enforces the shape for routed
providers: it reads the enabled `custom_credentials` routes from `pi.json` and
`pi-local.json` (service name matched to the provider id, with `_` and `-`
interchangeable), and rewrites plaintext keys at session start, before each
turn, on `auth.json` changes, or via `/nono-auth`. It leaves existing
`!command` entries and OAuth credentials untouched, so a hand-written
`!security …` command must include the env-first step itself.

Automatic passes only run inside nono. An unsandboxed instance on the same host
(`PI_NO_SANDBOX=1 pi`) keeps whatever key `/login` stored, so it still works
without a proxy; the next sandboxed session (or `/nono-auth`) normalizes the
entry. Hosts without the sandbox do not install the extension, and after a
rewrite `PI_NO_SANDBOX=1 pi` resolves through the `nono` keychain, so the real
key must be stored there.

Sandboxed and unsandboxed sessions can run at the same time: both read the same
`auth.json`, the sandboxed one resolves the phantom token, the unsandboxed one
falls back to the `nono` keychain, and both share the provider account and its
quota. Pi caches a `!command` key for the process lifetime, so restart a running
unsandboxed session to pick up a rotated keychain item; and a `/login` in either
session is rewritten by a running sandboxed session's watcher, after which the
unsandboxed side resolves from the keychain.

Store each real key once under nono's keychain service:

```sh
security add-generic-password -U -s nono -a <ENV_VAR> -w
```

Inside nono a route validates one inbound auth shape. The configured routes
accept `Authorization: Bearer` (the `openai-completions` format used by the
default `opencode-go` / `deepseek-v4.1-flash` model). `opencode-go` models that
speak the `anthropic-messages` format (`x-api-key`) are not reachable through
the phantom route yet.

## GitHub access (read-only)

With `local.tools.pi.sandbox.githubRead = true` (set on the personal hosts) the
profile routes `https://api.github.com` through a fine-grained GitHub token, so
`gh` can read pull requests, issues and checks inside the sandbox. The token
never enters the sandbox: nono injects it at the proxy, and `gh` only sees the
per-session phantom in `GH_TOKEN`. `GH_CONFIG_DIR` points at
`~/.pi/agent/gh`, so the real `~/.config/gh` (and any token stored there) stays
unreadable.

Create a **fine-grained PAT with read-only permissions** (Contents, Pull
requests, Issues, Metadata — limited to the repos you need) and store it once:

```sh
security add-generic-password -U -s nono -a GH_TOKEN -w
```

The route injects the token for any `api.github.com` request, so the PAT's
scopes are the capability boundary — a read-only token means no comments,
merges or pushes even though `gh` could attempt them. Works inside the sandbox:
`gh pr view/diff/list/files/checks`, `gh issue view/list`, `gh api` GET calls,
and Plannotator's `/plannotator-review <PR URL> --no-local` (the default local
checkout needs git credentials). Still unavailable: `gh pr checkout` and private
git fetches, `git push`, commit signing, and `gh extensions` such as `gh copilot`
(the gh data directory is denied; use Pi's native `github-copilot` provider
instead). For GitHub Enterprise, add a separate route for the enterprise API
host and its origin.

## Not available inside the sandbox

These are credential denials, not network denials — the sandbox has outbound
network, but not the secrets these tools need:

- Private git remotes, `git fetch`/`git push` and commit signing: the keychain
  token and `~/.ssh` are denied. Local git operations and public HTTPS clones
  work; use `git commit --no-gpg-sign`.
- `gh pr checkout`, gh extensions (`gh copilot`), and any authenticated GitHub
  operation outside `api.github.com` (the read-only route above only covers the
  REST/GraphQL API).
- Any other keychain-backed CLI (`aws-vault`, credential helpers, …).

Do PR reviews, pushes and signed commits in an unsandboxed session
(`PI_NO_SANDBOX=1 pi`) or on a host without the sandbox.

## OAuth providers

OAuth providers (GitHub Copilot, Claude Pro/Max, ChatGPT/Codex) do not use
phantom routes: Pi runs the device/OAuth flow itself, stores `type: "oauth"`
credentials with a refresh token in `auth.json`, and refreshes them over direct
HTTPS. The `nono-auth` extension deliberately leaves those entries alone. This
works inside the sandbox — `auth.json` is writable and non-routed traffic is not
blocked — but the live access token sits inside the sandbox, where the agent can
read it. There is no phantom-token protection for OAuth, so treat a work
Copilot/Claude token as accessible to the sandboxed agent.

Use Pi's native `github-copilot` provider rather than `gh copilot` inside the
sandbox: the gh extension data directory is denied, and the Copilot token
exchange is a separate credential flow (the read-only GitHub route above only
covers `api.github.com` reads, and the PAT may not carry Copilot access). Run
`gh copilot` unsandboxed, or on the work host where the sandbox is off. For
GitHub Enterprise, the device-login verification URL belongs to the enterprise
domain; open it manually (or extend `open_urls.allow_origins` in the module).

Static API keys that need a non-Bearer shape are still routable: nono supports
`inject_mode` header/url_path/query_param/basic_auth with `inject_header`,
`query_param_name` and `credential_format`. One route injects one credential
shape. Ambient cloud credentials (Bedrock, Vertex) are denied by the base
profile (`~/.aws`, gcloud config) and are not routed.
