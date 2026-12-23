# Odoo on this Mac — usage guide

How to start, stop, switch and manage every Odoo version on this machine
from the terminal.

> Open this guide any time: `odoo-help`
> If a command says "command not found": run `source ~/.zshrc` or open a new terminal tab.

---

## 1. The commands you use most

```sh
instances                        # Instances app: window with every instance + buttons
odoo-ps                          # what is running right now (all versions)
odoo-all                         # every version + every instance, running or not

odoo19 start                     # start Odoo 19 (default config)
odoo19 stop                      # stop it
odoo19 restart                   # stop + start (after Python code changes)
odoo19 log                       # watch the log live (Ctrl-C to quit)
odoo19 status                    # port, db, addons, running or not

odoo19 update my_module          # upgrade a module (-u) and restart
odoo19 @vimpex start             # start the "vimpex" project of Odoo 19
odoo19 instances                 # all projects of Odoo 19

odoo19 @vimpex open              # open it in its own isolated Chrome profile
odoo19 @vimpex term              # its Odoo shell in a new iTerm window
odoo19 @vimpex psql              # psql on its database (right PG port, user, password)
odoo19 src                       # Odoo 19 server source in Zed
odoo19 new apollo -a apollo -d apollo_db --pg 18   # a new project instance
odoo-version add 21              # register a new Odoo version (after unpacking it)
odoo-backup                      # refresh the setup kit in ~/st's project/odoo-dev-kit
odoo-db expire my_db 2025-10-20  # change only the expiration date (pg 17 or 18)
odoo-killall                     # stop EVERY Odoo server (asks first)
odoo19custom                     # cd into Odoo 19 custom_addons
```

Change `19` to any version you have: `8 12 15 16 17 18 19 20`.

---

## 2. How it works (big picture)

```
 you type                 what happens
 ─────────                ───────────────────────────────────────────────
 odoo19 start      ──►  ~/.odoo-cli/bin/odoo19            (tiny wrapper)
                   ──►  ~/.odoo-cli/odoo-cli.sh 19 start   (the engine)
                   ──►  reads ~/.odoo-cli/versions.conf    (where v19 lives,
                                                            which python/venv)
                   ──►  runs:  .venv19/bin/python odoo-bin.py -c odoo.conf
                        in the background, log -> ~/.odoo-cli/run/odoo19.log

 odoo19 @vimpex start   same, but with  -c odoo.vimpex.conf
                        log -> ~/.odoo-cli/run/odoo19@vimpex.log
```

- **One version = one source folder + one venv**, e.g.
  `odoo19/odoo-19.0+e.20260104/` with `.venv19`.
- **One project = one config file** in that source folder:
  - `odoo.conf` → the **default** project (`odoo19 start`)
  - `odoo.<name>.conf` → project **<name>** (`odoo19 @<name> start`)
- Each config has its own **port, database, addons_path**. That's why
  several projects can run at the same time.
- "Is it running?" is checked by looking at real processes, so servers
  started from **PyCharm** are detected too.
- Every config change is **backed up first** to `~/.odoo-cli/backups/`.

`odoo19` alone (no command) or `odoo19 <folder>` just **cd**s into the
Odoo 19 source folder. The words `start`, `stop`, `log`, … and `@name`
send it to the CLI instead.

---

## 3. Versions on this Mac

| Command | Default port | Source folder | Python |
|---|---|---|---|
| `odoo8`  | 9008 | `odoo8/odoo-server` | pyenv 2.7.18 |
| `odoo12` | 8012 | `odoo12/odoo-12.0+e.20190514` | `odoo12/.venv12` |
| `odoo15` | 9015 | `odoo15/odoo-15.0+e.20240930` | `odoo15/.venv15` |
| `odoo16` | 9016 | `odoo16/odoo-16.0+e.20241127` | `.venv16` (inside source) |
| `odoo17` | 9017 | `odoo17/odoo-17.0+e.20260114` | `.venv17` (inside source) |
| `odoo18` | 9018 | `odoo18/odoo-18.0+e.20260323` | `odoo18/.venv18` |
| `odoo19` | 9019 | `odoo19/odoo-19.0+e.20260104` | `.venv19` (inside source) |
| `odoo20` | 9020 | `odoo20/odoo-20.0+e.20260924` | `.venv20` (inside source) |

PostgreSQL: **17 on port 5432**, **18 on port 5433**.
See which one a project uses: `odoo19 pg`.

