# Production deployment

Laravex defaults to **zero-Hex drivers** (CLI DB, RESP `:gen_tcp`, SMTP, S3 `:httpc`). Optional **native Hex clients** activate when configured (`DB_CLIENT=native`, `REDIS_CLIENT=native`, etc.).

## HTTP

- **Development:** `./artisan serve` (built-in listener, Laravel-style DX).
- **Production:** run the release behind **Bandit** or another Elixir HTTP server, terminated by nginx/Caddy/Traefik (TLS, HTTP/2, rate limits). `./artisan serve` is not intended for production traffic volumes.
- Terminate TLS at the reverse proxy; forward `X-Forwarded-*` headers and keep `TrustProxies` enabled in `bootstrap/app.ex`.
- `TRUSTED_PROXIES`: comma-separated proxy IPs/CIDRs, or `*` / `**` to trust **only the calling peer** (not every address). Prefer explicit proxy IPs in production.
- `TRUSTED_HOSTS`: optional host allow-list for `TrustHosts`.

## Encryption

- Set `APP_KEY` (`./artisan key:generate`). Optional `APP_PREVIOUS_KEYS` (comma-separated) lets decrypt succeed during key rotation.

## Database

| `DB_CONNECTION` | Default (`DB_CLIENT=cli`) | Native (`DB_CLIENT=native`) |
|---|---|---|
| `sqlite` | `sqlite3` CLI | Exqlite + DBConnection pool |
| `pgsql` / `postgres` | `psql` CLI | Postgrex pool |
| `mysql` / `mariadb` | `mysql` CLI | MyXQL pool |
| `sqlsrv` | not available | TDS pool |

Multi-connection: `Laravex.Database.Connection.using_connection/2`, query `connection/2`, model `connection/1`. Pool size: `DB_POOL_SIZE` / connection `pool` key.

## Redis

Default RESP over `:gen_tcp`. Set `REDIS_CLIENT=native` for Redix pools; `REDIS_TLS=true` for SSL. Best-effort cluster slot routing via `Laravex.Support.RedisCluster` (not Sentinel).

## Cache / session / queue

| Feature | Drivers |
|---|---|
| Cache | array · file · database · redis · **memcached** |
| Session | file · database · redis · **cookie** |
| Queue | sync · database · deferred · redis · **sqs** |

## Mail

`log` · `array` · `smtp` · **ses** · **postmark** · **resend** (`MAIL_MAILER=…`).

## Filesystems

`FILESYSTEM_DISK=s3` supports single PUT, multipart upload (>5MB), and ranged `stream_get/3`.

## Broadcasting

`BROADCAST_CONNECTION=pubsub` uses a local `Registry` for in-process fan-out (no Reverb/Pusher SaaS).

## Reverb (WebSockets)

- Run `./artisan reverb:start` (default port `REVERB_PORT=8080`). Proxy WebSocket upgrades to that port; keep app HTTP on Bandit/`serve`.
- `BROADCAST_CONNECTION=reverb` publishes to the local Hub (or HTTP to Reverb). Set `REVERB_SCALING_ENABLED=true` plus Redis for multi-node fan-out.
- Cloud alternative: `BROADCAST_CONNECTION=pusher` with `PUSHER_APP_*`.

## Horizon

- Opt-in: `./artisan install:horizon` then `./artisan horizon`. Dashboard at `/horizon` (local env allowed by default).
- Prefer Redis for metrics retention under load; ETS works for single-node.

## Agents / MCP

Optional local agent server: `./artisan mcp:serve` (stdio JSON-RPC). Skills and Cursor MCP config: [`AGENTS_TOOLING.md`](AGENTS_TOOLING.md). Not required in production app processes.

## Checklist

1. `mix compile --warnings-as-errors` / release build in CI
2. Run migrations: `./artisan migrate --force`
3. `mix test` on the target branch
4. Configure process supervisor (systemd, Fly, etc.) for the OTP application + reverse proxy
5. Point health checks at `/up` or JSON `/health`
6. For schedule/queue daemons: `./artisan schedule:work`, `./artisan queue:listen`
7. Set `APP_KEY`; when rotating, keep the old key in `APP_PREVIOUS_KEYS` until sessions/cookies expire
8. Set `TRUSTED_PROXIES` to your reverse-proxy IPs (avoid bare `*` unless the peer is always the proxy)
