# Repository instructions

Keep GitHub Actions YAML declarative. Limit each inline `run` step to five
nonblank lines. Put multi-step logic and branching in checked-in scripts with
named Mise tasks.

Run `mise run format` and `mise run validate` before sharing changes. CI runs
the same checks. Fix lint and security errors. Review complexity, duplication,
and writing warnings. Do not refactor sound code just to lower a metric.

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

Run `mise run lint:smells` for Go complexity, cross-language duplication, and
prose checks. Oxlint checks JavaScript complexity during `mise run lint`.

See [release and installation approach](docs/release-and-installation.md) for the
release gates and shared publishing pattern.
