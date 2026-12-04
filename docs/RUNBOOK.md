# Operations Runbook — dice-simulator + dice-dashboard

Single source of truth for **running, deploying and recovering** the system.
Written 2026-12-04, verified against the live deployment.

If you are an agent or a human picking this up cold: read this file, then
`AGENTS.md` (repo rules), then `dice-dashboard/docs/DEPLOY_LIGHTSAIL.md`
(step-by-step deploy). Everything you need to avoid guessing is here.

> ⚠️ Real money: `bin/fusion_native.py --live`, the Gambler.Bot scripts and the
> dashboard's **Run Live** button place real bets. Default is mock/simulation.
> Never run live paths unless the user explicitly asks, and never print or
> commit a Stake key.

---

## 1. TL;DR (the 20-second version)

```
browser → https://32-236-222-3.sslip.io   (Lightsail: static build + Caddy/TLS)
              └─ /api/* → 100.110.26.16:7374   (Android phone, Termux, Tailscale)
                            └─ ~/dice-lab/config/fusion.env  (LIVE config, real file)
```

- **Nothing runs on the home PC.** The PC is only a dev machine now.
- **The phone is the live API.** If it sleeps/dies, the site still loads and SIM
  still works; LIVE and config saves fail (502).
- **LIVE must leave from a residential IP** (Stake/Cloudflare rejects AWS).
- The deployed dashboard's config lives on the **phone**, not on Lightsail.

Health check (works from anywhere):

```bash
curl -s https://32-236-222-3.sslip.io/api/health
# {"status":"ok","service":"dice-dashboard-live-api"}
```

---

## 2. Inventory

### Public edge

| Item | Value |
|---|---|
| URL | <https://32-236-222-3.sslip.io> |
| Static IP / instance | `32.236.222.3` / Lightsail `dice-lab` (`micro_3_2`, Ubuntu 24.04, `ap-southeast-2a`) |
| Web root | `/var/www/dice` (`frontend/dist`) |
| Reverse proxy | `/etc/caddy/Caddyfile` → `handle /api/*` → `reverse_proxy 100.110.26.16:7374` |
| SSH | `ssh -i ~/.ssh/dice-lab-key.pem ubuntu@32.236.222.3` |
| Tailscale IP | `100.119.5.0` |
| Repo checkout | `/opt/dice-lab` (HEAD is old `2cccb70`; files were deployed by `scp`) |
| `dice-api` systemd unit | may be `active`; **unused** — Caddy does not proxy to it |

### Live API host (Android / Termux)

| Item | Value |
|---|---|
| Tailscale IP | `100.110.26.16` |
| SSH | `ssh -p 8022 -i ~/.ssh/dice-termux u0_a331@100.110.26.16` (port **8022**, not 22) |
| App root | `~/dice-lab` → `dice-dashboard/backend/live_api.py`, `lib/stake_api.py`, `config/fusion.env` |
| Python | 3.14.x (`python`) |
| Pinned deps | `fastapi==0.115.6`, `pydantic==1.10.27`, `uvicorn==0.52.4` |
| Supervisor | runit via `termux-services`: `$PREFIX/var/service/dice-api` |
| Service env | `DASHBOARD_API_HOST=0.0.0.0`, `DASHBOARD_API_PORT=7374` |
| Logs | `~/dice-lab/logs/service/current` (svlogd, timestamped) |
| Helpers | `~/dice-lab/start-api.sh`, `~/dice-lab/stop-api.sh` |
| Boot hook | `~/.termux/boot/10-dice-lab.sh` (needs **Termux:Boot** from F-Droid) |
| SSOT variables | `~/ssot/bootstrap/nodes/TERMUX.node.env` → `NODE_TERMUX_IP`, `NODE_TERMUX_HOST`, `NODE_TERMUX_USER`, `NODE_TERMUX_PORT` |
| Free space | ~25 GB on `/data` (checked 2026-12-04) |

### Home PC (dev only)

