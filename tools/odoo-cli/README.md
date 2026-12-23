# Odoo multi-version CLI — how it works

Manage every local Odoo from the terminal: `odoo19 start`, `odoo18 run klink`, etc.

---

## 1. What got installed

```
~/.odoo-cli/
├── versions.conf          <- the registry: one line per Odoo version. EDIT THIS.
├── odoo-cli.sh            <- the engine: all the logic lives here
├── generate-wrappers.sh   <- rebuilds bin/ from versions.conf
├── bin/
│   ├── odoo8 … odoo19     <- thin wrappers: `exec odoo-cli.sh <VER> "$@"`
│   └── odoo-all           <- status of every version at once
├── run/                   <- odooNN.pid + odooNN.log per version
└── backups/               <- timestamped copies of every conf before it is changed
```

Two files outside that folder were touched:

- `~/.zshrc` — one line appended: `export PATH="$HOME/.odoo-cli/bin:$PATH"`
- `~/.odoo_nav.zsh` — patched (see step 4). Backups of both are in `~/.odoo-cli/backups/`.

---

## 2. The registry — `~/.odoo-cli/versions.conf`

Everything else is derived from this. One pipe-separated line per version:

```
VER | ROOT | BIN | CONF | PYTHON | CORE_ADDONS | CUSTOM_ADDONS
```

| Field | Meaning |
|---|---|
| `VER` | becomes the command name — `19` → `odoo19` |
| `ROOT` | server source root; also the working directory when running |
| `BIN` | executable, relative to ROOT (`odoo-bin.py`, `odoo-bin`, `openerp-server`) |
| `CONF` | config file, relative to ROOT |
| `PYTHON` | absolute path to that version's interpreter |
| `CORE_ADDONS` | built-in addons dir — always placed first in `addons_path` |
| `CUSTOM_ADDONS` | base dir that `run <name>` resolves names against |

Detected on this machine:

| Ver | Python | Venv | Port |
|---|---|---|---|
| 19 | 3.12.7 | `odoo-19.0+e.20260104/.venv19` | 9019 |
| 18 | 3.11.9 | `odoo18/.venv18` | 9018 |
| 17 | 3.10.12 | `odoo-17.0+e.20260114/.venv17` | 9017 |
| 16 | 3.9.20 | `odoo-16.0+e.20241127/.venv16` | 9016 |
| 15 | 3.9.20 | `odoo15/.venv15` | 9015 |
| 12 | — | **none — see step 7** | 8012 |
| 8 | 2.7.18 (pyenv) | **no deps — see step 7** | 9008 |
| 13 | — | **no server source — see step 7** | — |

Note the venv is **not** in the same place for every version (15 and 18 keep it one
level up), which is exactly why the paths are spelled out in a registry instead of
being guessed.

After editing the registry, if you added or enabled a version:

```bash
~/.odoo-cli/generate-wrappers.sh   # recreates ~/.odoo-cli/bin/odooNN
exec zsh                           # reload the shell
```

---

## 3. The engine — `~/.odoo-cli/odoo-cli.sh`

Called as `odoo-cli.sh <VER> <command> [args]`. It:

1. `grep`s the `VER|` row out of `versions.conf` and splits it on `|` into variables.
2. Dispatches on the command.

Things worth knowing:

**Port and db are read from the conf, not the registry.** `conf_get http_port`
`sed`s the active (uncommented) value out of the config file, so the conf stays the
single source of truth. No duplicated port numbers to drift apart.

**Process detection uses the binary path, not our pidfile.** `running_pids()` runs
`pgrep -f <ROOT/BIN>`, so `status` and `stop` also see servers you started from
PyCharm — not just ones this tool launched.

> Gotcha found while building this: `pgrep -f` takes an **extended regex**, and your
> paths contain `.` and `+` (`odoo-19.0+e.20260104`). Unescaped, `0+e` means "one or
> more zeros followed by e", which never matches the literal `0+e` on disk — so a
> running server looked stopped. The path is now escaped with
> `sed 's/[][\\.^$*+?(){}|\/]/\\&/g'` before being handed to `pgrep`.

