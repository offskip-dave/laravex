# Agent tooling (skills + MCP)

Laravex ships project Agent Skills and an Elixir MCP server so agents can operate the app without inventing Phoenix paths.

## Skills

Canonical copies live under [`.agents/skills/`](../.agents/skills/) (Agent Skills / Codex / Cursor shared path). The same skills are exposed for other harnesses via symlinks:

| Path | Provider |
|---|---|
| [`.agents/skills/`](../.agents/skills/) | Codex, Cursor, shared standard |
| [`.cursor/skills/`](../.cursor/skills/) | Cursor |
| [`.claude/skills/`](../.claude/skills/) | Claude Code |
| [`.github/skills/`](../.github/skills/) | GitHub Copilot |

| Skill | Use when |
|---|---|
| `laravex` | Layout, Eloquex, routes, general conventions |
| `laravex-inertia` | Inertia pages, shared props, Vite |
| `laravex-artisan` | Migrations, `make:*`, `install:*` recipes |

Edit only under `.agents/skills/` — the other trees symlink there. Dense conventions stay in [`AGENTS.md`](../AGENTS.md).

## MCP server

```bash
./artisan mcp:serve
# or
mix laravex.mcp
```

Line-delimited JSON-RPC over stdio. Tools: `artisan` (allowlisted), `routes`, `config_get`, `env_check`, `project_info`. Destructive artisan commands require `confirm: true`.

### Cursor config example

Copy [`docs/mcp.json`](mcp.json) to `.cursor/mcp.json` (or merge into your user MCP config). If your Cursor build expects an absolute command, use `mix` with args `["laravex.mcp"]` from the project root instead.
