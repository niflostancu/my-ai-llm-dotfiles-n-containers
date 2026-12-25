// Devcontainer-mode runner for the agent wrappers. Same user-facing API as
// base/agent-run.sh (flags + env), but builds/runs the project's
// .devcontainer via the bundled devcontainers/cli programmatic `launch()`
// (and its native docker-compose support) instead of hand-building a docker
// run / translating compose files.
//
// Wrapper-provided configuration arrives via DC_AGENT_* env vars (arrays as
// JSON); see base/agent-run.sh.

import * as crypto from 'node:crypto';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { parse as parseJsonc } from 'jsonc-parser';
import { URI } from 'vscode-uri';
import { launch } from 'devcontainers-cli-src/src/spec-node/devContainers';
import { LogLevel } from 'devcontainers-cli-src/src/spec-utils/log';

const HOME = process.env.HOME || '/home/agent';
const WORKDIR = process.cwd();
const DEBUG = process.env.DEBUG || '';
const XDG_CACHE = process.env.XDG_CACHE_HOME || path.join(HOME, '.cache');
const CACHE = path.join(XDG_CACHE, 'ai-agent', 'devcontainer-runner');

const AGENT_NET = process.env.AGENT_NET || 'ai-agents-net';
const AGENT_BRIDGE = process.env.AGENT_BRIDGE || 'd-ai-net';
const AGENT_MEMORY = process.env.AGENT_MEMORY || '4g';
const AGENT_CPUS = process.env.AGENT_CPUS || '4';
const POST_CREATE = process.env.AGENT_DEVCONTAINER_POST_CREATE === '1';
const KEEP = process.env.AGENT_DEVCONTAINER_KEEP === '1';
const WRAPPER_NAME = process.env.DC_AGENT_WRAPPER_NAME || 'agent';

type MountSpec = { type: 'bind' | 'volume'; source?: string; target: string };

function dbg(...args: unknown[]) {
	if (DEBUG) console.error('[runner]', ...args);
}

function die(msg: string, code = 1): never {
	console.error(`${WRAPPER_NAME}: ${msg}`);
	process.exit(code);
}

function envJsonArray(name: string): string[] {
	const raw = process.env[name];
	if (!raw) return [];
	try {
		const v = JSON.parse(raw);
		return Array.isArray(v) ? v.map(String) : [];
	} catch {
		die(`invalid ${name} (expected JSON array)`);
	}
}

function insideHome(p: string) {
	return p === HOME || p.startsWith(HOME + path.sep);
}

// cwd path: dash-separated slugs of the last 3 path components, each
// truncated to 7 chars. $HOME is stripped when inside it, otherwise the
// absolute path is used; "unknown" for $HOME itself or the filesystem root.
function getProjectName(dir: string): string {
	const home = path.resolve(HOME).replace(/\/+$/, '');
	const abs = path.resolve(dir).replace(/\/+$/, '');
	if (abs === home || abs === path.parse(abs).root) return 'unknown';
	const rel = abs.startsWith(home + path.sep) ? path.relative(home, abs) : abs.replace(/^\/+/, '');
	const parts = rel.split(path.sep)
		.map(p => p.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-+|-+$/g, ''))
		.map(p => p.slice(0, 7).replace(/-+$/g, ''))
		.filter(Boolean);
	const kept = parts.slice(-3);
	return kept.length ? kept.join('-') : 'unknown';
}