**`start`** refuses if already running or if the port is taken, then launches with
`nohup "$PYTHON" "$BIN" -c "$CONF" &`, writes the pid to `run/odooNN.pid`, and polls
for up to 10s to confirm it did not die. If it did, it prints the last 25 log lines
instead of falsely reporting success.

**`stop`** sends SIGTERM to every matching pid, waits up to 10s, then SIGKILLs.

**`log`** checks whether the conf sets `logfile =`. If it does, it tails that file;
otherwise it tails `run/odooNN.log`, where stdout/stderr were captured at start.

---

## 4. Why `~/.odoo_nav.zsh` had to be patched

You already had `odoo19`, `odoo18`, … defined there as **zsh functions that `cd`**
into the source root. Zsh resolves functions *before* `$PATH`, so the new scripts in
`~/.odoo-cli/bin/` were completely shadowed — `odoo19 status` just tried to `cd` into
a folder called `status`.

Rather than removing your navigation, the generated function now dispatches:

```zsh
_odoo_cli_verbs=(start stop restart reload status ps log logs conf config
                 run addons list shell info which service help -h --help)

_odoo_dispatch() {
  local v=$1; shift
  local sub=${1:-}
  if [[ -n $sub && ${_odoo_cli_verbs[(r)$sub]} == $sub ]]; then
    "$HOME/.odoo-cli/odoo-cli.sh" "$v" "$@"   # a verb -> the service CLI
    return $?
  fi
  [[ $sub == cd ]] && shift
  _odoo_cd "$(_odoo_root $v)" "${1:-}"        # anything else -> cd, as before
}
```

So both behaviours coexist:

```bash
odoo19              # cd to the source root          (unchanged)
odoo19 odoo         # cd to <root>/odoo              (unchanged)
odoo19custom vm     # cd into that addon             (unchanged)
odoo19 status       # NEW - runs the service CLI
odoo19 cd status    # escape hatch: cd into a folder literally named "status"
```

Tab-completion after `odoo19 ` now offers the verbs as well as directories.

The `~/.odoo-cli/bin/odooNN` scripts still exist as a fallback for bash or any shell
that does not source `.odoo_nav.zsh`.

---

## 5. How `run` rewrites `addons_path`

`odoo19 run vm,vm_dms/vm` does:

1. Split the argument on commas, trimming whitespace.
2. Resolve each entry:
   - starts with `/` → used as-is (paste any absolute path)
   - starts with `~` → expanded
   - otherwise → `CUSTOM_ADDONS/<entry>`
3. **Verify every directory exists.** If any is missing it warns and aborts
   *without touching the config* — so a typo can never half-write your paths.
4. Back up the conf to `~/.odoo-cli/backups/` and to `<conf>.bak`.
5. Rewrite the `addons_path` line as `CORE_ADDONS,path1,path2,…`.
6. Restart the server.

The rewrite is deliberately careful about your commented-out variants:

- If an **active** `addons_path` line exists → only the first one is replaced.
  The `;`-commented ones are untouched, because the match is anchored
  `^[[:space:]]*addons_path` and a comment starts with `;`.
