#!/usr/bin/env bun
// lab: real iOS, iPadOS, macOS, Windows and Android to test on, from a Linux laptop.
import { $ } from 'bun';
import { existsSync, mkdirSync, readFileSync, realpathSync, rmSync, writeFileSync } from 'node:fs';
import { connect, type Socket } from 'node:net';
import { homedir } from 'node:os';
import { dirname, join } from 'node:path';

const HERE = dirname(realpathSync(import.meta.path));
const REPO = process.env.LAB_REPO ?? 'azvyae/device-lab';
const STATE = join(homedir(), '.local/state/lab');
const SDK = join(homedir(), 'Android/Sdk');
const ADB = join(SDK, 'platform-tools/adb');
const AVD = 'lab-android';
const PORTS = { ios: 3211, ipad: 3212, mac: 3213, windows: 3214 } as const;
type Remote = keyof typeof PORTS;
type Door = { host: string; user: string; hostKey: string };
type Session = { id: string; run: string; door?: Door; kind?: 'web' | 'vnc'; back?: number[]; keeper?: number };

const HELP = `lab ios|ipad|mac|windows|android [url]   start it and open the url there
lab open <device> <url>                   open another url
lab port <device> <port>                  let it reach localhost:<port> on this laptop
lab shot <device> <file.png>              save a picture of the screen
lab ssh <device> [command]                shell on the machine (not android)
lab list                                  what is running
lab stop [device]                         stop one, or everything

--minutes 60    longest time a session may run (up to 170)
--image NAME    another of GitHub's Mac images: macos-26-intel often has no queue
                (slower, and shows the Simulator app on a Mac desktop)
--no-browser    don't open Chrome`;

const args = process.argv.slice(2);
const flag = (name: string) => {
	const i = args.indexOf(name);
	return i < 0 ? undefined : args.splice(i, 2)[1];
};
const bool = (name: string) => {
	const i = args.indexOf(name);
	if (i >= 0) args.splice(i, 1);
	return i >= 0;
};
const minutes = Number(flag('--minutes') ?? 60);
const image = flag('--image');
const noBrowser = bool('--no-browser');
const say = (text: string) => console.log(text);
const fail = (text: string): never => {
	console.error(text);
	process.exit(1);
};
const isRemote = (d?: string): d is Remote => !!d && d in PORTS;

const file = (d: Remote) => join(STATE, `${d}.json`);
const socket = (d: Remote) => join(STATE, `${d}.sock`);
const load = (d: Remote): Session | undefined =>
	existsSync(file(d)) ? JSON.parse(readFileSync(file(d), 'utf8')) : undefined;
const save = (d: Remote, s: Session) => writeFileSync(file(d), JSON.stringify(s));

async function until<T>(what: string, seconds: number, every: number, probe: () => Promise<T | undefined>): Promise<T> {
	const end = Date.now() + seconds * 1000;
	while (Date.now() < end) {
		const value = await probe().catch(() => undefined);
		if (value !== undefined) return value;
		await Bun.sleep(every);
	}
	return fail(`Gave up waiting for ${what}. Log: gh run list -R ${REPO}`);
}

/** Port of a localhost url, so the device can be given a way back to it. */
const localPort = (url?: string) => {
	if (!url) return;
	const u = new URL(url);
	if (!['localhost', '127.0.0.1'].includes(u.hostname)) return;
	return Number(u.port || (u.protocol === 'https:' ? 443 : 80));
};
const tidy = (url?: string) => (url && !/^[a-z][a-z0-9+.-]*:/i.test(url.replace(/^localhost:/, '')) ? `${/^(localhost|127\.)/.test(url) ? 'http' : 'https'}://${url}` : url);

