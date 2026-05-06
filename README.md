# LandSandBoat FFXI server (LAN-only)

Personal setup that runs LSB and MariaDB in Docker on a Linux host so you
and your friends can play FFXI on the local network.

## Layout (post-2026-05-05 restructure)

This directory **is** the LSB upstream clone (`origin` → LandSandBoat/server),
with personal wrapper files (`Dockerfile`, `docker-compose.yml`, `start-lsb.sh`,
`.env`, `env.example`, `README.md`) sitting on top on the `local` branch.

To update LSB:

```bash
git checkout base && git pull origin base   # pull upstream
git checkout local && git merge base        # rebase wrapper files onto new LSB
docker compose build lsb && docker compose up -d
docker compose exec lsb python3 tools/dbtool.py   # apply schema migrations
```

All server-side LSB customizations (server name, EXP rate, LAN IP, client
version, DB credentials) are set via env vars in `.env` and consumed by LSB's
`settings.cpp` env-var override loader (`XI_<SECTION>_<KEY>` → `xi.settings.<section>.<KEY>`).
**Do not edit `settings/default/*.lua` directly** — those are upstream-tracked
and should stay pristine for clean merges.

The setup steps below were written for the pre-restructure layout where you
copied 5 files onto the host. They're still accurate for *first-time* DB
seeding, GM account creation, the zone IP fix, and troubleshooting — but the
"edit settings/network.lua" parts are obsolete (use `.env` instead).

## Pre-flight

- Static (or reserved) LAN IP for the host — set as `LSB_LAN_IP` in `.env`
- A non-root host user whose uid/gid you'll plug into `PUID`/`PGID` in `.env`
- FFXI ports free on the host: 54001, 54230, 54231, 51220, 54002
- DB ports free on the host: 13306
- Host firewall: ports above reachable from the LAN
- Windows PC ↔ host connectivity: verified (ping + TCP test)
- FFXI client: fully patched on the Windows PC

## Files

| File | Purpose |
| --- | --- |
| `Dockerfile` | Multi-stage build — compiles LSB from source, slim runtime image |
| `docker-compose.yml` | `mariadb` + `lsb` services on host networking |
| `start-lsb.sh` | Container entrypoint — seeds settings, waits for DB, supervises 4 LSB processes |
| `env.example` | Template for `.env` — copy to `.env` and fill in real values |
| `README.md` | This file |

## Setup

### 1. Land the files on the host

Pick a project directory on the host (this setup uses `/volume1/docker/ffxi/`):

```bash
ssh <user>@<host>
mkdir -p /volume1/docker/ffxi
cd /volume1/docker/ffxi
```

Drop the 5 files in via File Station, scp, or however you got here. Then:

```bash
chmod +x start-lsb.sh
cp .env.example .env
chmod 600 .env
nano .env
```

In `.env`, set:

- `LSB_LAN_IP` to the host's LAN IP (clients will connect to this address)
- `DB_PASSWORD` and `DB_ROOT_PASSWORD` to long random strings
- `PUID`/`PGID` to the output of `id -u` / `id -g` on the host

### 2. Build & boot

```bash
docker compose build      # ~10-20 min on first run, mostly compiling LSB
docker compose up -d
docker compose logs -f lsb
```

The entrypoint will:

1. Detect that `./settings/` is empty, copy upstream defaults into it
2. Wait for MariaDB to be healthy
3. Start the four xi_* processes — these will fail on first boot
   because the database hasn't been seeded yet. **That's expected.**

`Ctrl+C` out of the log tail; the container is still running.

### 3. Configure LSB settings

The default settings were copied to `./settings/`. Edit `settings/network.lua`:

```lua
xi.settings.network = {
    SQL_HOST     = "127.0.0.1",
    SQL_PORT     = 13306,         -- match DB_PORT in .env
    SQL_LOGIN    = "xi",
    SQL_PASSWORD = "<your DB_PASSWORD from .env>",
    SQL_DATABASE = "xidb",
    ...
    LOGIN_DATA_IP   = "0.0.0.0",
    LOGIN_DATA_PORT = 54230,
    LOGIN_VIEW_IP   = "0.0.0.0",
    LOGIN_VIEW_PORT = 54001,
    LOGIN_AUTH_IP   = "0.0.0.0",
    LOGIN_AUTH_PORT = 54231,
    LOGIN_CONF_IP   = "0.0.0.0",
    LOGIN_CONF_PORT = 51220,
    ...
}
```

Edit `settings/main.lua` for server name and rates:

