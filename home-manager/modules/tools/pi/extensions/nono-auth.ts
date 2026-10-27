/**
 * Keep routed provider keys in auth.json on the nono phantom-token form.
 *
 * Inside nono the provider env var holds a per-session phantom token, but a
 * stored API key in auth.json outranks the env var (resolution order:
 * --api-key, auth.json, models.json apiKey, env). A `/login` performed inside
 * the sandbox therefore stores a plaintext key that bypasses the proxy.
 *
 * This extension reads the enabled custom credential routes from the active
 * nono profiles (`pi.json` plus the user-owned `pi-local.json`) and rewrites
 * plaintext keys for those providers to:
 *
 *   !sh -c 'printenv <ENV_VAR> || security find-generic-password -s nono -a <ACCOUNT> -w'
 *
 * Rules:
 * - only `"type": "api_key"` entries with a literal key are changed; an
 *   existing `!command` (another secret manager) is respected as-is
 * - OAuth credentials are never touched
 * - nothing runs when the nono Pi profile is absent or on non-Apple platforms
 * - a route's service name is matched to the Pi provider id exactly, or with
 *   `_` and `-` treated as interchangeable (`opencode_go` -> `opencode-go`)
 *
 * Runs automatically inside nono at session start, before each turn, and on
 * auth.json changes, plus on demand via `/nono-auth`. Unsandboxed Pi instances
 * on the same host are left alone: a `/login` there keeps its plaintext key
 * (which works without a proxy), and the next sandboxed session normalizes it.
 * Pi re-reads auth.json when its revision changes, and command output is
 * cached per command string, so a rewrite takes effect without restarting.
 */
import * as fs from "node:fs";
import * as os from "node:os";
import * as path from "node:path";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const home = os.homedir();
const profileDir = path.join(home, ".config", "nono", "profiles");
const baseProfile = path.join(profileDir, "pi.json");
const overlayProfile = path.join(profileDir, "pi-local.json");
const agentDir = process.env.PI_CODING_AGENT_DIR ?? path.join(home, ".pi", "agent");
const authPath = path.join(agentDir, "auth.json");
const authLock = `${authPath}.lock`;

const ENV_VAR_RE = /^[A-Za-z_][A-Za-z0-9_]*$/;
const ACCOUNT_RE = /^[A-Za-z0-9._-]+$/;

interface Route {
	service: string;
	envVar: string;
	account: string;
}

function isRecord(value: unknown): value is Record<string, unknown> {
	return typeof value === "object" && value !== null && !Array.isArray(value);
}

function readJson(file: string): unknown {
	try {
		return JSON.parse(fs.readFileSync(file, "utf8"));
	} catch {
		return undefined;
	}
}

/** Enabled custom credential routes, base profile first, overlay overriding. */
function routedProviders(): Map<string, Route> {
	const enabled = new Set<string>();
	const definitions = new Map<string, unknown>();
	for (const file of [baseProfile, overlayProfile]) {
		const profile = readJson(file);
		const network = isRecord(profile) ? profile.network : undefined;
		if (!isRecord(network)) continue;
		if (Array.isArray(network.credentials)) {
			for (const service of network.credentials) {
				if (typeof service === "string") enabled.add(service);
			}
		}
		if (isRecord(network.custom_credentials)) {
			for (const [service, definition] of Object.entries(network.custom_credentials)) {
				definitions.set(service, definition);
			}
		}
	}

	const providers = new Map<string, Route>();
	for (const service of enabled) {
		const definition = definitions.get(service);
		if (!isRecord(definition)) continue;
		const envVar = definition.env_var;
		const account = definition.credential_key ?? envVar;
		if (typeof envVar !== "string" || !ENV_VAR_RE.test(envVar)) continue;
		if (typeof account !== "string" || !ACCOUNT_RE.test(account)) continue;
		const route: Route = { service, envVar, account };
		const ids = new Set([service, service.replaceAll("_", "-"), service.replaceAll("-", "_")]);
		for (const id of ids) {
			if (!providers.has(id)) providers.set(id, route);
		}
	}
	return providers;
}

function keyCommand(route: Route): string {
	return `!sh -c 'printenv ${route.envVar} || security find-generic-password -s nono -a ${route.account} -w'`;
}