function usage() {
	const cmd = envJsonArray('DC_AGENT_CMD_JSON');
	const name = WRAPPER_NAME;
	const lines = [
		`Usage: ${name} [options] [args...]`,
		'',
		`Run ${name} in a container (devcontainer project).`,
		'',
		'Options:',
		'  --name <name>      Container/project name (default: derived from working directory;',
		'                     use a distinct name to run concurrent instances)',
		`  --cmd              Remaining arguments are the full command (default: ${cmd[0] || ''})`,
		'  -v, --volume <v>   Extra volume (repeatable): bare host path maps like',
		'                     agent_volumes (~ -> /home/<user>, else 1:1),',
		'                     source:target[:flags] as with the docker CLI, or',
		'                     target % to copy the exact host path (like the workdir)',
		'  --sudo             Allow sudo inside the container',
		'  --root-shell       Use the root shell',
		'  -h, --help         Show this help',
		'',
		'All non-flag arguments (or everything after "--") are passed to the command.',
		'',
		'Environment:',
		`  DOCKER_ENV         Path to a docker --env-file (default: ${process.env.DOCKER_ENV || ''})`,
		'  DOCKER_ARGS        Prepend extra raw docker run arguments (bash array)',
		`  AGENT_NET          Docker network (default: ${AGENT_NET})`,
		`  AGENT_MEMORY       Docker memory limit (default: ${AGENT_MEMORY})`,
		`  AGENT_CPUS         Docker CPU limit (default: ${AGENT_CPUS})`,
		'  AGENT_DEVCONTAINER Build image from .devcontainer if present (default: 1)',
		'  AGENT_DEVCONTAINER_POST_CREATE  Run devcontainer lifecycle commands (default: 0)',
		'  AGENT_DEVCONTAINER_KEEP         Keep the devcontainer running after exit (default: 0)',
		'  DEBUG             1 = print the docker run line + forward it into the container',
	];
	for (const l of envJsonArray('DC_AGENT_USAGE_JSON')) lines.push(l);
	console.log(lines.join('\n'));
}

function dieWithUsage(msg: string): never {
	console.error(`${WRAPPER_NAME}: ${msg}`);
	process.exit(2);
}

interface ParsedArgs {
	name?: string;
	sudo: boolean;
	cmd: string[];
	volumes: string[];
}

function parseArgs(argv: string[], defaultCmd: string[], defaultName: string): ParsedArgs {
	let cmd = [...defaultCmd];
	let name = defaultName;
	let sudo = false;
	const volumes: string[] = [];
	let i = 0;
	while (i < argv.length) {
		const a = argv[i];
		switch (a) {
			case '-h':
			case '--help':
				usage();
				process.exit(0);
			case '--name':
				if (i + 1 >= argv.length) dieWithUsage('--name requires an argument');
				name = argv[++i];
				i++;
				break;
			case '--cmd':
				cmd = [];
				i++;
				break;
			case '-v':
			case '--volume':
				if (i + 1 >= argv.length) dieWithUsage('-v/--volume requires an argument');
				volumes.push(argv[++i]);
				i++;
				break;
			case '--sudo':
				sudo = true;
				i++;
				break;
			case '--root-shell':
				cmd = ['--root-shell'];
				i++;
				break;
			default: {
				if (a === '--') i++;
				cmd.push(...argv.slice(i));
				i = argv.length;
				break;
			}
		}
	}
	return { name, sudo, cmd, volumes };
}

function expandTilde(p: string): string {
	if (p === '~') return HOME;
	if (p.startsWith('~/')) return path.join(HOME, p.slice(2));
	return p;
}

function fixOwner(hostPath: string) {
	try {
		const st = fs.statSync(hostPath);
		const uid = process.getuid?.() ?? 0;
		const gid = process.getgid?.() ?? 0;
		if (st.uid !== uid || st.gid !== gid) {
			const r = spawnSync('sudo', ['chown', `${uid}:${gid}`, hostPath], {
				stdio: DEBUG ? 'inherit' : 'ignore',
			});
			if (r.status !== 0) dbg(`chown failed for ${hostPath}`);
		}
	} catch (e) {
		dbg(`fixOwner(${hostPath}):`, String(e));
	}
}

