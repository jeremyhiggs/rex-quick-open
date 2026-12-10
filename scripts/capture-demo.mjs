// Capture the real Rex UI with a test server and worktree.
import { execFile, spawn } from "node:child_process";
import { once } from "node:events";
import {
  copyFile,
  mkdir,
  mkdtemp,
  open,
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
const finderDemo = process.argv.includes("--finder");
const recordVideo = finderDemo || process.argv.includes("--video");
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
let root, server, desktop, recorder, finderTarget;
let restoreSidebar = false;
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
    `dofile(${JSON.stringify(join(repository, "cmd/rex-quick-open/rex/quick_open.lua"))}){helper=${JSON.stringify(helper)}, rex=${JSON.stringify(rex)}, platform="darwin"}\n`,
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
  // A fresh app can start in its welcome session. Pick the test checkout
  // before you open or capture the palette.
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
  // Focus the app on the test server, not the user's Rex app. Some Mac
  // spaces need Rex to have focus for the palette to show.
  await peek("app", "focus", "--pid", pid, "--foreground");
  const focusedMain = await waitFor(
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
  async function frame(window, name, expected) {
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
    frames.push({ name, path });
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
      ...(recordVideo ? ["--delay", "80ms"] : []),
    );
    await delay(300);
  }
  async function enter(window) {
    await peek("press", "return", ...target(window), "--foreground");
    await delay(500);
  }
  if (recordVideo) {
    // Record the screen region inside the test window. The palette has
    // its own window, so a recording of the terminal alone would miss it.
    const inset = ({ x, y, width, height }) => [
      Math.ceil(x + 8),
      Math.ceil(y + 8),
      Math.floor(width - 16),
      Math.floor(height - 16),
    ];
    let rexRegion = inset(focusedMain.bounds);
    let region = rexRegion;
    let finderRegion, finderStart;
    const finderWindows = async () =>
      (await peek("window", "list", "--app", "com.apple.finder")).windows;
    const fitsRecording = ({ bounds: b }) =>
      b.x >= region[0] - 8 &&
      b.y >= region[1] - 8 &&
      b.x + b.width <= region[0] + region[2] + 8 &&
      b.y + b.height <= region[1] + region[3] + 8;
    if (finderDemo) {
      // Prepare a new Finder window for the test folder. Hide its sidebar
      // before recording so the capture shows only the sample files.
      const existing = new Set((await finderWindows()).map((w) => w.window_id));
      await execute("/usr/bin/open", ["-R", join(project, "src/config.go")]);
      const folder = await waitFor(
        async () =>
          (await finderWindows()).find(
            (w) => !existing.has(w.window_id) && w.window_title === "src",
          ),
        "new Finder sample window",
      );
      finderTarget = [
        "--app",
        "com.apple.finder",
        "--window-id",
        String(folder.window_id),
      ];
      const sidebar = await peek(
        "see",
        ...finderTarget,
        "--tree",
        "--no-screenshot",
        "--fresh",
      );
      if (/sidebar/i.test(JSON.stringify(sidebar.ui_elements ?? sidebar))) {
        await peek("press", "cmd+option+s", ...finderTarget, "--foreground");
        restoreSidebar = true;
      }
      const hidden = await peek(
        "see",
        ...finderTarget,
        "--capture-engine",
        "modern",
        "--retina",
        "--ocr",
        "--fresh",
        "--path",
        join(root, "finder-preflight.png"),
      );
      if (/sidebar/i.test(JSON.stringify(hidden.ui_elements ?? hidden)))
        throw new Error("Finder sidebar is still visible.");
      await peek("app", "focus", "--pid", pid, "--foreground");
      const refocused = await waitFor(
        async () =>
          (await windows()).find(
            (w) => w.window_id === main.window_id && w.is_frontmost,
          ),
        "focused disposable terminal",
      );
      rexRegion = inset(refocused.bounds);
      const sample = (await finderWindows()).find(
        (w) => w.window_id === folder.window_id,
      );
      if (!sample) throw new Error("The sample Finder window closed.");
      finderRegion = inset(sample.bounds);
      // A window manager can tile the two windows side by side. Record both
      // and crop to the relevant window at the real reveal action.
      const left = Math.min(rexRegion[0], finderRegion[0]);
      const top = Math.min(rexRegion[1], finderRegion[1]);
      const right = Math.max(
        rexRegion[0] + rexRegion[2],
        finderRegion[0] + finderRegion[2],
      );
      const bottom = Math.max(
        rexRegion[1] + rexRegion[3],
        finderRegion[1] + finderRegion[3],
      );
      region = [left, top, right - left, bottom - top];
      console.log(
        `Recording sample windows: ${JSON.stringify({ rexRegion, finderRegion, region })}`,
      );
    }
    const videoCrop = finderDemo
      ? [
          rexRegion[0],
          rexRegion[1],
          Math.min(rexRegion[2], finderRegion[2]),
          Math.min(rexRegion[3], finderRegion[3], 640),
        ]
      : rexRegion;
    const videoPicker = () =>
      waitFor(
        async () =>
          (await windows()).find(
            (window) =>
              window.window_id !== main.window_id &&
              window.bounds.x >= videoCrop[0] &&
              window.bounds.y >= videoCrop[1] &&
              window.bounds.x + window.bounds.width <=
                videoCrop[0] + videoCrop[2] &&
              window.bounds.y + window.bounds.height <=
                videoCrop[1] + videoCrop[3],
          ),
        "palette inside the final video crop",
      );
    const recording = join(root, "live.mov");
    const duration = 35;
    recorder = await launch(
      "/usr/sbin/screencapture",
      ["-v", `-V${duration}`, `-R${region.join(",")}`, "-x", recording],
      "recording.log",
    );
    const complete = once(recorder, "exit");
    const started = Date.now();
    await delay(1800);
    if (recorder.exitCode !== null)
      throw new Error("Live capture failed to start.");
    await rexctl("-C", client.client_id, "do", "client.palette.toggle");
    let dialog = await videoPicker();
    await type(dialog, "Quick Open File");
    await frame(dialog, "quick-open-palette", /Quick Open File/i);
    await enter(dialog);
    dialog = await videoPicker();
    await type(dialog, "server");
    await frame(dialog, "quick-open-search", /server\.go/i);
    await enter(dialog);
    dialog = await videoPicker();
    if (finderDemo) {
      await frame(dialog, "quick-open-finder-action", /Reveal in Finder/i);
      await type(dialog, "Reveal in Finder");
      finderStart = (Date.now() - started) / 1000 - 1;
      await enter(dialog);
      const folder = await waitFor(
        async () =>
          (await finderWindows()).find(
            (w) => String(w.window_id) === finderTarget[3] && w.is_frontmost,
          ),
        "Finder reveal of sample file",
      );
      if (!fitsRecording(folder))
        throw new Error("Finder window is outside the recorded region.");
      finderRegion = inset(folder.bounds);
      if (finderRegion[2] < videoCrop[2] || finderRegion[3] < videoCrop[3])
        throw new Error("Finder shrank below the final video crop.");
      const result = await peek(
        "see",
        ...finderTarget,
        "--capture-engine",
        "modern",
        "--retina",
        "--ocr",
        "--fresh",
        "--path",
        join(root, "quick-open-finder-result.png"),
      );
      if (!/server\.go/i.test(JSON.stringify(result.ui_elements ?? [])))
        throw new Error("Finder did not show the sample file.");
      if (/sidebar/i.test(JSON.stringify(result.ui_elements ?? [])))
        throw new Error("Finder sidebar is visible after reveal.");
      if (
        !result.ui_elements?.some(
          (e) => e.role === "other" && e.label === "server.go",
        )
      )
        throw new Error("Finder did not select server.go.");
      // Keep the file list and omit the blank rows, path and status bars.
      await execute("ffmpeg", [
        "-loglevel",
        "error",
        "-nostdin",
        "-y",
        "-i",
        join(root, "quick-open-finder-result.png"),
        "-vf",
        "crop=iw:min(ih\\,600):0:0",
        "-frames:v",
        "1",
        join(root, "finder-result-cropped.png"),
      ]);
      frames.push({
        name: "quick-open-finder-result",
        path: join(root, "finder-result-cropped.png"),
      });
      const view = await request("session", "inspect", session.session_id);
      if (JSON.stringify(view).includes("Quick Open File —"))
        throw new Error("The Finder action created a preview pane.");
      await delay(2200);
    } else {
      await frame(dialog, "quick-open-viewers", /Back to files/i);
      await type(dialog, "bat");
      await enter(dialog);
      const preview = await waitFor(async () => {
        const view = await request("session", "inspect", session.session_id);
        return view.windows
          .flatMap((window) =>
            window.layers.flatMap((layer) => layer.blocks ?? []),
          )
          .find((block) => block.label === "Quick Open File — src/server.go");
      }, "bat preview in the originating window");
      await delay(1800);
      await rexctl(
        "send-key",
        "-s",
        session.session_id,
        "-b",
        preview.block_id,
        "q",
      );
      await waitFor(async () => {
        const view = await request("session", "inspect", session.session_id);
        return !JSON.stringify(view).includes(preview.block_id);
      }, "preview closed on exit");
      await delay(800);
    }
    const elapsed = (Date.now() - started) / 1000;
    if (elapsed >= duration)
      throw new Error("The demo outlasted the recording.");
    const [code] = await complete;
    if (code !== 0) throw new Error("Live capture failed. See recording.log.");
    await mkdir(output, { recursive: true });
    let videoFilter =
      "fps=30,crop=trunc(iw/2)*2:trunc(min(ih\\,iw*0.6)/2)*2:0:0,scale=1280:-2";
    if (finderDemo) {
      const [, , w, h] = videoCrop;
      const offset = (axis, dimension) =>
        `if(lt(t\\,${finderStart.toFixed(2)})\\,${dimension}*${rexRegion[axis] - region[axis]}/${region[axis + 2]}\\,${dimension}*${finderRegion[axis] - region[axis]}/${region[axis + 2]})`;
      videoFilter = `fps=30,crop=trunc(iw*${w}/${region[2]}/2)*2:trunc(ih*${h}/${region[3]}/2)*2:${offset(0, "iw")}:${offset(1, "ih")},scale=1280:-2`;
    }
    await execute(
      "ffmpeg",
      [
        "-loglevel",
        "error",
        "-nostdin",
        "-y",
        "-ss",
        "1",
        "-i",
        recording,
        "-t",
        (elapsed - 1).toFixed(2),
        "-vf",
        videoFilter,
        "-c:v",
        "libx264",
        "-pix_fmt",
        "yuv420p",
        "-movflags",
        "+faststart",
        "-an",
        join(
          output,
          finderDemo ? "quick-open-finder.mp4" : "quick-open-demo.mp4",
        ),
      ],
      { timeout: 30000 },
    );
    if (finderDemo) {
      for (const f of frames.filter((f) =>
        f.name.startsWith("quick-open-finder-"),
      ))
        await copyFile(f.path, join(output, `${f.name}.png`));
    }
    saved = true;
    console.log(`Live demo saved in ${output}`);
  } else {
    await rexctl("-C", client.client_id, "do", "client.palette.toggle");
    let dialog = await picker();
    await type(dialog, "Quick Open File");
    await frame(dialog, "quick-open-palette", /Quick Open File/i);
    await enter(dialog);
    dialog = await picker();
    await frame(dialog, "quick-open-files", /Back to command palette/i);
    // The first row returns to Rex's main palette. Select it to exercise Back.
    await enter(dialog);
    dialog = await picker();
    await frame(
      dialog,
      "quick-open-returned-palette",
      /Command Palette Search/i,
    );
    await type(dialog, "Quick Open File");
    await enter(dialog);
    dialog = await picker();
    await type(dialog, "server");
    await frame(dialog, "quick-open-search", /server\.go/i);
    await enter(dialog);
    dialog = await picker();
    await frame(dialog, "quick-open-viewers", /Back to files/i);
    await enter(dialog);
    dialog = await picker();
    await frame(dialog, "quick-open-back", /Back to command palette/i);
    await type(dialog, "server");
    await enter(dialog);
    dialog = await picker();
    await type(dialog, "bat");
    await enter(dialog);
    await waitFor(async () => {
      const view = await request("session", "inspect", session.session_id);
      return JSON.stringify(view).includes("Quick Open File — src/server.go");
    }, "bat preview in the originating window");
    await frame(main, "quick-open-preview", /Quick Open File.*server\.go/i);
    await stop(desktop);
    await stop(server);
    await mkdir(output, { recursive: true });
    for (const f of frames)
      await copyFile(f.path, join(output, `${f.name}.png`));
    saved = true;
    console.log(`Demo assets saved in ${output}`);
  }
} finally {
  try {
    await stop(recorder);
    if (finderTarget) {
      if (restoreSidebar)
        await peek(
          "press",
          "cmd+option+s",
          ...finderTarget,
          "--foreground",
        ).catch(() => {});
      await peek("window", "close", ...finderTarget).catch(() => {});
    }
    await stop(desktop);
    await stop(server);
    // Delete raw Finder video and images even if the task fails.
    if (root && (saved || finderDemo))
      await rm(root, { recursive: true, force: true });
  } finally {
    await rmdir(lock);
  }
}