```lua
xi.settings.main = {
    SERVER_NAME = "MyServer",   -- max 15 chars; shows on the lobby screen
    EXP_RATE    = 1.0,          -- 5.0 if you want fast leveling
    GIL_RATE    = 1.0,
    DROP_RATE   = 1.0,
    ...
}
```

### 4. Seed the database

```bash
docker compose exec lsb python3 tools/dbtool.py
```

You'll get a menu. Press `r` (Reset DB), confirm, wait a few minutes for it to
load thousands of rows of game data, then press `q` to quit.

### 5. Critical: fix zone IPs

This is the single most important step for LAN play. The `zone_settings` table
stores the IP that the login server tells clients to use when zoning into the
game world. By default it's `127.0.0.1`, which means clients try to connect to
themselves and get FFXI-3001.

```bash
docker compose exec mariadb mariadb -u xi -p xidb
```

At the SQL prompt:

```sql
-- Substitute your LSB_LAN_IP value for <LSB_LAN_IP> below.
UPDATE zone_settings SET zoneip = '<LSB_LAN_IP>' WHERE zoneip = '127.0.0.1';
SELECT zoneid, name, zoneip, zoneport FROM zone_settings LIMIT 5;
EXIT;
```

The SELECT should show your `LSB_LAN_IP` in the zoneip column. If the host's
IP ever changes, re-run the UPDATE with the new value.

### 6. Restart and verify

```bash
docker compose restart lsb
docker compose logs -f lsb
```

You should see all four servers start cleanly, with `xi_map` ending with
something like `Server is ready! Total zones loaded: 230`.

### 7. Create your first GM account

```bash
docker compose exec mariadb mariadb -u xi -p xidb
```

```sql
INSERT INTO accounts (login, password, email, status, gmlevel)
VALUES ('vleango', PASSWORD('your_in_game_password'), 'tha@example.com', 1, 5);
EXIT;
```

`gmlevel = 5` is full GM (for you). Use `0` for normal player accounts you
create for friends.

## Connecting from Windows

On the Windows PC with the patched FFXI client:

1. Drop `xiloader.exe` into the FFXI directory (or use Ashita / Windower)
2. Run: `xiloader.exe --server <LSB_LAN_IP>`
3. Log in with the account you created

## Day-to-day operations

```bash
cd /volume1/docker/ffxi

# Live tail
docker compose logs -f lsb

# Restart game server (keeps DB up)
docker compose restart lsb

# Update LSB to latest base
docker compose build --no-cache lsb
docker compose up -d lsb
docker compose exec lsb python3 tools/dbtool.py   # then '1' to apply migrations

# Edit Lua scripts live - LSB has a file watcher that reloads them
nano settings/main.lua
docker compose restart lsb   # only needed for settings/, not for scripts/
```

## Troubleshooting

**`FFXI-3001` on the client.** Almost always Step 5 was missed or the IP
changed. Check `zone_settings.zoneip` — should match your `LSB_LAN_IP`,
not `127.0.0.1`.

**Login works but stuck on character select.** LOGIN_VIEW port (54001) is
reachable but LOGIN_DATA (54230) isn't. From PowerShell on Windows:
`Test-NetConnection <LSB_LAN_IP> -Port 54230`. If that fails but 54001 works,
something has port 54230 specifically blocked.

**`xi_map` won't start, complains about ZMQ.** `xi_world` didn't start first
or crashed. Check `docker compose logs lsb` — world should be the first
process to come up. The entrypoint sleeps 3 seconds between world and the
others, but a heavily-loaded host may need more.

**Permissions errors writing to `./settings` or `./logs`.** Confirm `id` on
the host returns the same uid/gid you set as PUID/PGID in `.env` — if not,
update those values and rebuild with `docker compose build --no-cache lsb`.

**MariaDB won't start.** Usually a leftover `data/mariadb/` from a previous
attempt with a different root password. To wipe and restart:

```bash
docker compose down
sudo rm -rf data/mariadb
docker compose up -d
```

## Ports reference

| Port | Protocol | Purpose | Bound to |
| --- | --- | --- | --- |
| 54001 | TCP | LOGIN_VIEW (lobby) | LSB_LAN_IP (LAN) |
| 54230 | TCP/UDP | LOGIN_DATA + map zones | LSB_LAN_IP (LAN) |
| 54231 | TCP | LOGIN_AUTH | LSB_LAN_IP (LAN) |
| 51220 | TCP | LOGIN_CONF | LSB_LAN_IP (LAN) |
| 54002 | TCP | Search/AH | LSB_LAN_IP (LAN) |
| 54003 | TCP | ZMQ IPC (internal) | 127.0.0.1 only |
| 13306 | TCP | MariaDB | 127.0.0.1 only |
