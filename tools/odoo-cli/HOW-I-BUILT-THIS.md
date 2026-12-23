# Build log — the Odoo multi-version CLI, step by step

Written 2026-09-22. This is the *narrative* of how the tool was built and why each
decision was made. For the finished command reference, see `README.md` next to it.

---

## Step 1 — Survey the workspace before writing anything

Nothing was written until the real layout was known, because guessing paths is what
makes this kind of tool break later.

```bash
ls -la /Users/devst/coding_space/odoo_workspace/
echo $SHELL ; pyenv versions
```

**Found:** 8 Odoo versions, not the 6 mentioned — `odoo8 12 13 15 16 17 18 19`.
Shell is zsh. pyenv holds `2.7.18 3.9.20 3.10.12 3.11.9 3.12.7`.

Two extra versions (12, 13) were included rather than skipped, so the tool covers
the whole workspace.

---

## Step 2 — Map every version's four moving parts

For each version the tool needs to know: the interpreter, the executable, the config,
and the addons directories. One sweep collected all of it:

```bash
for v in odoo8 odoo12 odoo13 odoo15 odoo16 odoo17 odoo18 odoo19; do
  find $v -maxdepth 3 -name "pyvenv.cfg"
  find $v -maxdepth 3 \( -name "odoo-bin*" -o -name "odoo.py" -o -name "openerp-server" \)
  find $v -maxdepth 3 -name "*.conf" -not -path "*/.venv*"
  find $v -maxdepth 4 -type d -name "custom_addons"
done
```

**The key finding — the layout is not uniform:**

| | inconsistency |
|---|---|
| venv location | 16, 17, 19 keep it *inside* the source dir; **15 and 18 keep it one level up** |
| executable | `odoo-bin.py` on 16–19, `odoo-bin` on 12/15, `openerp-server` on 8 |
| addons root | `odoo/addons` on 12–19, but `openerp/addons` on 8 |
| python | a different version per Odoo: 3.9.20 / 3.10.12 / 3.11.9 / 3.12.7 |

**This single finding decided the architecture.** Because nothing can be derived by
pattern, the paths get written down explicitly in a registry file instead of being
computed at runtime.

Interpreter versions were confirmed by actually running each one:

```bash
odoo19/odoo-19.0+e.20260104/.venv19/bin/python --version   # 3.12.7
```

---

## Step 3 — Read the existing configs

```bash
cat odoo19/.../odoo.conf odoo18/.../odoo.conf ...
```

**Found:**
- Ports follow a pattern: `90NN` (9019, 9018, 9017, 9016, 9015), except odoo12 on 8012.
- **You keep a stack of `;`-commented `addons_path` variants per client** — 10 in
  odoo19, 9 in odoo18. That is your project switcher, and it is the thing the `run`
  command must not destroy.
- odoo18's `addons_path` lines are *all* commented — no active one at all.
- odoo12's config still points at a previous machine (`/Users/mgmgwan/…`).

Two consequences for the design:
1. `run` must replace only the **active** line and leave every comment intact.
2. `run` must also handle the "no active line exists" case (odoo18).

---

## Step 4 — Identify what cannot be built

```bash
ls ~/.pyenv/versions/2.7.18/lib/python2.7/site-packages   # only pip + setuptools
```

Three versions cannot run no matter what tooling is written:

- **odoo13** — no Odoo source on disk at all, only `custom_addons/ysjoker`.
- **odoo12** — source present, **no venv anywhere**.
- **odoo8** — pyenv 2.7.18 has no Odoo dependencies, and there was **no config file**
  (only `setup.cfg`, which is a packaging file, not an Odoo config).

Decision: build the commands for these anyway, and make them fail with an explicit
message naming what is missing, rather than silently omitting them.

---

## Step 5 — Choose the architecture

Rejected: writing eight separate scripts. Eight copies of the same logic drift apart.

Chosen: **one registry + one engine + generated thin wrappers.**

```
~/.odoo-cli/
├── versions.conf          the data   (one line per version)
├── odoo-cli.sh            the logic  (all commands)
├── generate-wrappers.sh   rebuilds bin/ from versions.conf
├── bin/odoo8 … odoo19     2-line wrappers: exec odoo-cli.sh <VER> "$@"
├── run/                   pidfiles + logs
└── backups/               every config touched, timestamped
```

Adding a version later = one line in `versions.conf` + rerun the generator.

```bash
mkdir -p ~/.odoo-cli/bin ~/.odoo-cli/run ~/.odoo-cli/backups
```

---

## Step 6 — Write the registry

`~/.odoo-cli/versions.conf`, pipe-separated:

```
VER | ROOT | BIN | CONF | PYTHON | CORE_ADDONS | CUSTOM_ADDONS
```

Every path from Step 2 written out in full. The three broken versions got commented
setup instructions in the same file, so the fix is documented where it is needed.

