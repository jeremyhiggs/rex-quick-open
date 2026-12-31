# Repository instructions

Keep GitHub Actions YAML declarative. Limit each inline `run` step to five
nonblank lines. Put multi-step logic and branching in checked-in scripts with
named Mise tasks.

Run `mise run format` and `mise run validate` before sharing changes. CI runs
the same checks. Fix lint and security errors. Review complexity, duplication,
and writing warnings. Do not refactor sound code just to lower a metric.

For user-visible features, show the same workflow at iPhone size, on a Linux
desktop, and in the native Mac client. Save a screenshot and a short
recording for each. Link them in the README and add them to the PR.
Use a disposable Rex session for each capture.

## Test placement

- **Go** — Keep `*_test.go` files beside the code they test. Use `package main`
  for tests that call unexported functions or share test helpers. For example,
  `file_actions_test.go` calls `revealFile` in `file_actions.go`. A subdirectory
  would create a separate package. Match the build tags of platform-specific
  code. Keep benchmarks in the same package and run them with `mise run bench`.
- **Lua** — Put each suite in `cmd/rex-quick-open/tests/`. Keep `rex/` for
  runtime modules because Amber adds it to the Lua search path. Run each
  suite in its own Lua process so the mock Rex APIs stay isolated.
- **Shell** — Keep workflow and release tests in `scripts/test-*.sh` beside
  the scripts they exercise. Use temporary directories for fixtures.
- **Live checks** — Keep capture drivers in `scripts/` and the reusable
  recorder in `skills/rex-block-capture/scripts/`. Run captures with a
  disposable Rex server. CI runs `scripts/release-smoke.sh` through
  `mise run test:release-binary` on each target after packaging.

Run `mise run test` for the Go, Lua and shell suites. Go discovers its tests
automatically. Add new Lua and shell suites to `[tasks.test]` in `mise.toml`
so `mise run validate` and CI run them too.

## Formatting and linting

Format and lint each language with its pinned tools in `mise.toml`:

| Files         | Format             | Lint                               |
| ------------- | ------------------ | ---------------------------------- |
| Go and go.mod | gofmt, go mod edit | go vet, GolangCI-Lint, go mod tidy |
| Lua           | StyLua             | Lua language server                |
| JavaScript    | Prettier           | Oxlint, Node syntax check          |
| Shell         | shfmt              | ShellCheck                         |
| YAML, JSON    | Prettier           | syntax and tool-specific checks    |
| Markdown      | Prettier           | markdownlint, Vale                 |
| TOML          | Taplo              | Taplo                              |
| INI           | dprint             | Vale configuration validation      |

Run `mise run lint:smells` to find complex Go code, repeated code, and wordy
prose. Oxlint checks JavaScript complexity in `mise run lint`.
Vale checks docs and source comments with Voices, Direct and write-good.
Keep technical terms when they help explain the code. The adverb rule is off
because it flags terms such as read-only even when they matter.
Vale checks comments in Go, Lua, JavaScript, YAML and TOML. It skips shell
scripts because it does not separate comments from code in those files.

See [release and installation approach](docs/release-and-installation.md) for the
release gates and shared publishing pattern.