`odoo13` has only custom addons (no server source), so it has no command.

---

## 4. Moving around (cd shortcuts)

```sh
odoo19                  # cd to the Odoo 19 source folder
odoo19custom            # cd to Odoo 19 custom_addons
odoo19custom vimpex     # cd straight into custom_addons/vimpex
odoos                   # list every version's custom_addons folder
```
Press **Tab** after `odoo19custom ` to complete folder names.

---

## 5. Start, stop, log

```sh
odoo19 start                 # start in background, prints the URL
odoo19 start --dev=xml       # extra flags go straight to Odoo
odoo19 stop
odoo19 restart               # use after changing Python code
odoo19 restart --dev=xml,qweb
odoo19 status                # running? pid, port, url, db, postgres, addons
odoo19 log                   # last 100 lines + follow (Ctrl-C to quit)
odoo19 log 500               # last 500 lines
odoo19 log path              # where the log file is
```

If it dies at startup, `start` prints the last 25 log lines so you can see why.

---

## 6. Modules

```sh
odoo19 update my_module                 # restart with -u my_module
odoo19 update mod_a,mod_b               # several at once
odoo19 update my_module --stop          # update, then exit (no server left running)
odoo19 install my_module                # restart with -i my_module
odoo19 update my_module -d other_db     # on another db, this time only
```

---

## 7. Database, addons, config

```sh
odoo19 db                    # which database
odoo19 db my_db              # switch database (also fixes dbfilter if set)

odoo19 addons                # list folders you can use with "run"
odoo19 run vimpex            # addons_path = core + custom_addons/vimpex, restart
odoo19 run vm,vm_dms/vm      # several folders
odoo19 run vimpex -n         # change addons_path only, don't restart

odoo19 conf                  # open the config in vim
odoo19 conf nano             # ...or in nano
odoo19 conf show             # print it
odoo19 conf get http_port    # read one key
odoo19 conf http_port=9050   # set one key
odoo19 conf -d my_db -R      # set db and restart (-R)
odoo19 conf unset dbfilter   # comment a key out

odoo19 pg                    # which PostgreSQL this config uses
odoo19 pg 18 -R              # switch to PostgreSQL 18 and restart
odoo19 shell                 # Odoo Python shell (env[...] available)
odoo19 info                  # every path the command uses
```

---

## 8. Several projects at once (instances)

Each project is its own config with its own port and database, so you can
run 2, 3 or more of the same version together.

```sh
# create
odoo19 new yigtl -a yigtl -d yigtl_db        # port picked for you (9119, 9219 ...)
odoo19 new mai -a mai -d mai_db -p 3519       # choose the port yourself
odoo19 new test7c --from 7c                   # copy another project's config

# use: put @name before ANY command from sections 5-7 and 11
odoo19 @yigtl start
odoo19 @yigtl log
odoo19 @yigtl update my_module --stop
odoo19 @yigtl db other_db
odoo19 @yigtl run yigtl,sml_odoo19
odoo19 @yigtl conf
odoo19 @yigtl                                 # = status

# list / delete
odoo19 instances
odoo19 rm yigtl                               # config copy kept in ~/.odoo-cli/backups
```

New database from zero: create the project with `-d new_db`, then
`odoo19 @name install base --stop` — Odoo creates the database.

### My projects right now

Run `odoo-all` for the live list. Snapshot (22 Dec 2026):

| Version | Project | Port | Database | Addons |
|---|---|---|---|---|
| 17 | default | 9017 | ccbg_live_fs_update | colourcare |
| 17 | iem | 6017 | iem17_live | iem |
| 18 | default | 9018 | taungchun_live_2026_12_15 | taungchun |
| 18 | janko | 6018 | janko_draft_16_11_2026 | janko |
| 18 | jumbo | 4018 | jambo_live | jumbo |
| 19 | default | 9019 | 7c_hr | 7thcomputing |
| 19 | 365 | 6019 | 365_db | pharmacy365 |
| 19 | 7c | 5019 | 7c_hr | 7thcomputing |
| 19 | amiyar | 2219 | amiya_test_16_12_2026 | amiyar |
| 19 | apex | 1019 | apex_3_12_26_live | apex |
| 19 | apollo | 4019 | apolloplastic_staging | apollo |
| 19 | sanlwin | 7019 | sanlwin19_live_04_09_2026 | san-lwin-trading |
| 19 | sdycl | 3019 | sdy_02_10_2026 | sdycl |
| 19 | vimpex | 1119 | vimpex_9_12_2026 | vimpex |
| 19 | vm | 8019 | vmg_db_latest | vm |
| 20 | default | 9020 | aeon20_08_10_2026 | aeon20 |
| 20 | ame | 2020 | aem_live_db_7_11_2026 | aungemerald20 |