| Item | Value |
|---|---|
| Tailscale IP | `100.69.181.45` |
| Backend | **not running** (PID killed 2026-12-04); port 7374 free |
| Keys | `~/.ssh/dice-lab-key.pem` (Lightsail), `~/.ssh/dice-termux` (phone) |
| Egress IP at migration | `27.130.185.58` — same as the phone (same WAN). Will change if the ISP changes it. |

---

## 3. Health checks (copy-paste)

```bash
# public chain
curl -s https://32-236-222-3.sslip.io/api/health
curl -s https://32-236-222-3.sslip.io/api/fusion/config | head -c 200

# phone directly (needs Tailscale on the PC)
curl -s --max-time 8 http://100.110.26.16:7374/api/health

# phone service state + log tail
ssh -p 8022 -i ~/.ssh/dice-termux u0_a331@100.110.26.16 \
  'export SVDIR="$PREFIX/var/service"; sv status dice-api; tail -3 ~/dice-lab/logs/service/current'

# Caddy actually points at the phone
ssh -i ~/.ssh/dice-lab-key.pem ubuntu@32.236.222.3 \
  'grep -n reverse_proxy /etc/caddy/Caddyfile; systemctl is-active caddy'
```

Expected: public `200`, phone `200`, `sv status` = `run: dice-api: (pid N)`, Caddy `active`.

---

## 4. Deploy

### Frontend (normal update)

```bash
cd dice-dashboard/frontend && npm run build
ssh -i ~/.ssh/dice-lab-key.pem ubuntu@32.236.222.3 \
  "sudo tar czf /var/backups/dice-web-$(date +%Y%m%d-%H%M%S).tgz -C /var/www dice"
ssh -i ~/.ssh/dice-lab-key.pem ubuntu@32.236.222.3 \
  "rm -rf /var/www/dice/assets /var/www/dice/index.html"
scp -r -i ~/.ssh/dice-lab-key.pem frontend/dist/. ubuntu@32.236.222.3:/var/www/dice/
curl -s https://32-236-222-3.sslip.io/ | grep -o 'assets/index-[^"]*\.js'
```

Rollback: `sudo tar xzf /var/backups/dice-web-<stamp>.tgz -C /var/www`.

### Backend — first time / rebuilt phone

```bash
ssh -p 8022 -i ~/.ssh/dice-termux u0_a331@100.110.26.16 'bash -s' \
    < dice-dashboard/deploy/termux-setup.sh
```

Installs the pinned deps, writes `$PREFIX/var/service/dice-api/{run,log/run}`,
`sv-enable`s it, holds a wakelock, creates the Termux:Boot hook and the
start/stop helpers. **Idempotent; never touches the phone's config.**

### Backend — routine code change

```bash
bash dice-dashboard/deploy/termux-sync.sh            # code + restart
bash dice-dashboard/deploy/termux-sync.sh --config   # also seed config IF MISSING
```

### Config change

Preferred: dashboard 💎 Fusion tab (debounced ~600 ms, `Save → fusion.env`
writes immediately), or:

```bash
curl -s -X POST https://32-236-222-3.sslip.io/api/fusion/config \
  -H 'Content-Type: application/json' -d '{"config":{"stopProfit":0.5}}'
```

CLI equivalent (on whichever machine owns the file):

```bash
python bin/set-config.py --file config/fusion.env KEY=VALUE
```

---

## 5. Service control on the phone

```bash
ssh -p 8022 -i ~/.ssh/dice-termux u0_a331@100.110.26.16
export SVDIR="$PREFIX/var/service"      # REQUIRED for non-login SSH shells

sv status dice-api
sv restart dice-api                     # use this after editing run/run
sv down dice-api && sv up dice-api      # hard cycle
sv up dice-api                          # start only; does NOT restart a running service
tail -f ~/dice-lab/logs/service/current
```

`sv-enable dice-api` makes it start with the service daemon; `sv-disable`
removes it. runit auto-restarts the process on crash.

**Reboot:** services come back when Termux is opened. With Termux:Boot installed,
`~/.termux/boot/10-dice-lab.sh` starts it with zero taps.

---

## 6. Config model

