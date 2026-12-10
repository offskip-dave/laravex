---
name: laravex-artisan
description: >-
  Safe Laravex artisan recipes (migrate, make:*, install:*, route:list). Prefer
  MCP artisan tool or ./artisan over inventing file paths.
---

# Laravex Artisan

Prefer `./artisan` or the MCP `artisan` tool (allowlisted). Boot via Mix/`./artisan`; do not invent Phoenix generators.

## Common

```bash
./artisan list
./artisan about
./artisan migrate
./artisan migrate:fresh          # destructive — confirm with user
./artisan db:seed
./artisan route:list
./artisan make:model Post -m
./artisan make:controller PostsController
./artisan make:migration create_posts_table
./artisan install:inertia --react
./artisan install:starter-kit --react
./artisan install:api
./artisan install:broadcasting
./artisan reverb:start
./artisan install:horizon
./artisan horizon
./artisan tinker
./artisan mcp:serve
```

## Safety

- Refuse `db:wipe` / `migrate:fresh` / `migrate:refresh` unless the user explicitly asked.
- After `install:*`, remind: `mix compile`, migrations if needed, and JS install for Inertia.
- Generators write under `app/`, `database/migrations/`, `resources/` — never `lib/my_app_web`.
