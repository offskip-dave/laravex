# Laravex — Agent / contributor notes

Laravex is a **Laravel-faithful** Elixir port of the Laravel 13 application skeleton plus a thin Illuminate-shaped runtime. Do **not** introduce Phoenix directory conventions (`lib/my_app_web`, contexts-as-primary UX, `router.ex` as the public app shape).

Recent framework-port notes (what landed from Laravel 13.x): [`docs/FRAMEWORK.md`](docs/FRAMEWORK.md). Deployment: [`docs/DEPLOY.md`](docs/DEPLOY.md). Agent skills + MCP (Cursor / Claude Code / Codex / Copilot): [`docs/AGENTS_TOOLING.md`](docs/AGENTS_TOOLING.md).

**Frontend:** Blank skeleton stays lean (welcome Blade + mail Blade). Primary SPA path is Inertia via `./artisan install:inertia --react|--vue|--svelte`. Blade remains for mail templates and non-Inertia error pages. `install:starter-kit` defaults to an Inertia stack (prompt / `--react|--vue|--svelte`) with `--blade` for classic auth views.

## Layout (public)

```
app/           # Application code (Models, Http, Providers, …)
bootstrap/     # Application builder + providers list
config/        # Laravel-style *.exs maps (not Mix env files)
database/      # migrations, factories, seeders
public/        # HTTP entry + static assets
resources/     # views, css, js
routes/        # web.ex, console.ex only by default
storage/       # logs, sessions, cache, uploads
tests/         # Feature + Unit (Laravel tests/ layout)
artisan        # CLI → mix artisan
lib/laravex/   # Framework runtime (Illuminate analogue)
```

Optional installables (`./artisan install:api|broadcasting|inertia|starter-kit`) add
`routes/api.ex`, `routes/auth.ex`, `config/broadcasting.exs` / `config/inertia.exs`, Inertia pages or Blade auth views, etc.
Do not commit those into the default tree unless the install step is intentional.

## Commands

```bash
mix compile
./artisan list
./artisan migrate
./artisan migrate:fresh
./artisan db:wipe
./artisan db:seed
./artisan serve
./artisan dev
./artisan make:model Post -m
./artisan route:list
./artisan tinker
./artisan queue:work --once
./artisan schedule:run
./artisan install:api|broadcasting|inertia|starter-kit|horizon
./artisan reverb:start
./artisan horizon
./artisan mcp:serve
mix test
```

`./artisan install:inertia --react|--vue|--svelte` (or interactive select) scaffolds Vite + `resources/js/Pages` + root `app.blade.php`. `./artisan install:starter-kit [--react|--vue|--svelte|--blade]` wires auth on that stack.

`./artisan dev` runs `serve` + `queue:listen` (and `npm run dev` when `package.json` exists), matching Laravel’s `artisan dev`.

Password resets use `Laravex.Auth.Password` + `password_reset_tokens` (wired by `install:starter-kit`).

Inertia: `Laravex.Inertia.render/2`, `share/1`, middleware `HandleInertiaRequests` (web group when installed). Agent MCP: `./artisan mcp:serve` — see [`docs/AGENTS_TOOLING.md`](docs/AGENTS_TOOLING.md).


## Conventions