// --- ssh -------------------------------------------------------------------
// Every quick tunnel sits behind the same Cloudflare addresses. Going there
// directly skips resolvers, which keep saying a brand new name doesn't exist.
let edge = '';
async function findEdge() {
	if (edge) return edge;
	const r = await fetch('https://1.1.1.1/dns-query?name=api.trycloudflare.com&type=A', { headers: { accept: 'application/dns-json' } });
	const ip = ((await r.json()) as any).Answer?.find((x: any) => x.type === 1)?.data ?? '';
	return (edge = /^[\d.]+$/.test(ip) ? ip : '');
}
const base = (d: Remote, door: Door) => [
	'-F', 'none', '-o', `ControlPath=${socket(d)}`, '-o', `HostKeyAlias=lab-${d}`,
	'-o', `UserKnownHostsFile=${join(STATE, `${d}.known`)}`, '-o', 'StrictHostKeyChecking=yes',
	'-o', 'BatchMode=yes', '-o', 'ConnectTimeout=20', '-o', 'ServerAliveInterval=15', '-o', 'ServerAliveCountMax=12',
	'-i', join(homedir(), '.ssh/id_ed25519'), '-p', '2222',
	'-o', `ProxyCommand=cloudflared access ssh --hostname ${door.host}${edge && ` --connect-to ${door.host}:443:${edge}`}`, `${door.user}@${door.host}`,
];
const on = async (d: Remote, command: string, input?: string) => {
	const s = load(d);
	if (!s?.door) return fail(`${d} isn't running`);
	return $`ssh ${base(d, s.door)} ${command} < ${Buffer.from(input ?? '')}`.quiet().text();
};
const alive = async (d: Remote, door: Door) => (await $`ssh ${['-O', 'check', ...base(d, door)]}`.quiet().nothrow()).exitCode === 0;

/** Connects, or reconnects, with every port the session needs. */
async function link(d: Remote): Promise<boolean> {
	const s = load(d);
	if (!s?.door) return false;
	if (await alive(d, s.door)) return true;
	rmSync(socket(d), { force: true });
	await findEdge();
	const there = s.kind === 'web' ? [`127.0.0.1:${PORTS[d]}:127.0.0.1:3200`] : s.kind === 'vnc' ? [`127.0.0.1:${PORTS[d] + 100}:127.0.0.1:5900`] : [];
	const ports = [...there.flatMap((f) => ['-L', f]), ...(s.back ?? []).flatMap((p) => ['-R', `localhost:${p}:localhost:${p}`])];
	return (await $`ssh ${['-M', '-N', '-f', '-o', 'ControlPersist=yes', '-o', 'ExitOnForwardFailure=yes', ...ports, ...base(d, s.door)]}`.quiet().nothrow()).exitCode === 0;
}

async function giveWayBack(d: Remote, port: number) {
	const s = load(d)!;
	if (s.back?.includes(port)) return;
	save(d, { ...s, back: [...(s.back ?? []), port] });
	await $`ssh ${['-O', 'forward', '-R', `localhost:${port}:localhost:${port}`, ...base(d, s.door!)]}`.quiet().nothrow();
}

// --- remote devices --------------------------------------------------------
async function start(d: Remote, url?: string) {
	mkdirSync(STATE, { recursive: true, mode: 0o700 });
	let s = load(d);
	if (s?.kind && (await alive(d, s.door!))) say(`${d} is already running`);
	else {
		// Still in GitHub's line, or running but disconnected: carry on with it.
		const waiting = s && (await $`gh run view ${s.run} -R ${REPO} --json status --jq .status`.quiet().nothrow().text()).trim();
		if (s && !['queued', 'in_progress'].includes(waiting || '')) {
			await stop(d);
			s = undefined;
		}
		await boot(d, s);
	}
	if (url) await openOn(d, url);
	const page = `http://localhost:${PORTS[d]}/`;
	say(`${d} is on ${page}`);
	if (d === 'ios' || d === 'ipad') say('Taps can lag for the first few minutes while the simulator settles.');
	if (!noBrowser) Bun.spawn(['google-chrome', '--profile-directory=Default', page], { stdio: ['ignore', 'ignore', 'ignore'] }).unref();
}

async function order(d: Remote): Promise<Session> {
	const id = `${d}-${crypto.randomUUID().slice(0, 8)}`;
	say(`Asking GitHub for a machine (${d})...`);
	await $`gh workflow run session.yml -R ${REPO} -f id=${id} -f device=${d} -f minutes=${Math.min(minutes, 170)} -f mac=${image ?? (d === 'mac' ? 'macos-26-intel' : 'macos-26')}`.quiet();
	const run = await until('GitHub to list the session', 60, 1500, async () => {
		const runs = await $`gh run list -R ${REPO} -w session.yml -L 20 --json databaseId,displayTitle`.quiet().json();
		return runs.find((r: any) => r.displayTitle === id)?.databaseId as number | undefined;
	});
	const s: Session = { id, run: String(run) };
	save(d, s);
	return s;
}

