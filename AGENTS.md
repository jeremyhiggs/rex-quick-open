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