**Design note:** the port is deliberately *not* in the registry. It is read from the
`.conf` at runtime, so there is only one place a port can be defined and no chance of
the two drifting apart.

---

## Step 7 — Write the engine

`~/.odoo-cli/odoo-cli.sh`. Called as `odoo-cli.sh <VER> <command> [args]`. It greps
its version's row out of the registry, splits on `|`, and dispatches.

Choices worth recording:

- **`service` is optional.** `odoo19 service start` and `odoo19 start` both work —
  the word is just stripped if present.
- **Process detection matches the binary path, not our pidfile**, via `pgrep -f`.
  This means `status` and `stop` also see servers you started from PyCharm.
- **`start` verifies it actually started.** It polls for up to 10s; if the process
  died it prints the last 25 log lines instead of falsely reporting success.
- **`stop`** sends SIGTERM, waits 10s, then SIGKILL.
- **`log`** checks whether the config sets `logfile =`; if so it tails that, otherwise
  it tails the stdout we captured at start.

---

## Step 8 — Generate the wrappers and put them on PATH

```bash
~/.odoo-cli/generate-wrappers.sh     # -> odoo19 odoo18 odoo17 odoo16 odoo15 odoo12 odoo8
cp ~/.zshrc ~/.odoo-cli/backups/zshrc.$(date +%Y%m%d-%H%M%S)
echo 'export PATH="$HOME/.odoo-cli/bin:$PATH"' >> ~/.zshrc
```

Also created `odoo8/odoo-server/odoo8.conf` (port 9008), since odoo8 had none.

---

## Step 9 — First test: total failure

```
odoo19:1: command not found: _odoo_root
```

**Cause:** you already had `odoo19`, `odoo18`, … defined in `~/.odoo_nav.zsh` as zsh
*functions* that `cd` into the source root. **Zsh resolves functions before `$PATH`**,
so every new script was shadowed. `odoo19 status` was trying to `cd` into a folder
named `status`.

**Decision: merge, do not replace.** Deleting your navigation shortcuts to install
service commands would be a bad trade. The generated function now dispatches on the
first word:

```zsh
_odoo_cli_verbs=(start stop restart reload status ps log logs conf config
                 run addons list shell info which service help -h --help)

_odoo_dispatch() {
  local v=$1; shift
  local sub=${1:-}
  if [[ -n $sub && ${_odoo_cli_verbs[(r)$sub]} == $sub ]]; then
    "$HOME/.odoo-cli/odoo-cli.sh" "$v" "$@"   # a verb -> service CLI
    return $?
  fi
  [[ $sub == cd ]] && shift
  _odoo_cd "$(_odoo_root $v)" "${1:-}"        # anything else -> cd, as before
}
```

`odoo19 cd status` is the escape hatch if a folder is ever named like a verb.
Tab-completion was extended to offer the verbs too. `~/.odoo_nav.zsh` was backed up
first.

---

## Step 10 — Second test: a running server reported as stopped

`odoo19 status` said **stopped** while odoo19 was demonstrably listening on 9019.

```bash
ps -o pid,command -p 85446    # the process was right there
```

**Cause:** `pgrep -f` takes an **extended regex**, and your paths contain regex
metacharacters — `odoo-19.0+e.20260104`. In ERE, `0+` means "one or more zeros",
so the pattern never matched the literal `0+e` on disk.

**Fix:** escape the path before handing it to `pgrep`:

```bash
pat=$(printf '%s' "$BIN_PATH" | sed -e 's/[][\\.^$*+?(){}|\/]/\\&/g')
pgrep -f "$pat"
```

After the fix, both of your PyCharm-launched servers (17 and 19) were detected.

**This is the bug most worth remembering** — it was silent, and a broken `stop` that
thinks nothing is running is worse than one that errors.

---

## Step 11 — Third test: every addons folder mislabelled

`odoo19 addons` marked *everything*, including `vm`, as a container rather than a
usable addons directory.

**Cause:** the check was

```bash
ls "$d"*/__manifest__.py "$d"*/__openerp__.py >/dev/null 2>&1
```

`ls` returns non-zero if **any** argument fails. The `__manifest__.py` glob matched
fine, but the `__openerp__.py` glob (v8-only) did not, so `ls` always failed.

**Fix:** count with `find` instead, which does not care:

```bash
find "$1" -mindepth 2 -maxdepth 2 \( -name __manifest__.py -o -name __openerp__.py \) | wc -l
```

Now `odoo19 addons` shows real module counts, and it auto-discovers nested layouts —
`vm_dms` has no modules of its own, so it is expanded to `vm_dms/vm  9 modules`,
exactly the path from your example.

---

## Step 12 — Test the config rewrite on copies first

The `addons_path` rewrite is the risky part, so it was exercised on **copies** in a
scratch directory before touching a real config. Two cases:

**Case A — odoo18, where every `addons_path` is commented out.**
Result: the new active line was inserted directly after the last commented one, and
all 9 comments survived.