Defaults only: 8 (9008), 12 (8012), 15 (9015), 16 (9016).

**Port tip:** keep the last two digits = Odoo version (`1119`, `5019`,
`6018` …) so you always know which version a URL is.

---

## 9. See everything / stop everything

```sh
odoo-ps                  # running servers only: version, project, port, state, uptime, db, url, pid
odoo-ps 19               # only Odoo 19
odoo-all                 # every version + every project, running or stopped

odoo-killall             # show list, ask y/N, stop ALL
odoo-killall -y          # no question
odoo-killall 19 18       # only these versions
odoo-killall -n          # preview, stop nothing
odoo-killall -9          # force kill now (only if stuck)
```

In `odoo-ps`: **up** = open it in the browser; **busy** = still starting,
or an `update --stop` is running.
`odoo-ps` also shows Odoo processes started outside these commands, and
`odoo-killall` (without a version) stops those too.

Careful: stopping a server during an `update` cancels the update (the
database is safe, just run it again).

---

## 10. PostgreSQL

```sh
postgres17 status        # running? (port 5432)
postgres17 start | stop | restart
postgres17 dbs           # list databases
postgres17 log
psql17 my_db             # psql on the right port
pg_dump17 / pg_restore17 / createdb17 / dropdb17
```
Same for `postgres18`, `psql18` … (port 5433).

---

### Database fixes: uuid and expiration (`odoo-db`)

Finds the database on PostgreSQL 17 **or** 18 by itself.

```sh
# new uuid + dev reset
odoo-db uuid vimpex_live 371a632e-9f3c-4887-87c6-c9a28f031764
odoo-db uuid vimpex_live                 # no uuid -> a new random one is made

# ONLY change the expiration date (nothing else)
odoo-db expire vimpex_live 2025-10-20
odoo-db expire vimpex_live "2027-12-31 23:59:59"

odoo-db show  vimpex_live                # see uuid / expiration / enterprise code
odoo-db where vimpex_live                # which PostgreSQL has it

# options
odoo-db uuid vimpex_live <uuid> -n       # dry run: show result, then undo
odoo-db expire vimpex_live 2025-10-20 --pg 18   # if the db is on BOTH 17 and 18
```

`odoo-db uuid` runs this, in one transaction (all or nothing):

```sql
update res_users set password='admin' where id=2;
update ir_config_parameter set value='demo' where key='database.expiration_reason';
update ir_config_parameter set value='<your uuid>' where key='database.uuid';
delete from ir_config_parameter where key='database.enterprise_code';
```

`odoo-db expire` runs only:

```sql
update ir_config_parameter set value='<date>' where key='database.expiration_date';
-- (creates the key if the db doesn't have it yet)
```

Both print the uuid / expiration / enterprise rows afterwards.
The uuid and date are checked first: a bad uuid, `20-10-2025` or
`2025-02-30` is refused before the database is touched. Order of db and
value doesn't matter (`odoo-db expire 2025-10-20 mydb` works too).

After changing a db that a running server uses, restart it
(`odoo19 @name restart`): Odoo caches these values.

---

## 11. Browser: every project in its own isolated Chrome

```sh
odoo19 @vimpex open                 # open vimpex in ITS OWN browser profile
odoo19 open                         # default Odoo 19 project
odoo19 @vimpex open /odoo/sales     # open a specific page
odoo19 @vimpex open --as admin      # 2nd isolated profile on the same server
odoo19 @vimpex open --as cashier    #   ... log in as different users side by side
odoo19 @vimpex open -s              # start the server first if it's stopped
odoo19 @vimpex close [--as admin]   # close that browser window

odoo-browser                        # list profiles: open/closed, size, last used
odoo-browser close all              # close every Odoo browser
odoo-browser rm odoo19@vimpex       # delete a profile (logs out, clears cache) - asks first
```

How it works:

- Each project opens Chrome with its own folder
  `~/.odoo-cli/browser-profiles/<profile>/` (`odoo19@vimpex`,
  `odoo19@vimpex+admin`, `odoo18` …), passed as `--user-data-dir`.