// Mirrors base/docker-helpers.sh docker_add_volume / docker_add_volume_arg.
function volumeToMount(spec: string, userName: string, allowFlags: boolean): MountSpec | null {
	let host = spec;
	let target = '';
	let flags = '';
	const c1 = spec.indexOf(':');
	if (c1 !== -1) {
		host = spec.slice(0, c1);
		const rest = spec.slice(c1 + 1);
		const c2 = rest.indexOf(':');
		if (c2 === -1) {
			target = rest;
		} else {
			target = rest.slice(0, c2);
			flags = allowFlags ? rest.slice(c2 + 1) : '';
		}
	}
	host = expandTilde(host);
	if (!host.includes('/')) {
		// named volume (or an unmappable anonymous path); requires a target
		if (!target) {
			dbg(`ignoring volume spec without target: ${spec}`);
			return null;
		}
		return { type: 'volume', source: host, target };
	}
	if (!path.isAbsolute(host)) host = path.resolve(WORKDIR, host);
	if (target === '%') target = host;
	const isFile = fs.existsSync(host) && !fs.statSync(host).isDirectory();
	if (isFile) {
		if (!target) target = host;
	} else {
		fs.mkdirSync(host, { recursive: true });
		if (insideHome(host)) fixOwner(host);
		if (!target) {
			target = insideHome(host) ? `/home/${userName}${host.slice(HOME.length)}` : host;
		}
	}
	if (flags) {
		const f = flags.split(',');
		if (!f.every(x => ['ro', 'readonly', 'rw', 'z', 'Z', 'cached', 'delegated', 'consistent'].includes(x))) {
			dbg(`ignoring unsupported volume flags '${flags}' for ${host}`);
		} else if (f.includes('ro') || f.includes('readonly')) {
			dbg(`volume ${host}:${target} requested read-only; devcontainer mount API has no readonly flag`);
		}
	}
	return { type: 'bind', source: host, target };
}

function parseEnvEntries(entries: string[]): [string, string][] {
	const out: [string, string][] = [];
	for (const raw of entries) {
		const t = raw.trim();
		if (!t) continue;
		const i = t.indexOf('=');
		if (i === -1) {
			if (Object.prototype.hasOwnProperty.call(process.env, t) && process.env[t] !== undefined) {
				out.push([t, process.env[t] as string]);
			}
		} else {
			out.push([t.slice(0, i), t.slice(i + 1)]);
		}
	}
	return out;
}

function readEnvFile(file: string): [string, string][] {
	if (!file || !fs.existsSync(file)) return [];
	const lines = fs.readFileSync(file, 'utf8').split(/\r?\n/);
	const entries: string[] = [];
	for (const line of lines) {
		const t = line.trim();
		if (!t || t.startsWith('#')) continue;
		entries.push(t);
	}
	return parseEnvEntries(entries);
}

function findDevcontainerConfig(): string | null {
	for (const rel of ['.devcontainer/devcontainer.json', '.devcontainer.json']) {
		const p = path.join(WORKDIR, rel);
		if (fs.existsSync(p)) return p;
	}
	return null;
}

function walkFiles(root: string, relBase = ''): { rel: string; file: string }[] {
	const st = fs.statSync(root);
	if (st.isFile()) return [{ rel: relBase || path.basename(root), file: root }];
	const out: { rel: string; file: string }[] = [];
	for (const name of fs.readdirSync(root).sort()) {
		const full = path.join(root, name);
		const rel = relBase ? `${relBase}/${name}` : name;
		if (fs.statSync(full).isDirectory()) out.push(...walkFiles(full, rel));
		else out.push({ rel, file: full });
	}
	return out;
}

/**
 * Assemble the agent Feature directory (feature + scripts + harness installer
 * + MCP addons) from the repo into the cache, keyed by content hash. Unlike
 * devcontainers' local-feature rule, our patched resolver accepts this
 * absolute path via `additionalFeatures`.
 */