const neverStarted = async (run: string) =>
	(await $`gh api repos/${REPO}/actions/runs/${run}/jobs --jq ${'[.jobs[].steps[]?] | length'}`.quiet().text()).trim() === '0';

async function boot(d: Remote, queued?: Session) {
	const began = Date.now();
	let s = queued ?? (await order(d));
	if (s.door) return attach(d, began);
	let told = false;
	const artifact = await until('the machine', 3600, 2500, async () => {
		const { status, conclusion } = await $`gh run view ${s.run} -R ${REPO} --json status,conclusion`.quiet().json();
		if (status === 'completed' && (await neverStarted(s.run))) {
			say('GitHub dropped the request because it had no free machine. Back in line...');
			s = await order(d);
			return;
		}
		if (status === 'completed') fail(`The session ended early (${conclusion}): https://github.com/${REPO}/actions/runs/${s.run}`);
		if (status === 'queued' && !told && Date.now() - began > 45_000) {
			told = true;
			say('GitHub has no free machine yet. Keeping your place in line...');
		}
		const { artifacts } = await $`gh api repos/${REPO}/actions/runs/${s.run}/artifacts`.quiet().json();
		return artifacts[0]?.id as number | undefined;
	});
	const zip = join(STATE, `${d}.zip`);
	await $`gh api repos/${REPO}/actions/artifacts/${artifact}/zip > ${Bun.file(zip)}`.quiet();
	const door: Door = JSON.parse(await $`unzip -p ${zip} door.json`.quiet().text());
	rmSync(zip);
	if (!/^[a-z0-9-]+\.trycloudflare\.com$/.test(door.host) || !/^[\w.-]+$/.test(door.user) || !/^ssh-ed25519 [\w+/=]+$/.test(door.hostKey))
		fail('The session answered with something unexpected');
	s.door = door;
	save(d, s);
	writeFileSync(join(STATE, `${d}.known`), `lab-${d} ${door.hostKey}\n`);
	say(`Machine ready after ${Math.round((Date.now() - began) / 1000)} s, connecting...`);
	return attach(d, began);
}

async function attach(d: Remote, began: number) {
	endKeeper(d);
	await until('the connection', 600, 3000, async () => (await link(d)) || undefined);
	const show = d === 'windows' ? 'cat "$USERPROFILE/lab/screen.json"' : 'cat ~/lab/screen.json';
	const { kind } = JSON.parse(await until('the screen', 900, 3000, async () => ((await link(d)) && (await on(d, show))) || undefined));
	const s = { ...load(d)!, kind };
	save(d, s);
	// Once more, now that it is known which screen to bring over.
	await $`ssh ${['-O', 'exit', ...base(d, s.door!)]}`.quiet().nothrow();
	await until('the connection', 300, 2000, async () => (await link(d)) || undefined);
	const child = Bun.spawn([process.execPath, join(HERE, 'lab.ts'), 'keep', d], { stdio: ['ignore', 'ignore', 'ignore'], detached: true });
	child.unref();
	save(d, { ...load(d)!, keeper: child.pid });
	say(`Running after ${Math.round((Date.now() - began) / 1000)} s`);
}

function endKeeper(d: Remote) {
	const pid = load(d)?.keeper;
	// The number may belong to something else by now, so look before ending it.
	try {
		if (pid && readFileSync(`/proc/${pid}/cmdline`, 'utf8').includes(`keep\0${d}`)) process.kill(pid);
	} catch {}
}

/** Runs in the background: brings the connection back when it drops. */
async function keep(d: Remote) {
	const { id, run, kind } = load(d)!;
	if (kind === 'vnc') await until('the screen login', 120, 2000, async () => (await bridge(d), true));
	for (let failed = 0; load(d)?.id === id; await Bun.sleep(4000)) {
		failed = (await link(d).catch(() => false)) ? 0 : failed + 1;
		if (failed && failed % 5 === 0 && (await $`gh run view ${run} -R ${REPO} --json status --jq .status`.quiet().nothrow().text()).trim() === 'completed') {
			forget(d);
			break;
		}
	}
	process.exit();
}

