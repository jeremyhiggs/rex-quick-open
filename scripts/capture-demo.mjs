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
import { basename, dirname, join } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
import { fileURLToPath, pathToFileURL } from "node:url";
import { promisify } from "node:util";
import {
  mentionCount,
  mentionedCommand,
  scrollToMention,
  selectedMention,
} from "./mentioned-demo.mjs";

const abort = new AbortController();
const executeFile = promisify(execFile);
const execute = (binary, args, options = {}) =>
  executeFile(binary, args, { ...options, signal: abort.signal });
const delay = (ms) => sleep(ms, undefined, { signal: abort.signal });
for (const signal of ["SIGINT", "SIGTERM"]) {
  process.once(signal, () => abort.abort());
}
const repository = fileURLToPath(new URL("..", import.meta.url));
const finderDemo = process.argv.includes("--finder");
const mentionedDemo = process.argv.includes("--mentioned");
const output = mentionedDemo
  ? join(repository, "dist", "mobile-focus")
  : join(repository, "docs", "assets");
const recordVideo =
  finderDemo || mentionedDemo || process.argv.includes("--video");
const installed = "/Applications/Rex.app";
const rex =
  process.env.REX_CAPTURE_CLI ||
  join(installed, "Contents/Helpers/Rex Server.rex/Contents/MacOS/rex");
const bridge = join(
  homedir(),
  "Library/Application Support/Peekaboo/bridge.sock",
);
const lock = `/private/tmp/multiplexer-capture-${process.getuid()}.lock`;

function peek(...args) {
  return peekWithSignal(abort.signal, ...args);
}