function buildFeatureDir(repoRoot: string, harness: string, variant: string): string {
	const sources: { root: string; prefix: string }[] = [
		{ root: path.join(repoRoot, 'base', 'devcontainer', 'feature'), prefix: '' },
		{ root: path.join(repoRoot, 'base', 'scripts'), prefix: 'scripts' },
		{ root: path.join(repoRoot, harness, 'devcontainer', 'harness.sh'), prefix: 'harness.sh' },
	];
	const mcpDir = path.join(repoRoot, 'mcp-servers');
	if (fs.existsSync(mcpDir)) {
		for (const name of fs.readdirSync(mcpDir).sort()) {
			const p = path.join(mcpDir, name);
			if (fs.existsSync(path.join(p, 'install.sh'))) {
				sources.push({ root: p, prefix: `mcp-addons/${name}` });
			}
		}
	}
	const hash = crypto.createHash('sha256');
	hash.update(harness).update('\0').update(variant).update('\0');
	for (const src of sources) {
		if (!fs.existsSync(src.root)) die(`missing feature source: ${src.root}`);
		for (const { rel, file } of walkFiles(src.root)) {
			hash.update(`${src.prefix}/${rel}`).update('\0');
			hash.update(fs.readFileSync(file)).update('\0');
		}
	}
	const digest = hash.digest('hex').slice(0, 16);
	const dir = path.join(CACHE, 'features', `${harness}-${digest}`);
	if (fs.existsSync(path.join(dir, 'devcontainer-feature.json'))) {
		dbg(`feature dir cached: ${dir}`);
		return dir;
	}
	const tmp = `${dir}.tmp-${process.pid}`;
	fs.rmSync(tmp, { recursive: true, force: true });
	fs.mkdirSync(tmp, { recursive: true });
	for (const src of sources) {
		const dest = src.prefix ? path.join(tmp, src.prefix) : tmp;
		if (fs.statSync(src.root).isDirectory()) {
			fs.mkdirSync(dest, { recursive: true });
			fs.cpSync(src.root, dest, { recursive: true });
		} else {
			fs.mkdirSync(path.dirname(dest), { recursive: true });
			fs.copyFileSync(src.root, dest);
		}
	}
	fs.rmSync(dir, { recursive: true, force: true });
	fs.renameSync(tmp, dir);
	dbg(`feature dir built: ${dir}`);
	return dir;
}

function parseComposeFiles(cfg: any, configDir: string): string[] {
	const v = cfg.dockerComposeFile;
	let files: string[] = [];
	if (typeof v === 'string' && v) files = [v];
	else if (Array.isArray(v) && v.length) files = v.map(String);
	if (files.length) {
		return files.map(f => (path.isAbsolute(f) ? f : path.resolve(configDir, f)));
	}
	// mirror upstream `sa()` fallback
	const envComposeFile = process.env.COMPOSE_FILE;
	if (envComposeFile) {
		return envComposeFile.split(path.delimiter).map(f => path.resolve(WORKDIR, f));
	}
	try {
		const dotenv = fs.readFileSync(path.join(WORKDIR, '.env'), 'utf8');
		const m = /^COMPOSE_FILE=(.+)$/m.exec(dotenv);
		if (m) return m[1].trim().split(path.delimiter).map(f => path.resolve(WORKDIR, f));
	} catch {
		// ignore
	}
	const defaults = [path.join(WORKDIR, 'docker-compose.yml')];
	const override = path.join(WORKDIR, 'docker-compose.override.yml');
	if (fs.existsSync(override)) defaults.push(override);
	return defaults;
}

function composeOverrideYaml(projectName: string, service: string, imageName: string): string {
	const lines = [
		`name: ${projectName}`,
		'services:',
		`  ${JSON.stringify(service)}:`,
		`    image: ${imageName}`,
		'    extra_hosts:',
		'      - "host.docker.internal:host-gateway"',
		`    mem_limit: ${AGENT_MEMORY}`,
		`    cpus: ${AGENT_CPUS}`,
		'    init: true',
		'',
	];
	return lines.join('\n');
}

function sanitizeProjectName(s: string): string {
	let p = s.toLowerCase().replace(/[^a-z0-9_-]+/g, '-').replace(/^-+|-+$/g, '');
	if (!p || !/^[a-z0-9]/.test(p)) p = `a-${p}`;
	return p.slice(0, 63);
}

// container naming: ai-ag-<wrapper>-<NAME>-<cmd_name>
function containerNameFor(parsedName: string, cmd: string[]): string {
	const cmdName = cmd[0] || 'unknown';
	return `${namePrefix(parsedName)}-${cmdName}`.replace(/[^a-zA-Z0-9_.-]/g, '-');
}

// shared prefix for container, compose project and image names
function namePrefix(parsedName: string): string {
	return `ai-ag-${WRAPPER_NAME}-${parsedName}`;
}

function docker(args: string[], opts: { capture?: boolean; ignoreErrors?: boolean } = {}): string {
	if (DEBUG) console.error(`docker ${args.join(' ')}`);
	const r = spawnSync('docker', args, {
		stdio: opts.capture ? ['ignore', 'pipe', 'ignore'] : 'inherit',
		encoding: 'utf8',
	});
	if (r.error) {
		if (!opts.ignoreErrors) die(`docker: ${r.error.message}`);
		return '';
	}
	if (r.status !== 0 && !opts.ignoreErrors) {
		die(`docker ${args[0] || ''} failed (exit ${r.status ?? 'signal'})`);
	}
	return (r.stdout || '').trim();
}

