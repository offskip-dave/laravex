# Laravel framework sync

Laravex tracks **Laravel 13.x** (skeleton `laravel/laravel` + framework `laravel/framework`) with a thin Illuminate-shaped runtime under `lib/laravex/`. Ports favor security fixes and high-ROI APIs; Cloud, Horizon, Predis SaaS paths, and PHP/CI-only changes stay out of scope (see `AGENTS.md`).

**Frontend direction:** keep the blank skeleton lean (welcome Blade). Primary SPA path is Inertia (`install:inertia` / starter-kit stacks). Blade stays for mail and non-Inertia errors. Agent skills + MCP: [`AGENTS_TOOLING.md`](AGENTS_TOOLING.md).

Contributor surface for “what exists” is [`AGENTS.md`](../AGENTS.md). This page is the short changelog of recent framework ports.

## Recent ports (v13.44 → v13.45.x + frontend/agents)

| Area | Notes |
|---|---|
| Inertia / agents | `Laravex.Inertia`, `install:inertia` / starter-kit stacks, MCP `mcp:serve`, multi-provider skills (`.agents` / `.cursor` / `.claude` / `.github`) |
| FormRequest | `model` / `model_or_fail` ignore array IDs; `models` drops nested array IDs |
| Validation | Extreme scientific exponents rejected; `not_in` numeric-equal; typed `doesnt_contain`; SVG needs explicit allow for `dimensions`; non-string guards on string rules; date compare fails cleanly |
| HTTP | `Request.is_json?/1`, `prefetch?/1`; `is?/2` pattern lists; JSON exceptions for `api` + `api/*`; TrustProxies `*` = calling peer only; redirect authority backslash normalize; Trim/ConvertEmpty 20 MiB key-byte limit |
| Encryption | Decrypt tries `APP_PREVIOUS_KEYS` / `app.previous_keys` |
| Database | `when_transaction_runs_longer_than/2`, `using_read_pdo/1`, `lock_for_update` / `shared_lock` / `lock_for_no_key_update` |
| Queue | `when_job_runs_longer_than/2`, `report_using/1`, backoff / `retry_for` |
| Mail / views | Secured markdown HTML escape; `AttributeBag`, `RawTemplate` |
| JsonSchema | `JsonSchema.rules/1` (`uniqueItems` → `distinct`) |

## Tests

Mirror Laravel’s domain layout under `tests/Unit/` (not versioned “port” files):

```
tests/Unit/Validation/
tests/Unit/Http/ (+ Middleware/)
tests/Unit/Foundation/
tests/Unit/Database/
tests/Unit/Encryption/
tests/Unit/Queue/
tests/Unit/Support/
tests/Unit/View/
tests/Unit/JsonSchema/
tests/Unit/Filesystem/
tests/Unit/Console/
tests/Unit/Inertia/
tests/Unit/Mcp/
```

Add coverage next to the matching domain (e.g. `ValidationNotInRuleTest` → `tests/Unit/Validation/validation_not_in_rule_test.exs`).

## How to port the next release

1. Diff `laravel/framework` from the last tagged tip Laravex absorbed.
2. Skip Cloud / Horizon / Predis / CI / PHP-version-only commits.
3. Prefer security and validation/HTTP/DB API parity; extend the domain ExUnit file; update this table and `AGENTS.md` conventions.