- If **all** are commented (odoo18's config is like this) → the new active line is
  inserted directly *after the last commented one*, so it sits with its siblings
  instead of at the bottom of the file.

Verified: rewriting odoo19's conf changed exactly one line out of 29.

Result for the example above:

```
addons_path = /Users/devst/coding_space/odoo_workspace/odoo19/odoo-19.0+e.20260104/odoo/addons,/Users/devst/coding_space/odoo_workspace/odoo19/odoo-19.0+e.20260104/odoo/custom_addons/vm,/Users/devst/coding_space/odoo_workspace/odoo19/odoo-19.0+e.20260104/odoo/custom_addons/vm_dms/vm
```

---

## 6. Command reference

Replace `19` with any registered version. `service` is optional:
`odoo19 service start` == `odoo19 start`.

| Command | Does |
|---|---|
| `odoo19 start [args]` | start in the background |
| `odoo19 stop` | stop |
| `odoo19 restart [args]` | stop then start — this is your "reload" |
| `odoo19 status` | running? pid, port, url, db, current addons_path |
| `odoo19 log` | `tail -f` the log (last 100 lines) |
| `odoo19 log 500` | last 500 lines, then follow |
| `odoo19 log --no-follow` | print and exit |
| `odoo19 log path` | print the log file path |
| `odoo19 conf` | open the config (vim by default) |
| `odoo19 conf vim` / `conf nano` | open it with that editor |
| `odoo19 conf -d yigtl_update` | set `db_name` in the config |
| `odoo19 conf <key>=<value>` | set any config key |
| `odoo19 conf get <key>` | read one key |
| `odoo19 conf unset <key>` | comment a key out |
| `odoo19 conf show` / `conf path` | print it / print its path |
| `odoo19 db` | print the configured database |
| `odoo19 db yigtl_update` | set it (same as `conf -d`) |
| `odoo19 update <mods>` | restart with `-u <mods>` |
| `odoo19 install <mods>` | restart with `-i <mods>` |
| `odoo19 run a,b` | set addons_path to a,b then restart |
| `odoo19 run a,b -n` | set addons_path only, do **not** restart (launch from PyCharm) |
| `odoo19 addons` | list folders `run` accepts, with module counts |
| `odoo19 shell` | odoo interactive shell |
| `odoo19 info` | every path this command uses |
| `odoo-all` | status of all versions |

Extra arguments pass straight through to odoo:

```bash
odoo19 run vm -d vmg_latest -u 7c_sale_ext --dev=xml
odoo18 restart -u klink_base
```

### Which editor `conf` opens

```bash
odoo19 conf            # default -> vim
odoo19 conf vim        # force vim
odoo19 conf nano       # force nano
odoo19 conf code       # or any other installed editor
```

The name can be any program on your `PATH`, so `charm`, `subl`, `emacs` and so on
all work the same way. Precedence, highest first:

1. the editor named on the command line — `odoo19 conf nano`
2. `$ODOO_EDITOR`
3. `$EDITOR`
4. **`vim`**, then `vi`, then `nano`

To change the default permanently, set it in `~/.zshrc`:

```bash
export ODOO_EDITOR=nano       # or charm / code / subl
```

An explicit argument always wins over `$ODOO_EDITOR`, so you can keep a default and
still override it for one call.

`odoo19 addons` reports a folder as usable when at least one immediate child
contains `__manifest__.py` (v9+) or `__openerp__.py` (v8). Folders that are only
containers are expanded one level, which is how `vm_dms/vm` is discovered for you.

---

## 6b. Setting the database, and updating modules

### Setting `db_name` from the terminal

```bash
odoo19 conf -d yigtl_update        # writes db_name = yigtl_update
odoo19 db yigtl_update             # same thing, shorter
odoo19 db                          # just print the current one
odoo19 conf get db_name http_port  # read any keys
```

Other config flags, all of which write to the file the same way:

| flag | key written |
|---|---|
| `-d` / `--db` | `db_name` |
| `--db-host` `--db-port` | `db_host` `db_port` |
| `--db-user` / `-r`, `--db-password` / `-w` | `db_user` `db_password` |
| `-p` / `--port` | `http_port` |
| `--workers` | `workers` |
| `<key>=<value>` | **any key at all** |

Several at once, and `-R` to restart straight after:

```bash
odoo19 conf -d yigtl_update --db-port 5433 limit_time_real=3600 -R
```

Writes follow the same rules as `addons_path`: your `;`-commented lines are never
touched, only the *active* line is replaced, and if the key is absent it is inserted
after the last commented mention (or just below `[options]`). The config is backed up
to `~/.odoo-cli/backups/` before every write, and all changes are staged and applied
together so a bad argument cannot leave the file half-written.

Changing `db_name` does not affect an already-running server — Odoo reads the config
at startup. The tool tells you to `restart` if it sees one running.

### Updating modules (`-u`) and installing them (`-i`)

```bash
odoo19 update 7c_sale_ext                  # restart with -u 7c_sale_ext
odoo19 update 7c_sale_ext,7c_account       # several, comma-separated
odoo19 install 7c_dms_base                 # -i instead of -u
```

Add `--stop` to update and exit rather than leaving the server up. That is the right
choice when you only want the upgrade applied:

```bash
odoo19 update 7c_sale_ext --stop
```

`--stop` expands to Odoo's `--stop-after-init`, and the tool notices it and runs in
the **foreground** so you watch the upgrade happen. Without it, the server starts in
the background as usual and you follow along with `odoo19 log`.

Use a different database for one run only, without editing the config:

```bash
odoo19 update 7c_sale_ext -d yigtl_update --stop
```

The `-u` applies only to that run. A later plain `odoo19 restart` will not re-update.

### Doing everything in one command

Because every command passes unknown arguments straight through to Odoo, `run` takes
them too — addons path, database and update in a single line:

```bash
odoo19 run vm,vm_dms/vm -d yigtl_update -u 7c_sale_ext --dev=xml
```

That rewrites `addons_path` to those two folders, then restarts with that db, that
module update and the dev reloader.

`odoo19 conf -u ...` is deliberately rejected: `-u` is not a config key, and the
error tells you to use `odoo19 update` instead.

### The raw command, if you ever want it without the wrapper

```bash
cd /Users/devst/coding_space/odoo_workspace/odoo19/odoo-19.0+e.20260104
./.venv19/bin/python odoo-bin.py -c odoo.conf -d yigtl_update -u 7c_sale_ext --stop-after-init
```

That is exactly what `odoo19 update 7c_sale_ext -d yigtl_update --stop` runs.

---

## 7. The three versions that need work from you

The commands exist for all of these, but they will not start until you supply what
is missing. Each fails with an explicit message rather than a stack trace.

### odoo13 — no server source at all
Only `odoo13/custom_addons/ysjoker` exists; there is no Odoo 13 codebase on disk.
Download 13.0, put it under `odoo_workspace/odoo13/<srcdir>`, create a venv, then
uncomment and fill the `13|…` line in `versions.conf` and run
`~/.odoo-cli/generate-wrappers.sh`.

### odoo12 — source exists, no venv
```bash
pyenv install 3.7.17
~/.pyenv/versions/3.7.17/bin/python -m venv ~/coding_space/odoo_workspace/odoo12/.venv12
~/coding_space/odoo_workspace/odoo12/.venv12/bin/pip install -r \
  ~/coding_space/odoo_workspace/odoo12/odoo-12.0+e.20190514/requirements.txt
```
The registry already points at `.venv12`, so it works as soon as that exists.

Separately, `odoo12/odoo-12.0+e.20190514/odoo.conf` still has paths from a previous
machine (`/Users/mgmgwan/…`) in `data_dir` and `addons_path`. `odoo12 run <folder>`
fixes `addons_path`; fix `data_dir` by hand with `odoo12 conf`.

### odoo8 — python 2.7.18 exists but has no Odoo dependencies
`~/.pyenv/versions/2.7.18/lib/python2.7/site-packages` contains only pip and
setuptools. Build a real environment:
```bash
~/.pyenv/versions/2.7.18/bin/pip install virtualenv
~/.pyenv/versions/2.7.18/bin/python -m virtualenv ~/coding_space/odoo_workspace/odoo8/.venv8
~/coding_space/odoo_workspace/odoo8/.venv8/bin/pip install -r \
  ~/coding_space/odoo_workspace/odoo8/odoo-server/requirements.txt
```
then change `PYTHON` on the `8|…` row to `.../odoo8/.venv8/bin/python`.

odoo8 also had **no config file at all** — one was created at
`odoo8/odoo-server/odoo8.conf` (port 9008, addons pointing at
`openerp/addons` + `openerp/custom_addons/sml_odoo8`). Adjust the db settings in it.

---

## 8. Recovering a config

Every change `run` makes is backed up twice:

```bash
ls -lt ~/.odoo-cli/backups/odoo19.conf.*        # timestamped, last 20 kept
cp ~/.odoo-cli/backups/odoo19.conf.<stamp> \
   ~/coding_space/odoo_workspace/odoo19/odoo-19.0+e.20260104/odoo.conf
```

`<conf>.bak` next to the config is the most recent one.

---

## 9. Undoing all of this

```bash
# remove the PATH line added at the end of ~/.zshrc
# restore the nav script:
cp ~/.odoo-cli/backups/odoo_nav.zsh.<stamp> ~/.odoo_nav.zsh
rm -rf ~/.odoo-cli
exec zsh
```

---

## 10. Several projects of the same version at once (instances)

Every version can run any number of servers side by side. An *instance* is
just another config next to the default one:

| file | instance | command |
|---|---|---|
| `odoo.conf` | default | `odoo19 start` (unchanged) |
| `odoo.<name>.conf` | `<name>` | `odoo19 @<name> start` |

Each instance has its own port, db, addons_path, pid file
(`run/odoo19@<name>.pid`), log (`run/odoo19@<name>.log`) and conf backups.
"Is it running?" checks the config on the process command line, so stopping
one instance never touches another, and PyCharm runs are detected too.

```sh
odoo19 new yigtl -a yigtl -d yigtl_db     # create odoo.yigtl.conf
odoo19 new mai -a mai -d mai_db -p 9500   # pick the port yourself
odoo19 new copy7c --from <inst>           # clone another instance's config
odoo19 instances                          # table: port / state / db / addons
odoo19 @yigtl start | stop | restart | status | log
odoo19 @yigtl update my_module --stop
odoo19 @yigtl run yigtl,sml_odoo19        # change its addons, restart
odoo19 @yigtl db other_db                 # also moves dbfilter if set
odoo19 @yigtl conf                        # edit its config
odoo19 rm yigtl                           # delete (copy kept in backups/)
odoo-all                                  # every version, every instance
```

`new` copies only the *active* lines of `odoo.conf` (pg_path, db_user, ...),
then sets:

- web port: default port +100 per instance (9019 -> 9119, 9219 ...), skipping
  any port that is listening or written in any version's configs.
  (`xmlrpc_port` on Odoo 8-10, `http_port` on 11+)
- bus port: web port + 1000 (`longpolling_port` <= 15, `gevent_port` >= 16)
- `db_name` + `dbfilter = ^db$` when `-d` is given
- removes `logfile` / `pidfile` so two servers never share them

Browser gotcha: cookies ignore the port, so `localhost:9019` and
`localhost:9119` share one `session_id` and log each other out. Open each
instance on its own host name: `http://localhost:9019`,
`http://127.0.0.1:9119`, or `http://<name>.localhost:9219` (Chrome/Firefox).

PyCharm: duplicate the run config and change the parameters to
`-c odoo.<name>.conf`.

---

## 11. What is running? Stop everything

```sh
odoo-ps                 # every running server: version, instance, port, state, uptime, db, url, pid
odoo-ps 19 18           # only these versions
odoo-killall            # show the list, ask y/N, stop them all
odoo-killall -y         # ... without asking
odoo-killall 19         # only odoo19 (all its instances)
odoo-killall -n         # dry run
odoo-killall -9         # SIGKILL straight away (only if a server is stuck)
```

- STATE `up` = port is listening; `busy` = process alive but port not open
  yet (still starting, or a `-u ... --stop` run).
- `odoo-ps` also lists Odoo processes not started from a registered config
  (another folder, odoo13, ...) under "other Odoo processes". `odoo-killall`
  with no version filter stops those too.
- killall sends SIGTERM to all at once (clean shutdown), waits up to 10s,
  then force-kills whatever is left, and clears the stale pid files.