function ensureNetwork() {
	docker(['network', 'create', '-d', 'bridge', '-o', `com.docker.network.bridge.name=${AGENT_BRIDGE}`, AGENT_NET], {
		capture: true,
		ignoreErrors: true,
	});
}

function cleanupCompose(projectName: string) {
	const ids = docker(['ps', '-aq', '--filter', `label=com.docker.compose.project=${projectName}`], {
		capture: true,
		ignoreErrors: true,
	}).split(/\s+/).filter(Boolean);
	if (ids.length) {
		dbg(`removing compose containers: ${ids.join(' ')}`);
		docker(['rm', '-f', ...ids], { capture: true, ignoreErrors: true });
	}
	const nets = docker(['network', 'ls', '-q', '--filter', `label=com.docker.compose.project=${projectName}`], {
		capture: true,
		ignoreErrors: true,
	}).split(/\s+/).filter(Boolean);
	if (nets.length) {
		dbg(`removing compose networks: ${nets.join(' ')}`);
		docker(['network', 'rm', ...nets], { capture: true, ignoreErrors: true });
	}
}

function cleanupContainer(id: string) {
	if (!id) return;
	dbg(`removing container ${id}`);
	docker(['rm', '-f', id], { capture: true, ignoreErrors: true });
}

function runningIds(filters: string[]): string[] {
	const args = ['ps', '-q'];
	for (const f of filters) args.push('--filter', f);
	return docker(args, { capture: true, ignoreErrors: true }).split(/\s+/).filter(Boolean);
}

function dieNameInUse(what: string, name: string, ids: string[]): never {
	console.error(`${WRAPPER_NAME}: ${what} is already in use by a running instance (${ids.join(', ')})`); console.error(`${WRAPPER_NAME}: refusing to replace it; re-run with a distinct name, e.g. ${WRAPPER_NAME} --name ${name}-2 ...`);
	process.exit(1);
}

const ENV_FILE_IN_CONTAINER = '/tmp/agent-entrypoint.env';

function shellQuote(s: string): string {
	return `'${s.replace(/'/g, `'"'"'`)}'`;
}

// Write a shell-sourceable env file (mounted read-only-ish into the container)
// so --env-file secrets never appear in `docker exec` argv.
function writeExecEnvFile(file: string, entries: [string, string][]): boolean {
	// Docker/Compose can create a directory at a missing bind-mount source; clear
	// any stale path (e.g. from an interrupted run or old cleanup bug).
	fs.rmSync(file, { recursive: true, force: true });
	const seen = new Map<string, string>();
	for (const [k, v] of entries) {
		if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(k)) {
			dbg(`skipping invalid env key: ${k}`);
			continue;
		}
		seen.set(k, v);
	}
	if (!seen.size) return false;
	const lines = [...seen].map(([k, v]) => `export ${k}=${shellQuote(v)}`);
	fs.writeFileSync(file, lines.join('\n') + '\n', { mode: 0o600 });
	return true;
}

function buildExecArgs(containerId: string, userName: string, sudo: boolean, cmd: string[], hasEnvFile: boolean) {
	const args = ['exec', '-i'];
	if (process.stdin.isTTY) args.push('-t');
	args.push('-u', 'root', '-w', WORKDIR);
	const seen = new Map<string, string>();
	seen.set('AGENT_UID', String(process.getuid?.() ?? 0));
	seen.set('AGENT_GID', String(process.getgid?.() ?? 0));
	seen.set('AGENT_USER', userName);
	seen.set('SUDO', sudo ? '1' : '0');
	if (DEBUG) seen.set('DEBUG', DEBUG);
	for (const [k, v] of seen) args.push('-e', `${k}=${v}`);
	const finalCmd = cmd.length ? cmd : ['bash'];
	const entrypoint = '/usr/local/bin/agent-entrypoint.sh';
	if (hasEnvFile) {
		args.push(
			containerId,
			'/bin/sh', '-c',
			`. ${ENV_FILE_IN_CONTAINER}; exec ${entrypoint} "$@"`,
			'sh',
			...finalCmd,
		);
	} else {
		args.push(containerId, entrypoint, ...finalCmd);
	}
	return args;
}

