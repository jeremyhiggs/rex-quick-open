// Capture the real Rex UI against a disposable server and synthetic worktree.
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import {
  copyFile,
  mkdir,
  mkdtemp,
  open,
  readFile,
  realpath,
  rm,
  rmdir,
  stat,
  writeFile,
} from "node:fs/promises";
import { homedir } from "node:os";
import { basename, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath, pathToFileURL } from "node:url";
import { promisify } from "node:util";

const abort = new AbortController();
const executeFile = promisify(execFile);
const execute = (binary, args, options = {}) =>
  executeFile(binary, args, { ...options, signal: abort.signal });
const delay = (ms) => sleep(ms, undefined, { signal: abort.signal });
for (const signal of ["SIGINT", "SIGTERM"]) {
  process.once(signal, () => abort.abort());
}
const repository = fileURLToPath(new URL("..", import.meta.url));
const output = join(repository, "docs", "assets");
const installed = "/Applications/Rex.app";
const rex = join(
  installed,
  "Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
);
const bridge = join(
  homedir(),
  "Library/Application Support/Peekaboo/bridge.sock",
);
const lock = `/private/tmp/multiplexer-capture-${process.getuid()}.lock`;

async function peek(...args) {
  const { stdout } = await execute(
    "peekaboo",
    [...args, "--bridge-socket", bridge, "--json"],
    {
      timeout: 20000,
      maxBuffer: 4 * 1024 * 1024,
    },
  ).catch((error) => {
    if (error.stdout?.trim().startsWith("{")) return error;
    throw error;
  });
  const result = JSON.parse(stdout);
  if (!result.success)
    throw new Error(
      result.error?.message ?? "Peekaboo could not complete the request.",
    );
  return result.data;
}

async function stop(child) {
  if (!child?.pid || child.exitCode !== null || child.signalCode !== null)
    return;
  const exited = once(child, "exit");
  child.kill("SIGTERM");
  const timer = setTimeout(() => child.kill("SIGKILL"), 3000);
  try {
    await exited;
  } finally {
    clearTimeout(timer);
  }
}

if (process.platform !== "darwin" || process.env.CI)
  throw new Error("Capture requires a logged-in macOS desktop.");