function sleepSync(ms: number): void {
	Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

/** Pi writes auth.json under proper-lockfile's `<file>.lock` directory. */
function waitForAuthLock(): void {
	for (let attempt = 0; attempt < 20 && fs.existsSync(authLock); attempt += 1) {
		sleepSync(25);
	}
}

function fileSignature(): string | undefined {
	try {
		const stat = fs.statSync(authPath);
		return `${stat.mtimeMs}:${stat.size}`;
	} catch {
		return undefined;
	}
}

function insideNono(): boolean {
	return Boolean(process.env.NONO_CAP_FILE);
}

/** Rewrites the entries and returns the providers it changed. */
function rewrite(ctx: ExtensionContext): string[] {
	if (process.platform !== "darwin" || !fs.existsSync(baseProfile)) return [];
	const providers = routedProviders();
	if (providers.size === 0 || !fs.existsSync(authPath)) return [];

	waitForAuthLock();
	if (fs.existsSync(authLock)) return [];

	let raw: string;
	try {
		raw = fs.readFileSync(authPath, "utf8");
	} catch {
		return [];
	}
	let data: unknown;
	try {
		data = JSON.parse(raw);
	} catch {
		return [];
	}
	if (!isRecord(data)) return [];

	const changed: string[] = [];
	for (const [provider, credential] of Object.entries(data)) {
		const route = providers.get(provider);
		if (!route || !isRecord(credential)) continue;
		if (credential.type !== "api_key") continue;
		// Only literals: an explicit !command may point at another secret manager.
		if (typeof credential.key !== "string" || credential.key.startsWith("!")) continue;
		const next = keyCommand(route);
		if (credential.key === next) continue;
		credential.key = next;
		changed.push(provider);
	}

	if (changed.length > 0) {
		// Pi writes under the same lock we observed; only replace the file if it
		// is still the snapshot we read (an OAuth refresh or /login may have run).
		try {
			if (fs.readFileSync(authPath, "utf8") !== raw) return [];
		} catch {
			return [];
		}
		fs.writeFileSync(authPath, `${JSON.stringify(data, null, 2)}\n`, "utf8");
		ctx.ui.notify(
			`auth.json: rewrote ${changed.join(", ")} to the nono phantom form; store each real key with security add-generic-password -U -s nono -a <ENV_VAR> -w`,
			"info",
		);
	}
	return changed;
}

export default function (pi: ExtensionAPI) {
	let watcher: fs.FSWatcher | undefined;
	let timer: NodeJS.Timeout | undefined;
	let lastSignature: string | undefined;

	function closeWatcher(): void {
		if (timer !== undefined) {
			clearTimeout(timer);
			timer = undefined;
		}
		watcher?.close();
		watcher = undefined;
	}

	function normalize(ctx: ExtensionContext): void {
		const signature = fileSignature();
		if (signature !== undefined && signature === lastSignature) return;
		rewrite(ctx);
		lastSignature = fileSignature();
	}

	pi.on("session_start", async (_event, ctx) => {
		// Only sandboxed sessions need the phantom form; an unsandboxed login must
		// keep working with the key the user just entered.
		if (!insideNono() || process.platform !== "darwin" || !fs.existsSync(baseProfile)) return;
		normalize(ctx);

		// Watch the directory, not the file: Pi may replace auth.json, which
		// would end a file watcher.
		closeWatcher();
		try {
			watcher = fs.watch(path.dirname(authPath), { persistent: false }, (_event, filename) => {
				if (filename !== null && String(filename) !== "auth.json") return;
				if (timer !== undefined) clearTimeout(timer);
				timer = setTimeout(() => {
					timer = undefined;
					normalize(ctx);
				}, 250);
			});
		} catch {
			// Best effort; before_agent_start still normalizes.
		}
	});

	pi.on("before_agent_start", (_event, ctx) => {
		if (!insideNono()) return;
		normalize(ctx);
	});

	pi.on("session_shutdown", () => {
		closeWatcher();
	});

	pi.registerCommand("nono-auth", {
		description: "Rewrite plaintext keys for routed providers to the nono phantom form (runs automatically inside nono)",
		handler: async (_args, ctx) => {
			if (process.platform !== "darwin") {
				ctx.ui.notify("nono-auth: macOS only", "warning");
				return;
			}
			if (!fs.existsSync(baseProfile)) {
				ctx.ui.notify("nono-auth: no nono Pi profile on this host", "warning");
				return;
			}
			const routed = routedProviders().size;
			const changed = rewrite(ctx);
			lastSignature = fileSignature();
			if (changed.length === 0) {
				ctx.ui.notify(`nono-auth: no plaintext keys for ${routed} routed provider id(s)`, "info");
			}
		},
	});
}
