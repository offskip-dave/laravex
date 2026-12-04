---
name: laravex-inertia
description: >-
  Laravex Inertia frontend (React, Vue, or Svelte). Use when adding pages,
  shared props, Vite assets, or install:inertia scaffolding.
---

# Laravex Inertia

Primary SPA stack after `./artisan install:inertia --react|--vue|--svelte`.

## Server

```elixir
Laravex.Inertia.render("Welcome", %{"appName" => "Laravex"})
Laravex.Inertia.share(%{"auth" => %{user: user}})
```

- `X-Inertia: true` → JSON page object (`component`, `props`, `url`, `version`)
- Otherwise → `resources/views/app.blade.php` root shell with `@inertia` + `@vite`
- Middleware: `Laravex.Http.Middleware.HandleInertiaRequests` (web group when installed)
- Partial reloads: `X-Inertia-Partial-Data` / `X-Inertia-Partial-Component`

## Client paths

| Stack | Entry | Pages |
|---|---|---|
| React | `resources/js/app.tsx` | `resources/js/Pages/*.tsx` |
| Vue | `resources/js/app.js` | `resources/js/Pages/*.vue` |
| Svelte | `resources/js/app.js` | `resources/js/Pages/*.svelte` |

Config marker: `config/inertia.exs`. Dev: package manager install + `npm run dev` (Vite).

## Do not

- Replace mail Blade templates with Inertia
- Invent Phoenix LiveView / contexts for UI
- Skip CSRF on web forms (Inertia uses the web middleware group)