- Bootstrap via `Bootstrap.App.build() |> Laravex.Foundation.Application.create/1`.
- Routes register in `Routes.Web` / `Routes.Console`; optional `Routes.Api` / `Routes.Auth` after install.
- Config: `Laravex.Config.Repository.get("app.name")` — files under `config/*.exs` except Mix’s `config.exs` / `dev.exs` / `test.exs` / `prod.exs` / `runtime.exs`.
- Models (Eloquex): prefer `use Laravex.Eloquex.Model, table: "…"`. Support `fillable`/`guarded`, `appends`, `touches`, `touch/1`, `refresh`/`fresh`/`replicate`/`increment`/`decrement`, `is_dirty?`/`is_clean?`/`get_original`/`was_changed`/`get_changes`, relations (`has_many`/`has_one`/`belongs_to`/`belongs_to_many` + attach/detach/sync/toggle/update_existing_pivot/sync_without_detaching), `where_has`/`or_where_has`/`where_doesnt_have`/`or_where_doesnt_have`/`has`/`doesnt_have`, `load_missing`/`load_count`/`without`, `find_or_fail`/`first_or_fail`, `first_or_create`/`first_or_new`/`update_or_create`, `upsert`/`insert_or_ignore`/`insert_or_ignore_returning`, batched `with/2`, `with_count/2`, `paginate`/`simple_paginate`, `chunk`/`chunk_by_id`, soft deletes `with_trashed`/`only_trashed`/`restore`/`trashed?`. Query: `join`/`left_join`/`right_join`, `group_by`/`having`/`select_raw`/`distinct`, `when_cond`/`unless_cond`, `latest`/`oldest`, `for_page`, `where_in`/`where_not_in`/`or_where_in`/`or_where_not_in`/`where_between`/`where_not_between`/`or_where_between`/`or_where_not_between`/`where_like`/`or_where_like`, `where_null`/`or_where_null`/`where_exists`/`or_where_exists`, `where_date`/`where_year`/`where_month`/`where_day`/`where_time`/`or_where_date`/`or_where_year`/`or_where_month`/`or_where_day`/`or_where_time`, `where_column`/`or_where_column`, `where_not`/`or_where_not`/`where_all`/`where_any`/`where_none` (short-form second argument is the value; null operator keeps the value), `add_select`, `having`/`or_having`/`having_raw`/`or_having_raw`, `where_raw`/`or_where_raw`. Schema: `create`/`table`/`alter`/`rename`; Blueprint `soft_deletes`/`morphs`/`nullable_morphs`; `has_table?` uses the write connection. Factories: `count/2`, `sequence/1`, `Laravex.Support.Faker`. `Laravex.Database.Model` is a compatibility alias. Feature tests: `Laravex.TestCase` (`get`/`post`/`json`, `acting_as`, `assert_redirected`/`assert_json`/`assert_valid`/`assert_invalid`, `without_vite`).
- Health: plain `/up` plus JSON `/health` (DB ping).
- Middleware: global stack (`TrustProxies`, `TrustHosts`, `HandleCors`, `TrimStrings`, `ConvertEmptyStringsToNull`) then `web` (session/CSRF) or `api` (`throttle:api`, no CSRF). Customize via `with_middleware` in `bootstrap/app.ex` (`prepend_to_group` / `append_to_group` / `prepend_global` / `replace` / `replace_in_group` / `insert_before` / `insert_after` / `remove_from_group`). Aliases: `auth`, `guest`, `verified`, `password.confirm`, `can:ability[,param]`, `ability:…` / `abilities:a,b`, `throttle:60,1` or `throttle:api`, `signed`, `cache.headers:public;max_age=60;etag`.
- CORS: `config/cors.exs` (loaded automatically). Artisan: `env`, `key:generate`, `about`, `down`/`up`, `dev`, `route:cache`/`route:clear`, `optimize`/`optimize:clear`.
- Maintenance: drivers `file` (default), `cache`, `array` via `APP_MAINTENANCE_DRIVER`. File cache locks use `storage/framework/cache/locks` (`lock_path`).
- Request helpers: `wants_json?/1`, `is_json?/1`, `prefetch?/1`, `ajax?/1`, `accepts?/2`, `full_url/1`, `ip/1`, `secure?/1`, `only`/`except`/`keys`/`collect`, `has?`/`has_any?`/`has_all?`/`missing?`/`filled?`/`boolean`/`integer`/`float`/`date`/`string`/`enum`, `when_has`/`when_filled`/`when_missing`/`when_not_has`/`when_not_filled`, `merge`/`replace`/`merge_if_missing`. Filesystem disks: `local`/`s3`; `copy_to_disk`/`move_to_disk` (+ visibility opts). Cache stores: `array`/`file`/`database`/`redis`. Sessions: `file`/`database`/`redis`; Artisan `session:garbage-collect`.
- Blade `@json($var)`, `{!! !!}`, `@links($pager)`, `@isset`/`@empty`, `@once`, `@class([...])`, `@verbatim`, `@props([...])`, `@aware([...])`, `@includeIf`/`@includeWhen`/`@includeUnless`, `@can`/`@cannot`, `@selected`/`@checked`/`@disabled`/`@readonly`/`@required`, `@switch`/`@case`/`@default`/`@break`, `@pushOnce`/`@prepend`/`@prependOnce`; Collection `wrap`/`map_with_keys`/`take`/`skip`/`slice`/`nth`/`get`/`put`/`keys`/`flip`/`sort_keys`/`sort_by_desc`/`partition`/`contains?`/`unique`/`merge`/`implode`/`shuffle`/`random` (string arguments are counts, never callables)/`pad`/`cross_join`/`sliding`/`sole`/`diff`/`intersect`/`when_cond`/`when_empty`/`when_not_empty`/`each_spread`/`map_spread`; LazyCollection `sole`/`select`; Process `inherit_stdio/1`; helpers `blank?`/`filled?`/`data_get`/`data_set`/`abort_if`/`abort_unless`/`throw_if`/`throw_unless`/`previous_url`; `cookie/3` / `cookie_forever/3` / `cookie_expire` via `AddQueuedCookies`.
- Sessions: `file`/`database` only (raises otherwise); flash bag + `flash.now` / `flash()` helpers; `get`/`put`/`pull`/`forget`/`all`/`only`/`keep`/`reflash`/`flush`/`invalidate`/`previous_url`. FormRequest via `form_request:` with `messages/0`/`attributes/0`; `validated/0` returns only rule keys; `model`/`model_or_fail`/`models` (array IDs ignored; nested array IDs dropped). Validation: `bail`, `json`/`ip`/`password`/`current_password`, `ascii`/`hex_color`/`ulid`/`mac_address`, `decimal`/`multiple_of`/`extensions`, `doesnt_start_with`/`doesnt_end_with`/`lowercase`/`uppercase`, `after_or_equal`/`before_or_equal`/`distinct`/`accepted_if`/`declined_if`, `present_if`/`missing`/`missing_if`/`prohibits`, `required_array_keys`/`contains`/`doesnt_contain`, `regex`/`not_regex`, `required_with*`/`exclude_*`/`exclude_with`/`exclude_without`, nested `items.*.field`, `accepted`/`alpha*`/`gt`/`…`, date/file/numeric/url/uuid; extreme scientific exponents rejected; `not_in` numeric-equal reject; SVG needs `image:allow_svg`/`mimes:svg` for `dimensions`. Cache: `has?`/`add`/`pull`/`many`/`put_many`/`forever`/`remember_forever`/`increment`/`decrement`/`lock`/`get_lock`/`release`/`block`. Events: `until`/`dispatch_if`/`dispatch_unless`. Notifications: `later`/`notify_later`/`read_notifications`/`mark_as_unread`. Schema Blueprint emits `CREATE INDEX` for `index: true`. API tokens: abilities, `expires_at`/`last_used_at`, `revoke`/`prune_expired` (`sanctum:prune-expired`). Storage: visibility (`set_visibility`/`get_visibility`), `download`/`response`, `temporary_url`, `missing?`/`last_modified`, `put_file_as`/`all_files`/`all_directories`, `append`/`prepend`, `directories`/`make_directory`/`mime_type`, `asset`/`storage_url`. Artisan: schedule/event/queue batch tools, `db:show`/`model:show`; `make:*` via Generators. Bus chain/batch. JsonResource `when_loaded`/`when_cond`/`merge_when`/`additional`/`wrap`; ResourceCollection (`collects`, `::collection`, paginator links/meta). Redirect: `with_input`/`with_errors`/`refresh`/`intended`/`redirect_intended`/`to_route`/`away`; Response `created`/`no_content`/`with_status`/`with_header`/`with_headers`/`enforce_same_origin`. TrustProxies ignores invalid `X-Forwarded-Prefix`. RateLimiter `attempt`/`hit`/`too_many_attempts?`/`clear`. Mail `cc`/`bcc`/`reply_to` builders + `attachments`/`attach`/`attach_data` + secured markdown HTML escape + `assert_not_sent`. Arr (`map`/`add`/`undot`/`has_any?`/`has_all?`/`first`/`last` callbacks) / Str (`is_email?`/`is_blank?`/`is_not_blank?`/`after_value`/`headline`/`apa`/`password`/`take`/`substr`/`excerpt`/`replace_first`/`replace_last`/`remove`/`contains_all?`/`ulid`/`is_ulid?`/`is_url?`/`is_ascii?`/`is_mac_address?`/`is_uuid?`/`is_json?`/`is_ip?`) helpers. Queue: `release_using_backoff/2`, `when_job_runs_longer_than/2`, `report_using/1`, job `backoff/0` schedule, `retry_for/0` (#[RetryFor] stand-in). Schedule: `when_task_runs_longer_than/2`. DB: `when_transaction_runs_longer_than/2`, `using_read_pdo/1`, `lock_for_update`/`shared_lock`/`lock_for_no_key_update`. Request `is?/2` accepts pattern lists (`api` + `api/*`); Trim/ConvertEmpty enforce 20MiB key-byte limit (`PostTooLargeException`). TrustProxies `*` trusts calling peer only. Crypt tries `APP_PREVIOUS_KEYS`. CookieJar `get`/`forever`/`expire`/`unqueue`/`forget`. Auth Guard `guest?`/`login_using_id`/`once`/`validate_credentials`. Views: `View.share`/`shared`, `AttributeBag`, `RawTemplate`. `Rule.unique/exists` + `where`/`ignore`. `JsonSchema.rules/1` (`uniqueItems` → `distinct`). DB sticky: `records_have_been_modified` / `without_affecting_stickiness` / `query_write`.
- Policies live in `app/Policies/*Policy.ex` and resolve via `Laravex.Auth.Gate` (`before`/`after_check`, `any?`/`none?`, `inspect`/`for_user`, `define`/`forget`/`undefine`).
- Prefer extending `lib/laravex/*` for framework behavior; keep `app/` for application code.

## Out of scope (for now)

- Phoenix generators / LiveView / contexts as the app API
- Inertia SSR Node adapter, full Breeze-like UI kit
- Ably SaaS, Octane/Nova/Passport/Scout/Telescope/Socialite
- Full Illuminate PoC test catalog (thin domain ExUnit under `tests/Unit/<Domain>/` only)

## Drivers (adapter layer)

**Default (zero-Hex):** SQLite/`psql`/`mysql` CLIs, RESP Redis `:gen_tcp`, SMTP `:gen_tcp`, S3 `:httpc`+SigV4, broadcast `log`/`null`/`array`/`pubsub`/`reverb`/`pusher`, Reverb WebSocket on `:gen_tcp`.

**Realtime / queue ops:** `./artisan reverb:start` (first-party Reverb), `BROADCAST_CONNECTION=pusher` (cloud), `./artisan install:horizon` + `./artisan horizon` (dashboard at `/horizon`).

**Optional native Hex** (selected per driver): Exqlite/Postgrex/MyXQL/TDS pools (`DB_CLIENT=native`), Redix (`REDIS_CLIENT=native`, TLS), Memcachex, Req for SES/Postmark/Resend/SQS. Multi-DB via `Connection.using_connection/2`. Cookie sessions, Pennant, LazyCollection, Macroable, Concurrency, Process, Prompts. Artisan: `schedule:work`, `queue:listen`, `db:table`, `vendor:publish`, `make:component|channel|cast|exception|scope`. See `docs/DEPLOY.md`.