async function openOn(d: Remote, url: string) {
	const port = localPort(url);
	if (port) await giveWayBack(d, port);
	const command = d === 'windows' ? 'cd "$USERPROFILE/lab" && cat > open.new && mv open.new open'
		: d === 'mac' ? 'cat > ~/lab/open.new && mv ~/lab/open.new ~/lab/open'
		: 'xcrun simctl openurl "$(cat ~/lab/udid)" "$(cat)"';
	// A simulator that is still settling refuses at first.
	await until('the browser to open', 180, 3000, async () => ((await link(d)) ? (await on(d, command, url), true) : undefined));
}

const forget = (d: Remote) => [file(d), socket(d), join(STATE, `${d}.known`)].forEach((f) => rmSync(f, { force: true }));

async function stop(d: Remote) {
	const s = load(d);
	if (!s) return;
	endKeeper(d);
	// Let the machine finish by itself; cancelling is for one too busy to listen.
	const asked = s.door && (await alive(d, s.door)) && (await on(d, d === 'windows' ? 'touch "$USERPROFILE/lab/stop"' : 'touch ~/lab/stop').then(() => true, () => false));
	if (s.door) await $`ssh ${['-O', 'exit', ...base(d, s.door)]}`.quiet().nothrow();
	if (asked) await Bun.sleep(4000);
	await $`gh run cancel ${s.run} -R ${REPO}`.quiet().nothrow();
	forget(d);
	say(`${d} stopped`);
}

/** Serves the VNC page and carries its WebSocket to the forwarded VNC port. */
async function bridge(d: Remote) {
	const { door } = load(d)!;
	const login = d !== 'windows' ? { username: door!.user, password: (await on(d, 'cat ~/lab/vncpw')).trim() } : {};
	const page = readFileSync(join(HERE, 'vnc.html'), 'utf8').replace('__TITLE__', d).replace('__LOGIN__', JSON.stringify(login).replaceAll('<', '\\u003c'));
	const root = join(HERE, 'node_modules/@novnc/novnc');
	Bun.serve<{ tcp?: Socket }>({
		hostname: '127.0.0.1',
		port: PORTS[d],
		fetch(req, server) {
			const { pathname, host } = new URL(req.url);
			// Only this page, on this laptop, may reach the screen.
			if (![`localhost:${PORTS[d]}`, `127.0.0.1:${PORTS[d]}`].includes(host)) return new Response('No', { status: 403 });
			if (pathname === '/ws') {
				if (req.headers.get('origin') !== `http://${host}`) return new Response('No', { status: 403 });
				return server.upgrade(req, { data: {} }) ? undefined : new Response('No', { status: 400 });
			}
			if (pathname === '/') return new Response(page, { headers: { 'content-type': 'text/html; charset=utf-8' } });
			const path = join(root, pathname.replace(/^\/novnc/, ''));
			return path.startsWith(root + '/') && existsSync(path) ? new Response(Bun.file(path)) : new Response('Not found', { status: 404 });
		},
		websocket: {
			open(ws) {
				const tcp = connect(PORTS[d] + 100, '127.0.0.1');
				tcp.setNoDelay(true);
				tcp.on('data', (chunk) => ws.sendBinary(chunk));
				tcp.on('close', () => ws.close());
				tcp.on('error', () => ws.close());
				ws.data.tcp = tcp;
			},
			message: (ws, data) => void ws.data.tcp?.write(data as Buffer),
			close: (ws) => void ws.data.tcp?.destroy(),
		},
	});
}

// --- android, on this laptop ------------------------------------------------
const androidUp = async () => (await $`${ADB} devices`.quiet().nothrow().text()).includes('emulator-5580\tdevice');
const adb = (...a: string[]) => $`${ADB} -s emulator-5580 ${a}`.quiet().nothrow();