| Thing | Where |
|---|---|
| LIVE config used by the deployed API | phone `~/dice-lab/config/fusion.env` (33 whitelisted keys) |
| Local/repo config | `config/fusion.env` in git (`STAKE_API_KEY` intentionally empty) |
| Browser cache | `localStorage` (fast paint only; file wins) |
| Write path | `POST /api/fusion/config` in `live_api.py` |

Write-path rules (do not weaken):

- Only keys in `_FUSION_ENV_MAP` are writable; the rest are ignored.
- Anything matching `API_KEY` / `TOKEN` / `SECRET` is rejected → a browser can
  never overwrite `STAKE_API_KEY`.
- Rewrite is atomic (temp + replace), preserves line order, sections and Thai
  comments.
- Unchanged values are skipped (`written: 0`) so saving the whole form is cheap.
- Monitor force-re-reads the file before every SIM and LIVE run.

**The API key is never stored.** It is sent per request from React state and
dropped on reload. The tracked env file ships it empty.

---

## 7. Failure modes → fix

| Symptom | Cause | Fix |
|---|---|---|
| `/api/*` = **502** on the public URL | phone asleep, Termux killed, runit down, or Tailscale off | open Termux; `sv status dice-api`; `~/dice-lab/start-api.sh`; check Tailscale |
| `/api/*` = **502**, phone health `200` | Caddy target wrong | `grep reverse_proxy /etc/caddy/Caddyfile` → must be `100.110.26.16:7374`; reload caddy |
| `/api/*` = **404** locally | second Vite instance on :3000 without proxy | `netstat -ano \| findstr :3000`, kill extras, restart `start.bat` |
| Fusion edits snap back | POST failed (no backend / file not writable) | look for the red error line in the panel; check `POST /api/fusion/config` |
| `GET /api/fusion/config` shows stale values | reading from localStorage while offline | it is a cache; fix the API and press **⟳ fusion.env** |
| LIVE bar never connects | backend down (local) or phone offline (deployed) | same as 502 |
| `Amount too small` | balance below currency minimum (POL 0.01, USDT 0.0001) | fund the account; wiring is fine |
| `Stake API GraphQL error: You are not allowed to do that.` | empty/invalid key (e.g. loaded from the empty env file) | paste the real key in the LIVE bar |
| bare `curl stake.bz` returns **403** from PC *and* phone | Cloudflare bot check | expected; the real client sends proper headers — don't "debug" this |
| `remote: fatal error in commit_refs_rules` on push | GitHub-side rule-evaluation failure, not a rule violation | retry; if it persists see §9 |
| Termux service dies when screen off | battery optimization | Android → Apps → Termux → Battery → **Unrestricted** + wakelock (already in the run script) |
| `sv: command not found` / "unable to change to service directory" | `SVDIR` not exported in that shell | `export SVDIR="$PREFIX/var/service"` |
| `fastapi ... TypeAdapter` / pydantic build errors | pydantic v2 or FastAPI ≥ 0.120 on Termux | pin `fastapi==0.115.6`, `pydantic==1.*`; always `pip install --only-binary=:all:` |

---

## 8. Do NOT run

| Command | Why |
|---|---|
| `dice-dashboard/deploy/publish.sh` | old S3/Amplify flow; retired |
| `dice-dashboard/deploy/lightsail-setup.sh` | rewrites Caddyfile to a **local** `127.0.0.1:7374` proxy (kills `/api`), starts a box-local API (Cloudflare-blocked), resets the git checkout |
| `install.sh` | appends to `~/.bashrc` / `~/.zshrc` |
| `update.sh` | overwrites `lib/maths.sh` via external `gclone` / `g` aliases |
| `git reset --hard` in `/opt/dice-lab` | the server's files were deployed by `scp`; a reset reverts them to the old `2cccb70` tree |
| `bin/fusion_native.py --live` / `--status` | real money / opens a live session — only on explicit request |
| anything that prints/copies `STAKE_API_KEY` | secret |

---

## 9. Git / CI notes

- Remote: `https://github.com/civenz-035/math-simulator.git`, branch `master`.
  Repo is **public**, owner is a user (no org).
