import { mkdir, writeFile } from "node:fs/promises";
import { dirname, join } from "node:path";

const mentions = [
  ["API request handler", "src/server.go:6"],
  ["Service overview", "README.md"],
  ["Platform notes", "docs/platform.md"],
  ["Request tracing", "docs/tracing.md"],
  ["Error codes", "docs/errors.md"],
  ["Service config", "settings.json"],
  ["API examples", "docs/examples.md"],
  ["Client setup", "docs/client.md"],
  ["Terminal notes", "docs/terminal.md"],
  ["Storage schema", "data/schema.md"],
  ["Backup steps", "ops/backup.md"],
  ["Restore steps", "ops/restore.md"],
  ["Database guide", "docs/database.md"],
  ["Queue design", "docs/queues.md"],
  ["Health checks", "ops/health.md"],
  ["Traffic limits", "ops/limits.md"],
  ["Service metrics", "ops/metrics.md"],
  ["Log fields", "docs/logs.md"],
  ["On-call notes", "ops/on-call.md"],
  ["Incident notes", "ops/incident.md"],
  ["Network guide", "docs/network.md"],
  ["TLS rollout", "ops/tls.md"],
  ["Cache policy", "docs/cache.md"],
  ["Request retries", "docs/retries.md"],
  ["API architecture", "docs/architecture.md"],
  ["Dependency notes", "docs/deps.md"],
  ["Profiling guide", "docs/profiling.md"],
  ["Smoke tests", "tests/smoke.md"],
  ["Integration tests", "tests/integration.md"],
  ["Local test data", "tests/fixtures.md"],
  ["CI runbook", "ops/ci.md"],
  ["Package layout", "docs/packages.md"],
  ["Binary checks", "ops/binaries.md"],
  ["Deploy steps", "ops/deploy.md"],
  ["Rollback steps", "ops/rollback.md"],
  ["Staging guide", "ops/staging.md"],
  ["Preview notes", "docs/preview.md"],
  ["Generated report", "dist/report.txt"],
  ["Host inventory", "ops/hosts.md"],
  ["Migration notes", "docs/migration.md"],
  ["Review checklist", "docs/review.md"],
  ["API changelog", "docs/changes.md"],
  ["Routing notes", "docs/routes.md"],
  ["Service settings", "docs/settings.md"],
  ["Quick start", "docs/quick-start.md"],
  ["Test summary", "tests/summary.md"],
  ["Deployment log", "dist/deploy.txt"],
  ["Release checklist", "ops/release.md"],
];

export const mentionCount = mentions.length;
export const selectedMention = mentions[0].join(" · ");

export async function mentionedCommand(checkout) {
  for (const [label, reference] of mentions) {
    const file = join(checkout, reference.split(":")[0]);
    await mkdir(dirname(file), { recursive: true });
    await writeFile(file, `# ${label}\n`, { flag: "wx" }).catch((error) => {
      if (error.code !== "EEXIST") throw error;
    });
  }
  const transcript = [
    "Sample API workspace",
    "",
    ...mentions.map(([label, path]) => `[${label}](${path})`),
    "",
    "$ ",
  ].join("\n");
  return [
    "/bin/sh",
    "-c",
    'printf "%s" "$1"; exec /bin/sleep 300',
    "mentioned-demo",
    transcript,
  ];
}

export async function scrollToMention(down, pause) {
  for (let step = 1; step < mentionCount; step++) {
    await down();
    await pause(step <= 4 ? 360 : 145);
  }
}