- So each one has **its own cookies, login session, local storage and
  cache**. Logging into one never logs you out of another, and nothing is
  shared with your normal Chrome.
- The profile is created on first `open` and **never cleared** after that:
  you stay logged in next time.
- Chrome runs **only when you open it**. A separate Chrome icon appears in
  the Dock per open profile; the window/profile is named after the project.
- `open` adds `?db=<db_name>` so the right database is selected.
- Browser: Chromium, Google Chrome, Brave or Edge (first one installed; this
  Mac has Google Chrome). Choose with `-b chrome|chromium|brave|edge` or
  `export ODOO_BROWSER=chromium` in `~/.zshrc`. Arc, Safari and Firefox
  are not supported (they can't open a separate profile per project).
- `odoo-browser close` only closes browsers started with that exact profile
  — your normal Chrome is never touched.

**PyCharm:** copy your run configuration and set Parameters to
`-c odoo.<name>.conf`. `odoo-ps` and `odoo19 @<name> status` will see it,
and `odoo19 @<name> open` works for it too. Don't start the same project
from PyCharm *and* the terminal (same port).

---

## 11b. Instances app

A real Mac app (own window, Dock icon and menus; no Chrome) that shows every
Odoo version and instance, newest on top. (It was called AdminOdoo before;
`adminodoo` and `odooweb` still work.)

**Open it:** ⌘ Space → type **Instances** → Enter. Or type `instances` in
the terminal. Drag `~/Applications/Instances.app` to the Dock to keep it there.
Closing the window quits the app; the small dashboard server keeps running in
the background so the 24 h chart keeps its history.

What you can click:

| Click | What happens | Same as |
|---|---|---|
| **Instance name** | opens that project's repo in **Zed** | `odoo19 @7c zed` |
| **`:port`** | small menu: **Odoo shell** (Python, `env`) · **psql** on its db · **Terminal** in the project folder - each in a new iTerm window | `odoo19 @7c term` / `term --psql` / `term --cd` |
| **Database name** | SQL console for that db (read-only unless "Allow changes") | |
| **Server code** (by "Odoo 19") | the Odoo **server source** in Zed | `odoo19 src` |
| **+ Instance** (by "Odoo 19") / **New instance** (top) | form for a new project instance | `odoo19 new …` |
| **Add Odoo version** | register a new Odoo (e.g. 21) as its main instance | `odoo-version add 21` |
| Start / Stop / ⟳ Restart | controls the server | `odoo19 @7c start` … |
| Open | the project in its own isolated Chrome profile | `odoo19 @7c open` |
| Logs | live log drawer, copy button | `odoo19 @7c log` |
| Stop all | stops every Odoo server (asks first) | `odoo-killall -y` |

**New instance form:** version · name · custom addons repo(s) (tick one or
more, filter box) · PostgreSQL 17/18 · database (pick an existing one or type a
new name - Odoo creates a new one with `base` on the first start) · port (next
free one suggested). The box at the bottom shows the same terminal command, e.g.
`odoo19 new apollo -a apollo -d apollo_db -p 9119 --pg 18`.

**A new Odoo version (e.g. 21):**

1. unpack the server into `~/coding_space/odoo_workspace/odoo21/<folder>` (the folder with `odoo-bin`)
2. Instances → **Add Odoo version** → it is found → pick Python / PostgreSQL / port → **Add version**
   (or in the terminal: `odoo-version add 21 --python 3.12 --pg 18`)
3. it makes `.venv21`, installs `requirements.txt`, writes `odoo.conf` (port 9021, no db),
   adds the line to `versions.conf` and the `odoo21` command. `odoo-version list` shows what it found.
4. open a new terminal tab so `odoo21` / `odoo21custom` work in zsh.

Top: running count, total RAM, size + connections of the running databases,
and a usage chart (RAM and CPU of all running servers; 15 m / 1 h / 24 h).

Keys: **N** new instance, **⌘K** command palette (type "start vimpex", "zed apex", "shell 7c",
"server code 19" …), **Z** full screen, **/** search, **Esc** closes, **⌘R** reload.

The first time a port is clicked, macOS asks to let Instances control iTerm: allow it
(System Settings → Privacy & Security → Automation).

SQL console: ⌘↩ runs; Quick queries (uuid/expiration, users, modules,
biggest tables, connections, cron); History keeps 30 per db; Copy as CSV.

Project folder for an instance = its `addons_path` minus Odoo's own addons
(the git repo root when the folder is in one):

```sh
odoo19 @7c repo      # print the project folder(s)
odoo19 @7c zed       # open them in Zed
```

Terminal:

```sh
instances          # open the app (same as odooweb / adminodoo)
odooweb status     # is the dashboard server running?
odooweb stop       # stop the dashboard server only (Odoo servers keep running)
odooweb restart    # after changing files in ~/.odoo-cli/odooweb/
odooweb browser    # the old way: dashboard in a Chrome app window
```

Files: app source `~/.odoo-cli/odooweb/app/main.swift` (rebuild:
`app/build.sh`), page `src/index.html` + `static/app.js` (after changing
classes run `src/build.sh`), server `server.py`, log `~/.odoo-cli/run/odooweb.log`.

---

## 12. Problems and fixes

| Problem | Fix |
|---|---|
| Logged out when using two projects | open each with `odoo19 @<name> open` (own profile) |
| `open`: "is not running" | `odoo19 @<name> start` first, or `open -s` |
| `command not found: odoo19` | `source ~/.zshrc` or open a new tab |
| `port 9019 is already in use by pid …` | `odoo-ps` to see who; stop it, or `odoo-killall` |
| `already running` | `odoo19 restart` instead of `start` |
| `exited during startup` | read the printed lines, or `odoo19 log 200` |
| `no instance '@x'` | check the name: `odoo19 instances` |
| DB not shown on login page | `odoo19 conf get dbfilter` → `odoo19 db <name>` fixes it |
| Changed XML/fields not visible | `odoo19 update <module>` (restart alone is not enough) |
| Changed Python not working | `odoo19 restart` |
| `odoo19 cd` into a folder named like a command | `odoo19 cd start` |
| Broke a config | restore from `~/.odoo-cli/backups/` (section 13) |

---

## 13. Where things are

| What | Where |
|---|---|
| This guide | `~/coding_space/odoo_workspace/README.md` (`odoo-help`) |
| Engine | `~/.odoo-cli/odoo-cli.sh` |
| Version list (paths, venv) | `~/.odoo-cli/versions.conf` |
| Commands | `~/.odoo-cli/bin/` (`odoo19`, `odoo-ps`, `odoo-killall`, `odoo-all`, `odoo-browser`, `odoo-db`, `odoo-help`, `odooweb`/`instances`, `odoo-version`, `odoo-backup`) |
| Instances app | `~/Applications/Instances.app`, files in `~/.odoo-cli/odooweb/` |
| Browser profiles | `~/.odoo-cli/browser-profiles/odoo19@vimpex/` … |
| Logs and pid files | `~/.odoo-cli/run/odoo19.log`, `odoo19@vimpex.log` … |
| Config backups (last 20 each) | `~/.odoo-cli/backups/odoo19.conf.<date>`, `odoo19@vimpex.conf.<date>` |
| cd shortcuts | `~/.odoo_nav.zsh` (loaded by `~/.zshrc`) |
| PostgreSQL commands | `~/.pg-cli/` |
| How it was built (details) | `~/.odoo-cli/README.md` |
| venv rebuild notes (8 / 12) | `SETUP-macos-arm64.md` in this folder |

Restore a config:
```sh
ls -t ~/.odoo-cli/backups/odoo19@vimpex.conf.*          # newest first
cp ~/.odoo-cli/backups/odoo19@vimpex.conf.<date> \
   ~/coding_space/odoo_workspace/odoo19/odoo-19.0+e.20260104/odoo.vimpex.conf
```

Add a new Odoo version: add one line to `~/.odoo-cli/versions.conf`, then
run `~/.odoo-cli/generate-wrappers.sh` and open a new tab.

---

## 14. Backup and a new machine

```sh
odoo-backup                       # refresh the kit in ~/st's project/odoo-dev-kit
odoo-backup --dbs 7c_hr,365_db    # also pg_dump those databases into it
```

The kit holds the tools, every instance config, the list of addons repos (url,
branch, commit), each venv's packages and an `install.sh`. On the new Mac/Linux:
copy the folder, install the programs from its `USER-MANUAL.md` step 1, put the
Odoo server folders back, then `./install.sh --all`. Run `odoo-backup` again
after adding instances, versions or repos.