- `git push` works (verified 2026-12-04, `0a1ce16`).
- **`commit_refs_rules`** is GitHub's internal ruleset evaluation. Two very
  different messages:
  - `GH013: Repository rule violations...` → a real ruleset violation.
  - `fatal error in commit_refs_rules` → GitHub's rule engine failed (≈ HTTP
    500). Nothing is wrong with the commits.
- Diagnostics:

  ```bash
  gh api "repos/civenz-035/math-simulator/rulesets?includes_parents=true" --jq 'length'
  gh api repos/civenz-035/math-simulator/rules/branches/master
  gh api repos/civenz-035/math-simulator --jq '.owner.type + " " + .visibility'
  ```

  `0` + `[]` + `User public` = server-side glitch → retry later.
- If a ruleset really exists: <https://github.com/civenz-035/math-simulator/settings/rules>
  — fix the offending **commit message pattern / author email pattern**, or add
  a bypass for repository admins. Org-level rulesets need an org owner.
- There is **no CI**, no test runner, no lint/build pipeline in the repo. Tests
  are the plain Node scripts under `dice-dashboard/tests/`.

---

## 10. QA checklist after any backend/frontend change

```bash
# 1. local build must typecheck
cd dice-dashboard/frontend && npm run build

# 2. API sanity (phone)
curl -s http://100.110.26.16:7374/api/health
curl -s http://100.110.26.16:7374/api/fusion/config | python -c "import sys,json;d=json.load(sys.stdin);print(d['ok'],d['keys'])"

# 3. public chain
curl -s -o /dev/null -w '%{http_code}\n' https://32-236-222-3.sslip.io/api/health

# 4. write path (then restore!)
curl -s -X POST https://32-236-222-3.sslip.io/api/fusion/config \
  -H 'Content-Type: application/json' -d '{"config":{"stopProfit":0.55}}'
ssh -p 8022 -i ~/.ssh/dice-termux u0_a331@100.110.26.16 \
  'grep FUSION_STOP_PROFIT ~/dice-lab/config/fusion.env'
curl -s -X POST https://32-236-222-3.sslip.io/api/fusion/config \
  -H 'Content-Type: application/json' -d '{"config":{"stopProfit":0.5}}'
```

UI detail: `StableNumberInput` commits **on blur** — fill the field, then press
Tab/Enter, otherwise the value never reaches React state.

Full pass log: `dice-dashboard/docs/TEST_REPORT.md`.

---

## 11. Known limits / not verified

- **A real LIVE round with a valid key has never been run end-to-end** (the key
  is never stored). Verify via Monitor → 💎 Fusion Bot → LIVE → `🔌 Check`
  (balance) and a 1-round run with a minimum bet.
- LIVE supports **Mode 1 (Wager)** and **Mode 2 (Profit)** only; no CLI modes
  3–5. Vault is virtual (`balance = api_balance - vault`), not a separate
  account.
- `live_api.py` keeps runs in memory; no session persistence.
- The phone uses the home WAN; if the ISP changes the public IP, Cloudflare may
  re-challenge until the next successful real request (nothing to configure).
- Android may still kill Termux on aggressive OEM battery managers even with
  Unrestricted; check after a day of idle.
- The Lightsail box still has an unused `dice-api` systemd unit; harmless while
  Caddy proxies to the phone. Do not "fix" `/api` by starting it.

---

## 12. Security / secrets

- Never commit or print a Stake key. `config/fusion.env` in git has
  `STAKE_API_KEY=` empty with a comment saying to export it.
- Phone SSH is key-only on 8022, reachable only inside the Tailscale tailnet.
- The phone binds `0.0.0.0:7374`, so it is also reachable on the home LAN. No
  router port-forward exists. Caddy reaches it over Tailscale.
- The public site has **no basic auth**. Anyone with the URL can read
  `/api/fusion/config` (non-secret keys only) and could trigger a run *if* they
  had a valid key. Add `basic_auth` in Caddy if that changes.
- Before sharing logs or screenshots, check for keys / balances.

---

## 13. Recovery scenarios

### Phone replaced / Termux wiped