**Case B — odoo19, where an active line exists.**
Result: `diff` showed **exactly one line changed** out of 29. All 10 commented
variants intact, `http_port` and `db_name` untouched.

The rewrite works because the match is anchored `^[[:space:]]*addons_path` — a
commented line starts with `;`, so it can never match.

---

## Step 13 — Test the exact scenario you asked for

```bash
odoo19 run vm,vm_dms/vm -n
```

(`-n` = rewrite only, do not restart. It was added at this point because it is
genuinely useful when you launch from PyCharm — and it let this be tested without
killing your live server.)

Output was **byte-identical** to the target line you pasted:

```
addons_path = …/odoo/addons,…/odoo/custom_addons/vm,…/odoo/custom_addons/vm_dms/vm
```

---

## Step 14 — Test the failure paths

A tool that only works when you type correctly is not finished.

```bash
odoo19 run vm,vm_typo_xyz
```
→ warned about the missing directory, aborted, and `md5` confirmed **the config was
not modified**. Validation happens before any write, so a typo can never leave you
with a half-written `addons_path`.

```bash
odoo12 start
```
→ `ERROR odoo12: interpreter not found: …/.venv12/bin/python` plus a pointer to the
setup notes in the registry. Not a Python traceback.

---

## Step 15 — Full lifecycle test against a real database

Run on odoo18, which was stopped, so your live 17 and 19 were never disturbed.

| | result |
|---|---|
| `odoo18 run concordia_odoo` | config rewritten, server started, pid reported |
| `curl localhost:9018/web/login` | **HTTP 200** |
| `odoo18 log 8 --no-follow` | real Odoo log lines, concordia modules loading |
| `odoo18 restart` | stopped, restarted, **HTTP 200** again |
| `odoo18 stop` | stopped, port 9018 confirmed free by `lsof` |
| `odoo18 stop` again | clean "is not running", no error |

Then odoo18's config was **restored from its backup**, so the test left no trace:

```bash
cp ~/.odoo-cli/backups/odoo18.conf.<stamp> odoo18/.../odoo.conf
```

Finally, confirmed your original navigation still works:

```bash
odoo19          # -> source root
odoo19custom    # -> custom_addons
odoo19 cd odoo  # -> <root>/odoo
```

---

## Step 16 — Editor choice for `conf` (added later)

Default was falling through to `nano`, because the fallback list was ordered
`charm code subl mate nano vi` and `$EDITOR` was unset on this machine. Reordered to
`vim vi nano`, and `conf` now takes an editor name: `odoo19 conf vim`,
`odoo19 conf nano`, or any program on `PATH`.

**Bug found while testing it.** The "is this word an editor?" check was

```bash
command -v "$1" >/dev/null 2>&1 && _open_conf "$1"
```

`command -v` also resolves **shell builtins**, and `unset` is one. So
`odoo19 conf unset db_name` was interpreted as "open the config with the editor
`unset`" — which ran the builtin, did nothing, and printed nothing. A silent no-op
where a config key should have been commented out.

Two fixes:

1. `set` and `unset` are now matched as reserved subcommands *before* the editor
   check, alongside `path` / `show` / `get`.
2. The editor check now requires the name to resolve to an **absolute path**, which
   no builtin ever does:
   ```bash
   case "$(command -v "$1" 2>/dev/null)" in
     /*) _open_conf "$1"; return ;;
   esac
   ```

`conf unset` also now warns when there is no active line to comment out, instead of
reporting success either way.

**Third lesson for the list:** `command -v` is not a test for "is this an external
program" — it matches builtins, functions and aliases too. Check that the result is
an absolute path.

---

## Summary of everything changed on this machine

**Created**
- `~/.odoo-cli/` — the whole tool, self-contained
- `odoo8/odoo-server/odoo8.conf` — odoo8 had no config at all

**Modified** (both backed up to `~/.odoo-cli/backups/` first)
- `~/.zshrc` — one line appended, the PATH export
- `~/.odoo_nav.zsh` — dispatcher added, `odooNN` now routes verbs to the CLI

**Temporarily modified, then restored**
- `odoo18/…/odoo.conf` — the lifecycle test, reverted from backup
- `odoo19/…/odoo.conf` — rewritten to the same value it already had

**Not changed**
- every other Odoo config, all source code, all custom addons

To undo everything: remove the PATH line from `~/.zshrc`, restore
`~/.odoo_nav.zsh` from `~/.odoo-cli/backups/`, `rm -rf ~/.odoo-cli`, `exec zsh`.

---

## Two lessons worth keeping

1. **`pgrep -f` and `grep` take regexes, and real paths contain `.` `+` `(` `)`.**
   Always escape a path before using it as a pattern. This failure is silent.
2. **`ls a b` fails if *either* argument fails.** For "does any of these exist"
   checks, use `find`, not `ls` with multiple globs.