async function startAndroid(url?: string) {
	if (await androidUp()) say('android is already running');
	else {
		const free = Number(/MemAvailable:\s+(\d+)/.exec(readFileSync('/proc/meminfo', 'utf8'))![1]) / 1024;
		if (free < 5000) fail(`Only ${Math.round(free)} MB of memory is free and Android needs about 5000. Close something first.`);
		say('Starting Android...');
		const began = Date.now();
		// The cap means a runaway emulator dies alone instead of taking the desktop with it.
		Bun.spawn(['systemd-run', '--user', '--quiet', '--collect', '--unit=lab-android', '-p', 'MemoryMax=5500M', '-p', 'MemorySwapMax=0',
			`--setenv=ANDROID_SDK_ROOT=${SDK}`, ...['DISPLAY', 'WAYLAND_DISPLAY', 'XAUTHORITY', 'XDG_RUNTIME_DIR'].flatMap((k) => (process.env[k] ? [`--setenv=${k}=${process.env[k]}`] : [])),
			join(SDK, 'emulator/emulator'), '-avd', AVD, '-port', '5580', '-no-boot-anim', '-no-snapshot', '-gpu', 'host', ...(noBrowser ? ['-no-window'] : [])]);
		await until('Android', 180, 1000, async () => ((await adb('shell', 'getprop', 'sys.boot_completed').text()).trim() === '1' ? true : undefined));
		say(`Running after ${Math.round((Date.now() - began) / 1000)} s`);
	}
	if (url) await openAndroid(url);
}
async function openAndroid(url: string) {
	// Skips Chrome's welcome screens, which would swallow the url.
	await adb('shell', 'echo "_ --disable-fre --no-first-run --no-default-browser-check" > /data/local/tmp/chrome-command-line; am set-debug-app --persistent com.android.chrome; pm grant com.android.chrome android.permission.POST_NOTIFICATIONS');
	const port = localPort(url);
	if (port) await adb('reverse', `tcp:${port}`, `tcp:${port}`);
	await adb('shell', `am start -a android.intent.action.VIEW -d '${url.replaceAll("'", '%27')}'`);
}

// --- commands ---------------------------------------------------------------
const [cmd, a, b] = args;
if (isRemote(cmd)) await start(cmd, tidy(a));
else if (cmd === 'android') await startAndroid(tidy(a));
else if (cmd === 'open' && a && b) await (a === 'android' ? openAndroid(tidy(b)!) : isRemote(a) ? openOn(a, tidy(b)!) : fail(HELP));
else if (cmd === 'port' && a && Number(b)) await (a === 'android' ? adb('reverse', `tcp:${b}`, `tcp:${b}`) : isRemote(a) ? giveWayBack(a, Number(b)) : fail(HELP));
else if (cmd === 'shot' && a && b) {
	if (a === 'android') await $`${ADB} -s emulator-5580 exec-out screencap -p > ${Bun.file(b)}`.quiet();
	else if (isRemote(a)) {
		const { door } = load(a) ?? fail(`${a} isn't running`);
		const phone = a === 'ios' || a === 'ipad';
		const take = phone ? 'xcrun simctl io "$(cat udid)" screenshot shot.png >/dev/null 2>&1' : 'touch shoot; for i in $(seq 60); do [ -s shot.png ] && break; sleep 0.3; done';
		// A busy machine sometimes answers with nothing, so ask again.
		const picture = await until('the picture', 120, 2000, async () => {
			if (!(await link(a))) return;
			const png = await $`ssh ${base(a, door!)} ${`cd "\${USERPROFILE:-$HOME}/lab"; rm -f shot.png; ${take}; cat shot.png`}`.quiet().arrayBuffer();
			return png.byteLength ? png : undefined;
		});
		await Bun.write(b, picture);
	} else fail(HELP);
} else if (cmd === 'ssh' && isRemote(a)) {
	const { door } = load(a) ?? fail(`${a} isn't running`);
	process.exit(await Bun.spawn(['ssh', ...base(a, door!), ...args.slice(2)], { stdio: ['inherit', 'inherit', 'inherit'] }).exited);
} else if (cmd === 'keep' && isRemote(a)) await keep(a);
else if (cmd === 'list') {
	for (const d of Object.keys(PORTS) as Remote[]) {
		const s = load(d);
		if (s) say(`${d}  ${s.door && (await alive(d, s.door)) ? `http://localhost:${PORTS[d]}/` : 'not connected'}`);
	}
	if (await androidUp()) say('android  running on this laptop');
} else if (cmd === 'stop') {
	const all = !a;
	if (a && a !== 'android' && !isRemote(a)) fail(HELP);
	await Promise.all((Object.keys(PORTS) as Remote[]).filter((d) => all || d === a).map(stop));
	if ((all || a === 'android') && (await androidUp())) {
		await adb('emu', 'kill');
		say('android stopped');
	}
} else say(HELP);
