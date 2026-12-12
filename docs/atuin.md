# Atuin sync + AI

Private values live under `[atuin]` in `~/.config/nix-config/private.toml`.
The file is per-host local config (not just secrets), so each machine points at
its own endpoints:

| Section / key            | Used by        | Notes                                                                 |
| ------------------------ | -------------- | --------------------------------------------------------------------- |
| `[atuin.sync] address`   | clients        | Sync server URL. Omit on hosts that don't sync (e.g. the work host).  |
| `[atuin.ai.client] endpoint` | clients    | AI bridge URL for this host's CLI.                                    |
| `[atuin.ai.client] key`  | clients        | Optional token the CLI presents; must match the bridge's server key.  |
| `[atuin.ai.server] models` | server       | Advertised models; without a non-empty list the AI bridge stays undeployed. |
| `[atuin.ai.server] key`  | server         | Optional `AUTH_TOKEN` the bridge requires from clients.               |
| `[atuin.ai.server] inferenceKey` | server | Optional token the bridge sends to the inference backend.            |

`hl` is history + sync only: it sets `local.tools.atuin.enable = true` but has
no `[atuin.ai.client]` block, so the Atuin AI settings stay off there. Its
`private.toml` only needs `[atuin.sync].address`.