async function peekWithSignal(signal, ...args) {
  const { stdout } = await executeFile(
    "peekaboo",
    [...args, "--bridge-socket", bridge, "--json"],
    {
      signal,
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
let root, server, desktop, recorder, finderTarget, closeSession;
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
    PATH: `${dirname(rex)}:${process.env.PATH}`,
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
  await run(helper, ["register", "--config", config]);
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
  const command = mentionedDemo
    ? await mentionedCommand(project)
    : [
        "/bin/sh",
        "-c",
        'printf "Sample API workspace\\n$ git status --short\\n"; git status --short; printf "\\n$ "; exec /bin/sleep 300',
      ];
  const session = JSON.parse(
    await rexctl(
      "new",
      "Sample API",
      "--json",
      "--cwd",
      project,
      "--shell=none",
      "--",
      ...command,
    ),
  );
  closeSession = async () => {
    const cleanup = (...args) =>
      executeFile(rex, ["--autostart=false", "-S", endpoint, ...args], {
        cwd: root,
        env,
        timeout: 6000,
      });
    await cleanup("kill", session.session_id);
    const { stdout } = await cleanup("list", "--json");
    if (
      JSON.parse(stdout).sessions.some(
        (s) => s.session_id === session.session_id,
      )
    )
      throw new Error("The disposable Rex session is still open.");
    closeSession = undefined;
  };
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
  async function focusMain() {
    await peek("app", "focus", "--pid", pid, "--foreground");
    return waitFor(
      async () =>
        (await windows()).find(
          (w) => w.window_id === main.window_id && w.is_frontmost,
        ),
      "focused disposable terminal",
    );
  }
  const focusedMain = await focusMain();
  const frames = [];
  async function frame(name, expected) {
    await delay(400);
    const current = (await windows()).find(
      (w) => w.window_id === main.window_id,
    );
    if (!current) throw new Error(`The ${name} window is no longer visible.`);
    const path = join(root, `${name}.png`);
    const result = await peek(
      "see",
      "--pid",
      pid,
      "--window-id",
      String(main.window_id),
      "--capture-engine",
      "modern",
      "--retina",
      "--ocr",
      ...(!mentionedDemo && current.bounds.height > 480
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
  let pickerBlock;
  const pickerArgs = () => ["-s", session.session_id, "-b", pickerBlock];
  const keys = (...names) => rexctl("send-key", ...pickerArgs(), ...names);
  const screen = () => rexctl("capture", ...pickerArgs(), "--trim");
  async function openViewerMenu() {
    await waitFor(
      async () =>
        (await request("block", "types")).creators.some((creator) =>
          creator.flavors.some(
            (item) =>
              item.flavor === "com.github.jeremyhiggs.quick-open.picker",
          ),
        ),
      "Quick Open picker plugin",
    );
    const result = await request(
      "-C",
      client.client_id,
      "do",
      mentionedDemo ? "quick_open_mentioned_file" : "quick_open_file",
      "-s",
      session.session_id,
      "-b",
      origin.focused_block_id,
    );
    pickerBlock = result.block_id;
    await waitFor(
      async () => (await screen()).includes("matches"),
      "picker results",
    );
    if (mentionedDemo) {
      await waitFor(
        async () =>
          (await screen()).includes(
            `${mentionCount} of ${mentionCount} matches`,
          ),
        "the full mentioned-file list",
      );
      await frame("mentioned-native", /Release checklist/i);
      await scrollToMention(() => keys("down"), delay);
      await waitFor(
        async () => (await screen()).includes(`› ${selectedMention}`),
        selectedMention,
      );
      await frame("mentioned-selection-native", /API request handler/i);
    } else {
      await keys("left");
      for (const letter of "server") await keys(letter);
      await waitFor(
        async () => (await screen()).includes("src/server.go"),
        "search result",
      );
      await frame("quick-open-search", /server\.go/i);
    }
    await keys("enter");
    await waitFor(
      async () => (await screen()).includes("Select a viewer"),
      "viewer menu",
    );
  }
  async function highlightViewer(label) {
    const rows = (await screen())
      .split("\n")
      .filter((row) => /^(› |  )\S/.test(row));
    const index = rows.findIndex((row) => row.slice(2).trim() === label);
    if (index < 0) throw new Error(`The viewer menu has no ${label} row.`);
    const current = rows.findIndex((row) => row.startsWith("› "));
    const steps = index - current;
    if (current < 0) throw new Error("The viewer menu has no selected row.");
    if (steps !== 0)
      await keys(...Array(Math.abs(steps)).fill(steps < 0 ? "up" : "down"));
    await waitFor(
      async () => (await screen()).includes(`› ${label}`),
      `${label} selected`,
    );
  }
  async function selectViewer(label) {
    await highlightViewer(label);
    await keys("--action", "press", "enter");
  }
  if (recordVideo) {
    const inset = ({ x, y, width, height }) => [
      Math.ceil(x + 8),
      Math.ceil(y + 8),
      Math.floor(width - 16),
      Math.floor(height - 16),
    ];
    let rexRegion = inset(focusedMain.bounds);
    let region = rexRegion;
    let finderRegion, rexEnd, finderStart;
    const finderWindows = async () =>
      (await peek("window", "list", "--app", "com.apple.finder")).windows;
    const captureFinder = (name) =>
      peek(
        "see",
        ...finderTarget,
        "--capture-engine",
        "modern",
        "--retina",
        "--ocr",
        "--fresh",
        "--path",
        join(root, name),
      );
    const fitsRecording = ({ bounds: b }) =>
      b.x >= region[0] - 8 &&
      b.y >= region[1] - 8 &&
      b.x + b.width <= region[0] + region[2] + 8 &&
      b.y + b.height <= region[1] + region[3] + 8;
    if (finderDemo) {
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
      const hidden = await captureFinder("finder-preflight.png");
      if (/sidebar/i.test(JSON.stringify(hidden.ui_elements ?? hidden)))
        throw new Error("Finder sidebar is still visible.");
      const refocused = await focusMain();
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
    const recording = join(root, "live.mov");
    const duration = 35;
    recorder = await launch(
      "/usr/sbin/screencapture",
      ["-v", `-V${duration}`, `-R${region.join(",")}`, "-x", recording],
      "recording.log",
    );
    const complete = once(recorder, "exit");
    const started = performance.now();
    await delay(1800);
    if (recorder.exitCode !== null)
      throw new Error("Live capture failed to start.");
    await openViewerMenu();
    if (finderDemo) {
      await highlightViewer("Reveal in Finder");
      await frame("quick-open-finder-action", /Reveal in Finder/i);
      rexEnd = (performance.now() - started) / 1000 - 1;
      await keys("--action", "press", "enter");
      const folder = await waitFor(
        async () =>
          (await finderWindows()).find(
            (w) => String(w.window_id) === finderTarget[3] && w.is_frontmost,
          ),
        "Finder reveal of sample file",
      );
      finderStart = (performance.now() - started) / 1000 - 1;
      if (!fitsRecording(folder))
        throw new Error("Finder window is outside the recorded region.");
      finderRegion = inset(folder.bounds);
      if (finderRegion[2] < videoCrop[2] || finderRegion[3] < videoCrop[3])
        throw new Error("Finder shrank below the final video crop.");
      const result = await captureFinder("quick-open-finder-result.png");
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
      await frame(
        mentionedDemo ? "mentioned-viewers-native" : "quick-open-viewers",
        /Select a viewer/i,
      );
      await selectViewer("bat");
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
        "--action",
        "press",
        "q",
      );
      await waitFor(async () => {
        const view = await request("session", "inspect", session.session_id);
        return !JSON.stringify(view).includes(preview.block_id);
      }, "preview closed on exit");
      await delay(800);
    }
    const elapsed = (performance.now() - started) / 1000;
    if (elapsed >= duration)
      throw new Error("The demo outlasted the recording.");
    const [code] = await complete;
    if (code !== 0) throw new Error("Live capture failed. See recording.log.");
    await mkdir(output, { recursive: true });
    let videoFilter = mentionedDemo
      ? "fps=30,scale=1280:-2"
      : "fps=30,crop=trunc(iw/2)*2:trunc(min(ih\\,iw*0.6)/2)*2:0:0,scale=1280:-2";
    if (finderDemo) {
      const [, , w, h] = videoCrop;
      const offset = (axis, dimension) =>
        `if(lt(t\\,${finderStart.toFixed(2)})\\,${dimension}*${rexRegion[axis] - region[axis]}/${region[axis + 2]}\\,${dimension}*${finderRegion[axis] - region[axis]}/${region[axis + 2]})`;
      const scenes = `select=lt(t\\,${rexEnd.toFixed(2)})+gte(t\\,${finderStart.toFixed(2)})`;
      videoFilter = `fps=30,crop=trunc(iw*${w}/${region[2]}/2)*2:trunc(ih*${h}/${region[3]}/2)*2:${offset(0, "iw")}:${offset(1, "ih")},${scenes},setpts=N,scale=1280:-2`;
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
        (elapsed - 1 - (finderDemo ? finderStart - rexEnd : 0)).toFixed(2),
        "-vf",
        videoFilter,
        "-r",
        "30",
        "-c:v",
        "libx264",
        "-pix_fmt",
        "yuv420p",
        "-movflags",
        "+faststart",
        "-an",
        join(
          output,
          finderDemo
            ? "quick-open-finder.mp4"
            : mentionedDemo
              ? "mentioned-mac.mp4"
              : "quick-open-demo.mp4",
        ),
      ],
      { timeout: 30000 },
    );
    if (finderDemo || mentionedDemo) {
      for (const f of frames.filter((f) =>
        f.name.startsWith(finderDemo ? "quick-open-finder-" : "mentioned-"),
      ))
        await copyFile(f.path, join(output, `${f.name}.png`));
    }
    saved = true;
    console.log(`Live demo saved in ${output}`);
  } else {
    await openViewerMenu();
    await frame("quick-open-viewers", /Select a viewer/i);
    await keys("left");
    await waitFor(
      async () => (await screen()).includes("matches"),
      "return to results",
    );
    await keys("enter");
    await waitFor(
      async () => (await screen()).includes("Select a viewer"),
      "viewer menu",
    );
    await selectViewer("bat");
    await waitFor(async () => {
      const view = await request("session", "inspect", session.session_id);
      return JSON.stringify(view).includes("Quick Open File — src/server.go");
    }, "bat preview in the originating window");
    await frame("quick-open-preview", /Quick Open File.*server\.go/i);
    await closeSession();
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
        await peekWithSignal(
          undefined,
          "press",
          "cmd+option+s",
          ...finderTarget,
          "--foreground",
        ).catch(() => {});
      await peekWithSignal(undefined, "window", "close", ...finderTarget).catch(
        () => {},
      );
    }
    try {
      if (server?.exitCode === null && server.signalCode === null)
        await closeSession?.();
    } finally {
      await stop(desktop);
      await stop(server);
      if (root && (saved || finderDemo))
        await rm(root, { recursive: true, force: true });
    }
  } finally {
    await rmdir(lock);
  }
}
