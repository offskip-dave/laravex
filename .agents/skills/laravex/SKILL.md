---
name: laravex
description: >-
  Work in a Laravex (Laravel-faithful Elixir) app. Use for app layout, Eloquex,
  routes, artisan, Blade mail/errors, and Inertia frontend conventions.
---

# Laravex

Laravex is a **Laravel-faithful** Elixir port: Laravel 13 skeleton layout + thin Illuminate-shaped runtime under `lib/laravex/`. Do **not** introduce Phoenix conventions (`lib/my_app_web`, contexts-as-primary UX, LiveView as default).

## Layout

```
app/           # Models, Http, Providers, Policies
bootstrap/     # App builder + providers
config/        # Laravel-style *.exs maps
database/      # migrations, factories, seeders
public/        # HTTP entry + static assets
resources/     # views (Blade mail/errors), js (Inertia pages after install)
routes/        # web.ex, console.ex (+ api/auth after install)
storage/
tests/         # Feature + Unit (domain folders under Unit/)
artisan        # CLI → mix artisan
lib/laravex/   # Framework runtime
```

## Commands

```bash
mix compile
./artisan list | migrate | serve | tinker | route:list
./artisan make:model Post -m
./artisan install:inertia --react|--vue|--svelte
./artisan install:starter-kit [--react|--vue|--svelte|--blade]
./artisan install:api | install:broadcasting | install:horizon
./artisan reverb:start
./artisan horizon
./artisan mcp:serve
mix test
```

## Conventions (short)

- Bootstrap: `Bootstrap.App.build() |> Laravex.Foundation.Application.create/1`
- Config: `Laravex.Config.Repository.get("app.name")`
- Models: `use Laravex.Eloquex.Model, table: "…"`
- Frontend default after install: **Inertia** (React/Vue/Svelte). Blade remains for mail templates and non-Inertia error pages.
- Realtime: first-party **Reverb** (`BROADCAST_CONNECTION=reverb`) or cloud **Pusher**; queue ops via **Horizon** (`/horizon`).
- Prefer MCP tool `artisan` / `./artisan` over inventing paths.

Dense reference: [`AGENTS.md`](../../../AGENTS.md), framework sync: [`docs/FRAMEWORK.md`](../../../docs/FRAMEWORK.md), multi-provider skills + MCP: [`docs/AGENTS_TOOLING.md`](../../../docs/AGENTS_TOOLING.md).