function runExec(containerId: string, userName: string, sudo: boolean, cmd: string[], hasEnvFile: boolean) {
	const args = buildExecArgs(containerId, userName, sudo, cmd, hasEnvFile);
	if (DEBUG) console.error(`docker ${args.join(' ')}`);
	return new Promise<{ status: number | null; signal: NodeJS.Signals | null }>((resolve) => {
		const child = spawn('docker', args, { stdio: 'inherit' });
		let killing = false;
		const onSignal = (sig: NodeJS.Signals) => {
			if (killing) return;
			killing = true;
			try { child.kill(sig); } catch { /* ignore */ }
		};
		process.on('SIGINT', onSignal);
		process.on('SIGTERM', onSignal);
		child.on('error', (err) => {
			console.error(`${WRAPPER_NAME}: docker exec: ${err.message}`);
			resolve({ status: 1, signal: null });
		});
		child.on('exit', (status, signal) => {
			process.off('SIGINT', onSignal);
			process.off('SIGTERM', onSignal);
			resolve({ status, signal });
		});
	});
}

async function main() {
	const defaultCmd = envJsonArray('DC_AGENT_CMD_JSON');
	const defaultName = process.env.DC_AGENT_DEFAULT_NAME || getProjectName(WORKDIR);
	const parsed = parseArgs(process.argv.slice(2), defaultCmd, defaultName);
	const userName = process.env.DOCKER_USERNAME || 'agent';

	const configPath = findDevcontainerConfig();
	if (!configPath) die(`no devcontainer.json found in ${WORKDIR}`);

	const parseErrors: { error: number }[] = [];
	const cfg = parseJsonc(fs.readFileSync(configPath, 'utf8'), parseErrors);
	if (!cfg || typeof cfg !== 'object' || Array.isArray(cfg)) {
		die(`invalid devcontainer config: ${configPath}`);
	}
	const configDir = path.dirname(configPath);

	const isCompose = Object.prototype.hasOwnProperty.call(cfg, 'dockerComposeFile');
	if (isCompose && (typeof (cfg as any).service !== 'string' || !(cfg as any).service)) {
		die('devcontainer.json has dockerComposeFile but no "service"');
	}

	const repoRoot = process.env.DC_AGENT_ROOT;
	if (!repoRoot) die('DC_AGENT_ROOT not set');
	const harness = process.env.DC_AGENT_HARNESS || 'pi';
	const variant = process.env.DC_AGENT_VARIANT || harness;
	const featureDir = buildFeatureDir(repoRoot, harness, variant);

	const projectName = sanitizeProjectName(namePrefix(parsed.name));
	// compose containers get their name from the compose project prefix
	const containerName = isCompose ? undefined : containerNameFor(parsed.name, parsed.cmd);
	// Refuse to replace a running instance sharing the same compose project or
	// container name; upstream launch() would otherwise remove it. Check before
	// writing cache files so a second invocation cannot touch the first.
	if (process.env.DC_AGENT_DRY_RUN !== '1') {
		if (isCompose) {
			const running = runningIds([`label=com.docker.compose.project=${projectName}`]);
			if (running.length) dieNameInUse(`compose project "${projectName}"`, parsed.name, running);
		} else {
			const running = runningIds([`name=^/${containerName}$`]);
			if (running.length) dieNameInUse(`container "${containerName}"`, parsed.name, running);
		}
	}

	const persistDir = path.join(CACHE, 'projects', `${harness}-${parsed.name}-${crypto
		.createHash('sha256').update(WORKDIR).digest('hex').slice(0, 10)}`);
	fs.rmSync(path.join(persistDir, 'docker-compose'), { recursive: true, force: true });
	fs.mkdirSync(persistDir, { recursive: true });

	const overlay: any = JSON.parse(JSON.stringify(cfg));
	overlay.containerUser = 'root';
	if (!overlay.remoteUser) overlay.remoteUser = userName;
	const ce: Record<string, string> = { ...(overlay.containerEnv || {}) };
	Object.assign(ce, {
		AGENT_UID: String(process.getuid?.() ?? 0),
		AGENT_GID: String(process.getgid?.() ?? 0),
		AGENT_USER: userName,
		SUDO: parsed.sudo ? '1' : '0',
		HOME: `/home/${userName}`,
	});
	if (DEBUG) ce.DEBUG = DEBUG;
	overlay.containerEnv = ce;

	const mounts = new Map<string, MountSpec>();
	const addMount = (m: MountSpec | null) => {
		if (!m) return;
		mounts.set(m.target, m);
	};

	// image name: <image-prefix>/ai-ag-<wrapper>-<NAME>
	const sourceImage = process.env.DC_AGENT_IMAGE || 'personal/ai-ag-pi';
	const imageDirRaw = path.posix.dirname(sourceImage);
	const imageDir = imageDirRaw && imageDirRaw !== '.' ? imageDirRaw : 'personal';
	const imageName = `${imageDir}/${namePrefix(parsed.name)}`
		.toLowerCase()
		.replace(/[^a-z0-9._/:-]/g, '-');
	process.env.DC_AGENT_IMAGE_NAME = imageName;

	if (isCompose) {
		const composeFiles = parseComposeFiles(cfg, configDir);
		const overrideFile = path.join(persistDir, 'agent-compose.yml');
		fs.writeFileSync(overrideFile, composeOverrideYaml(projectName, (cfg as any).service, imageName));
		overlay.dockerComposeFile = [...composeFiles, overrideFile];
		if (!overlay.workspaceFolder) overlay.workspaceFolder = WORKDIR;
		addMount({ type: 'bind', source: WORKDIR, target: WORKDIR });
	} else {
		overlay.workspaceFolder = WORKDIR;
		overlay.workspaceMount = `type=bind,source=${WORKDIR},target=${WORKDIR}`;
		const ra: string[] = Array.isArray(overlay.runArgs) ? overlay.runArgs.map(String) : [];
		ra.push(
			'--name', containerName || '',
			'--network', AGENT_NET,
			'--add-host=host.docker.internal:host-gateway',
			`--memory=${AGENT_MEMORY}`,
			`--cpus=${AGENT_CPUS}`,
			'--init',
		);
		ra.push(...envJsonArray('DC_AGENT_DOCKER_ARGS_JSON'));
		overlay.runArgs = ra;
	}
	if (isCompose && envJsonArray('DC_AGENT_DOCKER_ARGS_JSON').length) {
		console.error(`${WRAPPER_NAME}: devcontainer: DOCKER_ARGS ignored for compose projects`);
	}

	for (const p of envJsonArray('DC_AGENT_VOLUMES_JSON')) {
		addMount(volumeToMount(p, userName, false));
	}
	for (const spec of parsed.volumes) {
		addMount(volumeToMount(spec, userName, true));
	}

	const execEnv: [string, string][] = [
		...parseEnvEntries(envJsonArray('DC_AGENT_ENV_JSON')),
		...readEnvFile(process.env.DOCKER_ENV || ''),
	];
	const envHostFile = path.join(persistDir, 'agent-entrypoint.env');
	const hasEnvFile = writeExecEnvFile(envHostFile, execEnv);
	if (hasEnvFile) {
		addMount({ type: 'bind', source: envHostFile, target: ENV_FILE_IN_CONTAINER });
	}

	const overlayFile = path.join(persistDir, 'devcontainer.json');
	fs.writeFileSync(overlayFile, JSON.stringify(overlay, null, 2));

	if (process.env.DC_AGENT_DRY_RUN === '1') {
		console.log(JSON.stringify({
			configPath,
			overlayFile,
			overlay,
			featureDir,
			persistDir,
			projectName,
			containerName,
			imageName,
			compose: isCompose,
			envFile: hasEnvFile ? envHostFile : null,
			mounts: [...mounts.values()],
			exec: buildExecArgs('CONTAINER_ID', userName, parsed.sudo, parsed.cmd, hasEnvFile),
		}, null, 2));
		return;
	}

	ensureNetwork();
	if (isCompose) cleanupCompose(projectName);

	let containerId = '';
	let failed = false;
	const disposables: (() => Promise<unknown> | undefined)[] = [];
	try {
		dbg('launching devcontainer', { configPath, overlayFile, featureDir, projectName, compose: isCompose });
		const result: any = await launch({
			dockerPath: process.env.DOCKER_PATH || undefined,
			dockerArgs: [],
			dockerComposePath: process.env.DOCKER_COMPOSE_PATH || undefined,
			containerDataFolder: undefined,
			containerSystemDataFolder: undefined,
			workspaceFolder: WORKDIR,
			workspaceMountConsistency: undefined,
			gpuAvailability: 'detect',
			mountWorkspaceGitRoot: false,
			mountGitWorktreeCommonDir: false,
			configFile: undefined,
			overrideConfigFile: URI.file(overlayFile),
			logLevel: DEBUG ? LogLevel.Debug : LogLevel.Warning,
			logFormat: 'text',
			log: (text: string) => process.stderr.write(text),
			terminalDimensions: undefined,
			onDidChangeTerminalDimensions: undefined,
			defaultUserEnvProbe: 'none',
			removeExistingContainer: true,
			buildNoCache: false,
			expectExistingContainer: false,
			postCreateEnabled: POST_CREATE,
			skipNonBlocking: false,
			prebuild: false,
			persistedFolder: persistDir,
			additionalMounts: [...mounts.values()],
			updateRemoteUserUIDDefault: 'never',
			remoteEnv: {},
			additionalCacheFroms: [],
			useBuildKit: 'auto',
			omitLoggerHeader: true,
			buildxPlatform: undefined,
			buildxPush: false,
			additionalLabels: [],
			buildxOutput: undefined,
			buildxCacheTo: undefined,
			additionalFeatures: { [featureDir]: { variant } },
			skipFeatureAutoMapping: false,
			skipPostAttach: true,
			skipPersistingCustomizationsFromFeatures: false,
			omitConfigRemotEnvFromMetadata: false,
			dotfiles: {},
			noLockfile: true,
			frozenLockfile: false,
			secretsP: undefined,
			omitSyntaxDirective: false,
			includeConfig: false,
			includeMergedConfig: false,
			allowedCrossOriginAuthHosts: undefined,
			ociAuthHardening: false,
			ociAuthDiagnostics: undefined,
		}, undefined, disposables);

		containerId = result.containerId;
		const composeProject: string = result.composeProjectName || projectName;
		dbg('container ready', { containerId, containerName, composeProject });
		if (isCompose) {
			docker(['network', 'connect', AGENT_NET, containerId], { capture: true, ignoreErrors: true });
		}
		await result.finishBackgroundTasks?.();

		const r = await runExec(containerId, userName, parsed.sudo, parsed.cmd, hasEnvFile);
		if (r.signal) process.exitCode = 128;
		else process.exitCode = r.status ?? 1;
	} catch (e: any) {
		failed = true;
		const msg = e?.description || e?.message || String(e);
		console.error(`${WRAPPER_NAME}: devcontainer: ${msg}`);
		const orig = e?.originalError;
		if (DEBUG) {
			console.error(orig?.stack || orig || e?.stack || e);
		} else {
			const detail = typeof orig === 'string' ? orig : orig?.message || orig?.cmdOutput || '';
			if (detail && detail !== msg) console.error(`${WRAPPER_NAME}: devcontainer: ${detail}`);
			console.error(`${WRAPPER_NAME}: devcontainer: re-run with DEBUG=1 for full output`);
		}
		process.exitCode = 1;
	} finally {
		await Promise.all(disposables.map(d => d?.()));
		if (!KEEP) {
			if (isCompose) cleanupCompose(projectName);
			else if (containerId) cleanupContainer(containerId);
			if (hasEnvFile) fs.rmSync(envHostFile, { force: true });
		} else {
			dbg('AGENT_DEVCONTAINER_KEEP=1: leaving container running');
		}
		if (failed && DEBUG) dbg('launch failed');
	}
	// upstream launch/lifecycle helpers can leave child handles open; exit cleanly
	process.exit(process.exitCode ?? 0);
}

main().catch((e) => {
	console.error(`${WRAPPER_NAME}: ${e?.stack || e}`);
	process.exit(1);
});