1. Install Termux + Tailscale + (Termux:Boot) from F-Droid/Play.
2. `pkg install openssh`, start sshd, add the pubkey:
   `ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBAVCbDgs5ZxvFIalku4WzNIC/zroVDVXku+bk7Yxyr9 dice-termux`
3. From the PC: pipe `deploy/termux-setup.sh`, then
   `deploy/termux-sync.sh --config`.
4. Update Caddy if the new Tailscale IP differs.
5. Restore the config from the last backup (see below), then run the QA checklist.

### Restore config from a backup

```bash
scp -P 8022 -i ~/.ssh/dice-termux \
  config/fusion.env.phone-YYYYMMDD \
  u0_a331@100.110.26.16:~/dice-lab/config/fusion.env
ssh -p 8022 -i ~/.ssh/dice-termux u0_a331@100.110.26.16 \
  'export SVDIR="$PREFIX/var/service"; sv restart dice-api'
```

### Move the API back to the PC (temporary)

```powershell
$env:DASHBOARD_API_HOST = "100.69.181.45"
python dice-dashboard\backend\live_api.py
```

then point Caddy at `100.69.181.45:7374`, reload, and remember to point it back.

### Lightsail box lost

Recreate the instance, install Caddy, copy `frontend/dist` to `/var/www/dice`,
use the Caddyfile block from `dice-dashboard/docs/DEPLOY_LIGHTSAIL.md`. The API
on the phone is unaffected.

---

## 14. Android settings that must stay

| Setting | Value |
|---|---|
| Termux battery | **Unrestricted** |
| Tailscale | **Always-on VPN** |
| Charger | plugged in |
| Wi-Fi | home network (residential IP for Stake) |
| Termux:Boot | installed if zero-touch restart is wanted |

---

## 15. Local development (not production)

```bash
cd dice-dashboard
./start.sh          # Linux/WSL/macOS
start.bat           # Windows (start.ps1)
start.bat -Sim      # frontend only, no live API
```

Bind/ports: Vite `3000`, FastAPI `7374`. Vite proxies `/api` to
`DASHBOARD_API_URL` (default `http://127.0.0.1:7374`). `DASHBOARD_API_HOST`
defaults to `127.0.0.1`; the launchers bind the PC's Tailscale IP only when you
want the deployed site to use the PC.

---

## 16. Agent / desktop gotchas

- **`git status` false positive**: on Windows, `config/fusion.env` can show as
  modified because of CRLF. Run `git update-index --really-refresh` before
  believing it; never "fix" it by rewriting the file.
- **Kill a port owner (Git Bash)**: `netstat -ano | findstr :7374` then
  `taskkill //PID <pid> //F` (double slash; single slash is parsed as a path).
- **Browser tooling**: accessibility refs go stale after any DOM change —
  re-snapshot before the next click/fill. The `browse` MCP relay sometimes
  reports `connected:false` while the in-app `browser` tools still work.
- **`StableNumberInput`** commits only on blur (Tab/Enter), so scripted UI tests
  that "fill" without blurring will write nothing.
- **`roll.py` truncates** `logs/dice_session_latest.csv` on every run, even with
  `-q`.
- **`roll.py calc --save`** uses a naive regex and mangles
  `CUSTOM_BASE_BET="${GLOBAL_BASE_BET:-}""` in `dice.env`; prefer
  `bin/set-config.py`, or verify/revert afterwards.
- **`dice.ps1`** has no `param()` block on purpose (PowerShell would split
  `--balance` into `-b` + `alance`). Forward `$args` verbatim.
- **Python floor** is 3.9 (PEP 585 annotations); entrypoints force UTF-8 on
  stdout/stderr for box-drawing output — don't remove those lines.

## 17. Changelog

- **2026-12-04** — LIVE config persists to `config/fusion.env` (`POST
  /api/fusion/config`); `/api/*` moved from the home PC to the Termux phone;
  Caddy retargeted; runit service + boot hook; docs + `termux-setup.sh`.
- **2026-12-04** — GitHub push recovered (`commit_refs_rules` was a GitHub-side
  failure; no rulesets exist on the repo).
- Earlier — Amplify and the original `dice-lab-01` / `16.176.110.229` box are
  retired; do not use those URLs.