const permissions = await peek("permissions", "status");
if (
  permissions.source !== "bridge" ||
  permissions.permissions.some((p) => p.isRequired && !p.isGranted)
) {
  throw new Error(
    "Open the signed Peekaboo.app and grant the required capture permissions.",
  );
}
await mkdir(lock, { mode: 0o700 });
let root, server, desktop;
let saved = false;
try {
  root = await realpath(await mkdtemp("/private/tmp/rexqo-demo-"));
  console.log(`Disposable capture fixture: ${root}`);
  const app = join(root, "Rex Quick Open Demo.app");
  const socket = join(root, "runtime/rex/server.sock");
  const endpoint = pathToFileURL(socket).href.replace(/^file:/, "unix:");
  const config = join(root, "init.lua");
  const profile = join(root, "desktop.sb");
  const project = join(root, "sample-api");
  const helper = join(root, "rex-quick-open");
  const env = {
    PATH: process.env.PATH,
    LANG: "en_US.UTF-8",
    HOME: join(root, "home"),
    CFFIXED_USER_HOME: join(root, "home"),
    ZDOTDIR: join(root, "home"),
    TMPDIR: root,
    XDG_CONFIG_HOME: join(root, "config"),
    XDG_DATA_HOME: join(root, "data"),
    XDG_STATE_HOME: join(root, "state"),
    XDG_CACHE_HOME: join(root, "cache"),
    XDG_RUNTIME_DIR: join(root, "runtime"),
    GIT_CONFIG_GLOBAL: "/dev/null",
    GIT_CONFIG_NOSYSTEM: "1",
    GIT_TERMINAL_PROMPT: "0",
  };
  const run = async (binary, args, cwd = root) =>
    (await execute(binary, args, { cwd, env, timeout: 30000 })).stdout;
  const rexctl = (...args) =>
    run(rex, ["--autostart=false", "-S", endpoint, ...args]);
  const request = async (...args) =>
    JSON.parse(await rexctl(...args, "--json"));
  await Promise.all(
    [
      env.HOME,
      join(root, "runtime/rex"),
      join(project, "src"),
      join(project, "docs"),
    ].map((p) => mkdir(p, { recursive: true })),
  );
  await copyFile(join(repository, "dist/rex-quick-open"), helper);
  await writeFile(
    join(project, "README.md"),
    "# Sample API\n\nA small demo for Quick Open File.\n",
  );
  await writeFile(
    join(project, "src/server.go"),
    `package service\n\nimport "net/http"\n\n// Handler serves the sample API.\nfunc Handler() http.Handler {\n    mux := http.NewServeMux()\n    mux.HandleFunc("/health", func(w http.ResponseWriter, r *http.Request) {\n        w.Write([]byte("ok"))\n    })\n    return mux\n}\n`,
  );
  await writeFile(
    join(project, "src/config.go"),
    "package service\n\nconst Port = 8080\n",
  );
  await writeFile(
    join(project, "docs/architecture.md"),
    "# Architecture\n\nRequest → Router → Handler\n",
  );
  await writeFile(
    join(project, "settings.json"),
    '{"port": 8080, "debug": false}\n',
  );
  await run("git", ["init", "--quiet"], project);
  await run("git", ["add", "."], project);
  await writeFile(
    config,
    `dofile(${JSON.stringify(join(repository, "cmd/rex-quick-open/rex/quick_open.lua"))}){helper=${JSON.stringify(helper)}, rex=${JSON.stringify(rex)}}\n`,
  );
  await execute("/usr/bin/ditto", [installed, app]);
  const plist = join(app, "Contents/Info.plist");
  const settings = JSON.parse(
    (await execute("/usr/bin/plutil", ["-convert", "json", "-o", "-", plist]))
      .stdout,
  );
  for (const key of [
    "CFBundleURLTypes",
    "NSServices",
    "NSDockTilePlugIn",
    "NSUserActivityTypes",
  ])
    delete settings[key];
  settings.CFBundleIdentifier = `org.rex-quick-open.capture-demo.${basename(root)}`;
  settings.SUEnableAutomaticChecks = false;
  await writeFile(plist, JSON.stringify(settings));
  await execute("/usr/bin/plutil", ["-convert", "xml1", plist]);
  await execute("/usr/bin/codesign", ["--force", "--sign", "-", app]);
  await writeFile(
    profile,
    [
      "(version 1)",
      "(allow default)",
      "(deny network-outbound)",
      `(allow network-outbound (remote unix-socket (subpath ${JSON.stringify(root)})))`,
      '(deny process-exec (literal "/bin/launchctl"))',
      `(deny file-write* (subpath ${JSON.stringify(homedir())}))`,
      "",
    ].join("\n"),
  );
  async function launch(binary, args, logName) {
    const log = await open(join(root, logName), "a");
    try {
      const child = spawn(binary, args, {
        cwd: root,
        env,
        stdio: ["ignore", log.fd, log.fd],
      });
      await once(child, "spawn");
      return child;
    } finally {
      await log.close();
    }
  }
  async function waitFor(check, description) {
    const deadline = Date.now() + 15000;
    while (Date.now() < deadline) {
      const result = await check();
      if (result) return result;
      await delay(250);
    }
    throw new Error(`Timed out waiting for ${description}.`);
  }
  server = await launch(
    rex,
    [
      "server",
      "run",
      "--listen",
      endpoint,
      "--state-dir",
      join(root, "server-state"),
      "--config",
      config,
      "--restore=false",
    ],
    "server.log",
  );
  await waitFor(
    async () => (await stat(socket).catch(() => null))?.isSocket(),
    "isolated Rex socket",
  );
  const identity = await request("whoami");
  if (identity.pid !== server.pid || identity.endpoint !== endpoint)
    throw new Error("Unexpected Rex server identity.");
  const session = JSON.parse(
    await rexctl(
      "new",
      "Sample API",
      "--json",
      "--cwd",
      project,
      "--shell=none",
      "--",
      "/bin/sh",
      "-c",
      'printf "Sample API workspace\\n$ git status --short\\n"; git status --short; printf "\\n$ "; exec /bin/sleep 300',
    ),
  );
  const sessionView = await request("session", "inspect", session.session_id);
  const origin = sessionView.windows.find(
    (w) => w.window_id === sessionView.active_window_id,
  );
  await rexctl(
    "block",
    "rename",
    "-s",
    session.session_id,
    origin.focused_block_id,
    "Terminal",
  );
  await rexctl(
    "window",
    "rename",
    "-s",
    session.session_id,
    origin.window_id,
    "Sample API",
  );
  desktop = await launch(
    "/usr/bin/sandbox-exec",
    [
      "-f",
      profile,
      join(app, "Contents/MacOS", settings.CFBundleExecutable),
      "-NSQuitAlwaysKeepsWindows",
      "NO",
      "-ApplePersistenceIgnoreState",
      "YES",
      "-rex.client.remoteControl",
      "YES",
    ],
    "app.log",
  );
  const client = await waitFor(
    async () =>
      (await request("client", "ls")).clients.find(
        (c) => c.principal?.pid === desktop.pid && c.info?.kind === "app",
      ),
    "disposable Rex client",
  );
  // A fresh app identity can initially select its onboarding session. Explicitly
  // select the synthetic checkout before opening or capturing any palette.
  await rexctl(
    "-C",
    client.client_id,
    "do",
    "session.select",
    `session_id=${session.session_id}`,
  );
  const pid = String(desktop.pid);
  async function windows() {
    const result = await peek("window", "list", "--pid", pid);
    await writeFile(
      join(root, "windows.json"),
      JSON.stringify(result, null, 2),
    );
    if (result.target_application_info?.pid !== desktop.pid)
      throw new Error("Unexpected capture process owner.");
    return result.windows.filter((w) => w.is_on_screen);
  }
  const main = await waitFor(
    async () =>
      (await windows()).find(
        (w) =>
          (!w.subrole || w.subrole === "AXStandardWindow") &&
          w.window_title?.includes("Sample API"),
      ),
    "Rex terminal window",
  );
  const target = (w) => ["--pid", pid, "--window-id", String(w.window_id)];
  // Activate only the process registered on the isolated server. The palette
  // cannot be shown by an inactive Rex app on some macOS window spaces.
  await peek("app", "focus", "--pid", pid, "--foreground");
  await waitFor(
    async () =>
      (await windows()).find(
        (w) => w.window_id === main.window_id && w.is_frontmost,
      ),
    "focused disposable terminal",
  );
  const picker = () =>
    waitFor(
      async () => (await windows()).find((w) => w.window_id !== main.window_id),
      "Rex palette",
    );
  const frames = [];
  async function frame(window, name, duration, expected) {
    await delay(400);
    const current = (await windows()).find(
      (w) => w.window_id === window.window_id,
    );
    if (!current) throw new Error(`The ${name} window is no longer visible.`);
    const path = join(root, `${name}.png`);
    const result = await peek(
      "see",
      ...target(window),
      "--capture-engine",
      "modern",
      "--retina",
      "--ocr",
      ...(window.window_id === main.window_id && current.bounds.height > 480
        ? ["--roi", `0,0,${Math.floor(current.bounds.width)},480`]
        : []),
      "--path",
      path,
    );
    frames.push({ name, path, duration });
    await writeFile(
      join(root, `${name}.json`),
      JSON.stringify(result, null, 2),
    );
    if (!expected.test(JSON.stringify(result.ui_elements ?? []))) {
      throw new Error(`Capture ${name} does not show the expected UI.`);
    }
    console.log(`Captured ${name}`);
    return result;
  }
  async function type(window, text) {
    await peek(
      "type",
      text,
      ...target(window),
      "--accept-dispatched",
      "--clear",
      "--foreground",
    );
    await delay(300);
  }
  async function enter(window) {
    await peek("press", "return", ...target(window), "--foreground");
    await delay(500);
  }
  await rexctl("-C", client.client_id, "do", "client.palette.toggle");
  let dialog = await picker();
  await type(dialog, "Quick Open File");
  await frame(dialog, "quick-open-palette", 1.8, /Quick Open File/i);
  await enter(dialog);
  dialog = await picker();
  await frame(dialog, "quick-open-files", 1.6, /Back to command palette/i);
  // The first row returns to Rex's main palette. Select it to exercise Back.
  await enter(dialog);
  dialog = await picker();
  await frame(
    dialog,
    "quick-open-returned-palette",
    1.2,
    /Command Palette Search/i,
  );
  await type(dialog, "Quick Open File");
  await enter(dialog);
  dialog = await picker();
  await type(dialog, "server");
  await frame(dialog, "quick-open-search", 1.8, /server\.go/i);
  await enter(dialog);
  dialog = await picker();
  await frame(dialog, "quick-open-viewers", 2.2, /Back to files/i);
  await enter(dialog);
  dialog = await picker();
  await frame(dialog, "quick-open-back", 1.4, /Back to command palette/i);
  await type(dialog, "server");
  await enter(dialog);
  dialog = await picker();
  await type(dialog, "bat");
  await enter(dialog);
  await waitFor(async () => {
    const view = await request("session", "inspect", session.session_id);
    return JSON.stringify(view).includes("Quick Open File — src/server.go");
  }, "bat preview in the originating window");
  await frame(main, "quick-open-preview", 3.4, /Quick Open File.*server\.go/i);
  // Encoding doesn't need the desktop: release focus as soon as capture ends.
  await stop(desktop);
  await stop(server);

  // Build a short animation from the verified native windows, not the desktop.
  // Normalize changing window sizes before concatenating to one fixed canvas.
  let width = 0,
    height = 0;
  for (const { path } of frames) {
    const png = await readFile(path);
    width = Math.max(width, png.readUInt32BE(16));
    height = Math.max(height, png.readUInt32BE(20));
  }
  const canvasWidth = Math.min(width, 1200);
  const canvasHeight = Math.round((height * canvasWidth) / width);
  const manifest = ["ffconcat version 1.0"];
  for (const f of frames) {
    const normalized = `${f.name}-frame.png`;
    await execute(
      "ffmpeg",
      [
        "-loglevel",
        "error",
        "-nostdin",
        "-i",
        f.path,
        "-vf",
        `scale=${canvasWidth}:${canvasHeight}:force_original_aspect_ratio=decrease,pad=${canvasWidth}:${canvasHeight}:(ow-iw)/2:(oh-ih)/2:color=0x202124`,
        "-frames:v",
        "1",
        join(root, normalized),
      ],
      { timeout: 30000 },
    );
    manifest.push(`file '${normalized}'`, `duration ${f.duration}`);
  }
  manifest.push(`file '${frames.at(-1).name}-frame.png'`);
  await writeFile(join(root, "demo.ffconcat"), `${manifest.join("\n")}\n`);
  await execute(
    "ffmpeg",
    [
      "-loglevel",
      "error",
      "-f",
      "concat",
      "-i",
      "demo.ffconcat",
      "-vf",
      "split[a][b];[a]palettegen[p];[b][p]paletteuse",
      "-fps_mode",
      "vfr",
      "-loop",
      "0",
      "quick-open-demo.gif",
    ],
    { cwd: root, timeout: 30000 },
  );
  await mkdir(output, { recursive: true });
  for (const f of frames) await copyFile(f.path, join(output, `${f.name}.png`));
  await copyFile(
    join(root, "quick-open-demo.gif"),
    join(output, "quick-open-demo.gif"),
  );
  saved = true;
  console.log(`Demo assets saved in ${output}`);
} finally {
  try {
    await stop(desktop);
    await stop(server);
    if (saved) await rm(root, { recursive: true, force: true });
  } finally {
    await rmdir(lock);
  }
}
