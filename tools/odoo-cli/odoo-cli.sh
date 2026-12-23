#!/bin/bash
# odoo-cli.sh - manage multiple local Odoo versions from the terminal.
# Invoked as: odoo-cli.sh <VER> <command> [args...]
# The odooNN wrapper scripts in ~/.odoo-cli/bin supply <VER>.

set -uo pipefail

ODOO_CLI_HOME="${ODOO_CLI_HOME:-$HOME/.odoo-cli}"
REGISTRY="$ODOO_CLI_HOME/versions.conf"
RUNDIR="$ODOO_CLI_HOME/run"
BAKDIR="$ODOO_CLI_HOME/backups"
mkdir -p "$RUNDIR" "$BAKDIR"

# ---------- pretty output ----------
if [ -t 1 ]; then
  C_R=$'\033[31m'; C_G=$'\033[32m'; C_Y=$'\033[33m'; C_B=$'\033[36m'; C_D=$'\033[2m'; C_0=$'\033[0m'
else
  C_R=; C_G=; C_Y=; C_B=; C_D=; C_0=
fi
info() { printf '%s\n' "${C_B}==>${C_0} $*"; }
ok()   { printf '%s\n' "${C_G}OK${C_0}  $*"; }
warn() { printf '%s\n' "${C_Y}WARN${C_0} $*" >&2; }
die()  { printf '%s\n' "${C_R}ERROR${C_0} $*" >&2; exit 1; }

VER="${1:-}"; shift || true
[ -n "$VER" ] || die "no version given"

# ---------- optional instance:  odooNN @<name> <command> ----------
# Several servers of the SAME version can run side by side. Each instance is
# just another config file next to the default one:
#     odoo.conf          -> the default instance   (odoo19 start)
#     odoo.<name>.conf   -> instance <name>         (odoo19 @<name> start)
# with its own port, db, addons, pid file and log.
INST=""
case "${1:-}" in
  @*) INST="${1#@}"; shift ;;
esac
valid_inst_name() {
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 1 ;; esac
  [ "$1" != default ]
}
if [ -n "$INST" ] && [ "$INST" != default ]; then
  valid_inst_name "$INST" || die "bad instance name '@$INST' (use letters, digits, - and _)"
fi
[ "$INST" = default ] && INST=""

# ---------- load this version's row from the registry ----------
ROW=$(grep -E "^${VER}\|" "$REGISTRY" 2>/dev/null | head -1)
[ -n "$ROW" ] || die "odoo${VER} is not configured. Add a row for it in $REGISTRY"

IFS='|' read -r _v ROOT BIN CONF PYTHON CORE_ADDONS CUSTOM_ADDONS <<<"$ROW"

BASE_CONF="$ROOT/$CONF"
CONF_STEM="${CONF%.conf}"                  # odoo  (or odoo8 for v8)
BIN_PATH="$ROOT/$BIN"

inst_conf_path() { printf '%s/%s.%s.conf' "$ROOT" "$CONF_STEM" "$1"; }

# Point every per-instance variable at instance $1 ("" = default).
select_instance() {
  INST="$1"
  if [ -n "$INST" ]; then
    CONF_PATH=$(inst_conf_path "$INST")
    ID="odoo${VER}@${INST}"          # used in file names
    TAG="odoo${VER} @${INST}"        # used in messages - what you type
  else
    CONF_PATH="$BASE_CONF"
    ID="odoo${VER}"
    TAG="odoo${VER}"
  fi
  PIDFILE="$RUNDIR/${ID}.pid"
  LOGFILE="$RUNDIR/${ID}.log"
}
select_instance "$INST"

# Every instance config of this version, one name per line.
list_instances() {
  local f n
  for f in "$ROOT/$CONF_STEM".*.conf; do
    [ -f "$f" ] || continue
    n="${f##*/}"; n="${n#"$CONF_STEM".}"; n="${n%.conf}"
    valid_inst_name "$n" && printf '%s\n' "$n"
  done
}

# Guard used by every command that actually needs a working install.
require_install() {
  [ -n "$ROOT" ]   || die "odoo${VER}: ROOT is empty in $REGISTRY"
  [ -d "$ROOT" ]   || die "${TAG}: server root not found: $ROOT"
  [ -f "$BIN_PATH" ] || die "${TAG}: server binary not found: $BIN_PATH"
}
require_python() {
  [ -n "$PYTHON" ] || die "odoo${VER}: no PYTHON set in $REGISTRY"
  [ -x "$PYTHON" ] || die "${TAG}: interpreter not found: $PYTHON
      Create the venv first - see the notes for odoo${VER} in $REGISTRY"
}

# ---------- config helpers ----------
# Value of an active (uncommented) key in the conf file.
conf_get() {
  [ -f "$CONF_PATH" ] || return 1
  sed -n -E "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*(.*)$/\1/p" "$CONF_PATH" | head -1
}

conf_port() {
  local p
  p=$(conf_get http_port); [ -n "${p:-}" ] || p=$(conf_get xmlrpc_port)
  printf '%s' "${p:-}"
}

# Where odoo actually writes its log: the conf's logfile= if set, else our capture.
effective_log() {
  local lf
  lf=$(conf_get logfile 2>/dev/null)
  lf="${lf//[[:space:]]/}"
  if [ -n "$lf" ] && [ "$lf" != "False" ] && [ "$lf" != "None" ]; then
    printf '%s' "$lf"
  else
    printf '%s' "$LOGFILE"
  fi
}

backup_conf() {
  cp "$CONF_PATH" "$BAKDIR/${ID}.conf.$(date +%Y%m%d-%H%M%S)"
  cp "$CONF_PATH" "$CONF_PATH.bak"
  # keep only the 20 most recent backups per version
  ls -1t "$BAKDIR/${ID}.conf."* 2>/dev/null | tail -n +21 | while read -r f; do rm -f "$f"; done
}

# Set an active key in the config, keeping every ;-commented variant intact.
#   - an active line exists  -> rewrite the first one
#   - only commented ones    -> insert right after the last of them
#   - no mention at all      -> insert just after [options]
conf_set() {
  local key="$1" val="$2" newline insert_at tmp
  newline="$key = $val"
  tmp=$(mktemp)

  if grep -qE "^[[:space:]]*${key}[[:space:]]*=" "$CONF_PATH"; then
    awk -v k="$key" -v nl="$newline" '
      !done && $0 ~ ("^[[:space:]]*" k "[[:space:]]*=") { print nl; done=1; next }
      { print }
    ' "$CONF_PATH" > "$tmp"
  else
    insert_at=$(grep -nE "${key}[[:space:]]*=" "$CONF_PATH" | tail -1 | cut -d: -f1)
    [ -n "$insert_at" ] || insert_at=$(grep -nE '^[[:space:]]*\[options\]' "$CONF_PATH" | head -1 | cut -d: -f1)
    if [ -n "$insert_at" ]; then
      awk -v nl="$newline" -v at="$insert_at" 'NR==at { print; print nl; next } { print }' "$CONF_PATH" > "$tmp"
    else
      cp "$CONF_PATH" "$tmp"; printf '%s\n' "$newline" >> "$tmp"
    fi
  fi
  cat "$tmp" > "$CONF_PATH"
  rm -f "$tmp"
}

# Comment out an active key.
conf_unset() {
  local key="$1" tmp
  tmp=$(mktemp)
  awk -v k="$key" '
    !done && $0 ~ ("^[[:space:]]*" k "[[:space:]]*=") { print "; " $0; done=1; next }
    { print }
  ' "$CONF_PATH" > "$tmp"
  cat "$tmp" > "$CONF_PATH"
  rm -f "$tmp"
}

set_addons_path() { conf_set addons_path "$1"; }

# ---------- process helpers ----------
# pgrep -f / grep -E take an ERE, and the paths contain "." and "+"
# (odoo-19.0+e.2026...), so literals have to be escaped or they silently fail.
re_escape() { printf '%s' "$1" | sed -e 's/[][\\.^$*+?(){}|\/]/\\&/g'; }

running_pids() {
  # Processes running THIS version's binary - which catches servers started
  # from PyCharm too, not just ones we launched - narrowed to this instance by
  # the config named on the command line:
  #   instance <name> -> cmdline mentions odoo.<name>.conf
  #   default         -> cmdline mentions no odoo.<something>.conf at all
  local pat stem pid cmd out=""
  pat=$(re_escape "$BIN_PATH")
  stem=$(re_escape "$CONF_STEM")
  for pid in $(pgrep -f "$pat" 2>/dev/null); do
    cmd=$(ps -o command= -p "$pid" 2>/dev/null) || continue
    if [ -n "$INST" ]; then
      printf '%s' "$cmd" | grep -qE "(^|[ /=])${stem}\.$(re_escape "$INST")\.conf( |$)" || continue
    else
      printf '%s' "$cmd" | grep -qE "(^|[ /=])${stem}\.[A-Za-z0-9_-]+\.conf( |$)" && continue
    fi
    out="$out$pid "
  done
  printf '%s' "$out"
}

is_running() { [ -n "$(running_pids)" ]; }

port_owner() {
  local p; p=$(conf_port); [ -n "$p" ] || return 1
  lsof -nP -iTCP:"$p" -sTCP:LISTEN -t 2>/dev/null | tr '\n' ' '
}

# ---------- commands ----------
cmd_start() {
  require_install; require_python
  [ -f "$CONF_PATH" ] || die "${TAG}: config not found: $CONF_PATH"

  if is_running; then
    warn "${TAG} is already running (pid $(running_pids)). Use '${TAG} restart'."
    return 1
  fi
  local p; p=$(conf_port)
  if [ -n "$p" ] && [ -n "$(port_owner)" ]; then
    die "port $p is already in use by pid $(port_owner) - stop that first"
  fi

  info "starting ${TAG}"
  printf '%s\n' "${C_D}     conf   $CONF_PATH${C_0}"
  printf '%s\n' "${C_D}     python $PYTHON${C_0}"
  printf '%s\n' "${C_D}     addons $(conf_get addons_path)${C_0}"

  cd "$ROOT" || die "cannot cd to $ROOT"
  : > "$LOGFILE"

  # --stop-after-init means "do the work and exit". Run it in the foreground so
  # you watch it happen; backgrounding it would look like a startup crash.
  local a oneshot=0
  for a in "$@"; do [ "$a" = "--stop-after-init" ] && oneshot=1; done
  if [ "$oneshot" = 1 ]; then
    info "one-shot run (--stop-after-init), output below"
    "$PYTHON" "$BIN_PATH" -c "$CONF_PATH" "$@" 2>&1 | tee "$LOGFILE"
    local rc=${PIPESTATUS[0]}
    [ "$rc" = 0 ] && ok "finished" || printf '%s\n' "${C_R}ERROR${C_0} exited with status $rc" >&2
    return "$rc"
  fi

  nohup "$PYTHON" "$BIN_PATH" -c "$CONF_PATH" "$@" >>"$LOGFILE" 2>&1 &
  local pid=$!
  printf '%s\n' "$pid" > "$PIDFILE"

  # Give it a moment, then confirm it did not die on startup.
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    kill -0 "$pid" 2>/dev/null || break
    [ -n "$p" ] && [ -n "$(port_owner)" ] && break
    sleep 1
  done

  if kill -0 "$pid" 2>/dev/null; then
    ok "${TAG} started (pid $pid)${p:+ on http://localhost:$p}"
    printf '%s\n' "${C_D}     log: ${TAG} log${C_0}"
  else
    rm -f "$PIDFILE"
    printf '%s\n' "${C_R}ERROR${C_0} ${TAG} exited during startup. Last lines:" >&2
    tail -25 "$LOGFILE" >&2
    return 1
  fi
}

cmd_stop() {
  require_install
  local pids; pids=$(running_pids)
  if [ -z "$pids" ]; then
    info "${TAG} is not running"
    rm -f "$PIDFILE"
    return 0
  fi
  info "stopping ${TAG} (pid $pids)"
  kill $pids 2>/dev/null
  local i
  for i in 1 2 3 4 5 6 7 8 9 10; do
    is_running || break
    sleep 1
  done
  if is_running; then
    warn "did not exit on SIGTERM, forcing"
    kill -9 $(running_pids) 2>/dev/null
    sleep 1
  fi
  rm -f "$PIDFILE"
  is_running && die "${TAG} still running: $(running_pids)"
  ok "${TAG} stopped"
}

cmd_restart() { cmd_stop; sleep 1; cmd_start "$@"; }

cmd_status() {
  local pids p owner
  pids=$(running_pids); p=$(conf_port); owner=$(port_owner)
  printf '%s\n' "${C_B}${TAG}${C_0}"
  printf '  %-14s %s\n' "instance" "${INST:-default}"
  printf '  %-14s %s\n' "root"    "${ROOT:-<unset>}"
  printf '  %-14s %s\n' "conf"    "$CONF_PATH"
  printf '  %-14s %s\n' "python"  "${PYTHON:-<unset>}"
  printf '  %-14s %s\n' "port"    "${p:-<none in conf>}"
  if [ -n "$pids" ]; then
    printf '  %-14s %s\n' "state" "${C_G}running${C_0} (pid $pids)"
    [ -n "$p" ] && printf '  %-14s %s\n' "url" "http://localhost:$p"
  else
    printf '  %-14s %s\n' "state" "${C_R}stopped${C_0}"
    [ -n "$owner" ] && printf '  %-14s %s\n' "note" "port $p held by pid $owner (other process)"
  fi
  printf '  %-14s %s\n' "db"      "$(conf_get db_name || echo '<none>')"
  local dp; dp=$(conf_get db_port); dp="${dp:-5432}"
  printf '  %-14s %s\n' "postgres" "$(pg_ver_for_port "$dp") (port $dp)"
  printf '  %-14s %s\n' "addons"  "$(conf_get addons_path || echo '<none>')"
}

cmd_log() {
  local lf n follow=1
  lf=$(effective_log); n=100
  case "${1:-}" in
    path) printf '%s\n' "$lf"; return 0 ;;
    -n|--lines) n="${2:-100}"; shift 2 ;;
    ''|*[!0-9]*) : ;;
    *) n="$1"; shift ;;
  esac
  [ "${1:-}" = "--no-follow" ] && follow=0
  [ -f "$lf" ] || die "no log file yet: $lf  (start ${TAG} first)"
  info "tailing $lf  (ctrl-c to quit)"
  if [ "$follow" = 1 ]; then tail -n "$n" -f "$lf"; else tail -n "$n" "$lf"; fi
}

# Open the config. $1 = editor to use; empty means "pick the default".
# Preference: the one named on the command line > $ODOO_EDITOR > $EDITOR > vim.
_open_conf() {
  local ed="${1:-}" c
  [ -n "$ed" ] || ed="${ODOO_EDITOR:-${EDITOR:-}}"
  if [ -z "$ed" ]; then
    for c in vim vi nano; do command -v "$c" >/dev/null 2>&1 && { ed="$c"; break; }; done
  fi
  [ -n "$ed" ] || die "no editor found - try: ${TAG} conf vim"
  command -v "${ed%% *}" >/dev/null 2>&1 || die "editor not installed: ${ed%% *}"
  info "opening $CONF_PATH with $ed"
  $ed "$CONF_PATH"
}

cmd_conf() {
  [ -f "$CONF_PATH" ] || die "config not found: $CONF_PATH"

  # No arguments -> open in the default editor.
  [ $# -eq 0 ] && { _open_conf ""; return; }

  case "$1" in
    path)      printf '%s\n' "$CONF_PATH"; return ;;
    show|cat)  cat "$CONF_PATH"; return ;;
    edit|open) shift; _open_conf "${1:-}"; return ;;
    get)       shift
               [ $# -gt 0 ] || die "usage: ${TAG} conf get <key>"
               local k; for k in "$@"; do printf '%-16s %s\n' "$k" "$(conf_get "$k")"; done
               return ;;
    unset)     shift
               [ $# -gt 0 ] || die "usage: ${TAG} conf unset <key>"
               backup_conf
               local uk
               for uk in "$@"; do
                 if [ -n "$(conf_get "$uk")" ]; then conf_unset "$uk"; ok "commented out: $uk"
                 else warn "no active '$uk' line to comment out"; fi
               done
               return ;;
    set)       shift
               [ $# -gt 0 ] || die "usage: ${TAG} conf set <key>=<value>" ;;
  esac

  # A bare word that names an installed program = "open with this editor",
  # e.g. `odoo19 conf vim` or `odoo19 conf nano`. Reserved subcommands are
  # matched above, and flags / key=value fall through to write mode below.
  # `command -v` also resolves shell builtins (set, unset, ...), so require the
  # name to resolve to an absolute path - i.e. a real program - before treating
  # it as an editor.
  case "$1" in
    -*|*=*) : ;;
    *) case "$(command -v "$1" 2>/dev/null)" in
         /*) _open_conf "$1"; return ;;
       esac ;;
  esac

  # Write mode. Collect every key=value change first, apply them in one pass,
  # so a bad argument cannot leave the config half-written.
  local -a keys vals
  local restart=0 arg

  _stage() { keys+=("$1"); vals+=("$2"); }

  while [ $# -gt 0 ]; do
    arg="$1"
    case "$arg" in
      -d|--db|--db-name)   [ -n "${2:-}" ] || die "$arg needs a value"; _stage db_name      "$2"; shift 2 ;;
      --db-host)           [ -n "${2:-}" ] || die "$arg needs a value"; _stage db_host      "$2"; shift 2 ;;
      --db-port)           [ -n "${2:-}" ] || die "$arg needs a value"; _stage db_port      "$2"; shift 2 ;;
      --db-user|-r)        [ -n "${2:-}" ] || die "$arg needs a value"; _stage db_user      "$2"; shift 2 ;;
      --db-password|-w)    [ -n "${2:-}" ] || die "$arg needs a value"; _stage db_password  "$2"; shift 2 ;;
      -p|--port|--http-port) [ -n "${2:-}" ] || die "$arg needs a value"; _stage http_port  "$2"; shift 2 ;;
      --workers)           [ -n "${2:-}" ] || die "$arg needs a value"; _stage workers      "$2"; shift 2 ;;
      -R|--restart)        restart=1; shift ;;
      *=*)                 _stage "${arg%%=*}" "${arg#*=}"; shift ;;
      -u|-i)               die "$arg is not a config key - use: ${TAG} update <modules>   (or install)" ;;
      *)                   die "unknown option: $arg
       edit:   ${TAG} conf                    ${TAG} conf vim | nano
       write:  ${TAG} conf -d <db>            ${TAG} conf <key>=<value>
       read:   ${TAG} conf get <key>          ${TAG} conf show
       clear:  ${TAG} conf unset <key>" ;;
    esac
  done

  [ "${#keys[@]}" -gt 0 ] || die "nothing to change"

  backup_conf
  local i
  for i in "${!keys[@]}"; do
    conf_set "${keys[$i]}" "${vals[$i]}"
    ok "${keys[$i]} = ${vals[$i]}"
  done
  printf '%s\n' "${C_D}     in $CONF_PATH${C_0}"

  if [ "$restart" = 1 ]; then
    cmd_restart
  elif is_running; then
    info "${TAG} is running - '${TAG} restart' to pick this up"
  fi
}

cmd_addons() {
  [ -d "$CUSTOM_ADDONS" ] || die "custom_addons not found: $CUSTOM_ADDONS"

  # A directory is a usable addons_path entry when at least one of its immediate
  # children is a module, i.e. holds __manifest__.py (v9+) or __openerp__.py (v8).
  _module_count() {
    find "$1" -mindepth 2 -maxdepth 2 \( -name __manifest__.py -o -name __openerp__.py \) \
      2>/dev/null | wc -l | tr -d ' '
  }

  info "addons folders under $CUSTOM_ADDONS"
  printf '%s\n' "${C_D}     pass any of these to: ${TAG} run <name>[,<name>...]${C_0}"

  local d sub n name subname
  for d in "$CUSTOM_ADDONS"/*/; do
    [ -d "$d" ] || continue
    name=$(basename "$d")
    n=$(_module_count "$d")
    if [ "$n" -gt 0 ]; then
      printf '  %-34s %s\n' "$name" "${C_D}${n} modules${C_0}"
    else
      # Not an addons dir itself - look one level deeper (e.g. vm_dms/vm).
      local found=0
      for sub in "$d"*/; do
        [ -d "$sub" ] || continue
        n=$(_module_count "$sub")
        [ "$n" -gt 0 ] || continue
        subname=$(basename "$sub")
        printf '  %-34s %s\n' "$name/$subname" "${C_D}${n} modules${C_0}"
        found=1
      done
      [ "$found" = 1 ] || printf '  %-34s %s\n' "$name" "${C_D}(no modules found)${C_0}"
    fi
  done
}

# "a,b/c,/abs/path" -> full addons_path (core addons first). Prints the path;
# returns 1 (after warning) if any folder is missing.
resolve_addons() {
  local list="$1" paths="$CORE_ADDONS" tok abs missing=0
  # Split on commas; trim whitespace around each entry.
  local IFS=','
  for tok in $list; do
    tok="${tok#"${tok%%[![:space:]]*}"}"; tok="${tok%"${tok##*[![:space:]]}"}"
    [ -n "$tok" ] || continue
    case "$tok" in
      /*) abs="$tok" ;;
      ~*) abs="${tok/#\~/$HOME}" ;;
      *)  abs="$CUSTOM_ADDONS/$tok" ;;
    esac
    abs="${abs%/}"
    if [ ! -d "$abs" ]; then
      warn "not a directory: $abs"
      missing=1
    fi
    paths="$paths,$abs"
  done
  unset IFS
  [ "$missing" = 0 ] || return 1
  printf '%s' "$paths"
}

cmd_run() {
  require_install
  [ -f "$CONF_PATH" ] || die "config not found: $CONF_PATH"
  # -n / --no-restart: rewrite the config but leave the server alone
  # (useful when you launch from PyCharm and only want the path updated).
  local restart=1 args=() a
  for a in "$@"; do
    case "$a" in
      -n|--no-restart) restart=0 ;;
      *) args+=("$a") ;;
    esac
  done
  set -- ${args+"${args[@]}"}

  local list="${1:-}"
  [ -n "$list" ] || die "usage: ${TAG} run <folder>[,<folder2>,...] [extra odoo args]
       names resolve under $CUSTOM_ADDONS
       absolute paths (starting with /) are used as-is
       e.g. ${TAG} run vm,vm_dms/vm"
  shift

  local paths
  paths=$(resolve_addons "$list") || die "aborting - fix the paths above (see: ${TAG} addons)"

  backup_conf
  set_addons_path "$paths"
  ok "addons_path updated in $CONF_PATH"
  printf '%s\n' "${C_D}  $paths${C_0}"

  if [ "$restart" = 1 ]; then
    cmd_restart "$@"
  else
    info "not restarting (--no-restart)"
  fi
}

# odooNN update <modules> [-d db] [--stop] [extra odoo args]
# Restarts the server with -u, which is how Odoo applies changed xml/views/fields.
_cmd_upgrade() {
  local flag="$1" what="$2"; shift 2
  local mods="${1:-}"
  [ -n "$mods" ] || die "usage: ${TAG} $what <module>[,<module>...] [-d <db>] [--stop]
       --stop   run once and exit (--stop-after-init) instead of staying up
       -d <db>  use this database for this run only (does not edit the config)
       e.g. ${TAG} $what 7c_sale_ext,7c_account --stop"
  shift

  # Translate the shorthand and keep everything else as passthrough.
  local -a extra; local a
  for a in "$@"; do
    case "$a" in
      --stop) extra+=("--stop-after-init") ;;
      *)      extra+=("$a") ;;
    esac
  done

  local db; db=$(conf_get db_name)
  info "$what: $mods   ${C_D}(db: ${db:-<none set>})${C_0}"
  cmd_restart "$flag" "$mods" ${extra+"${extra[@]}"}
}

cmd_update()  { _cmd_upgrade -u update  "$@"; }
cmd_install() { _cmd_upgrade -i install "$@"; }

# odooNN db            -> show the configured database
# odooNN db <name>     -> set db_name in the config
cmd_db() {
  if [ $# -eq 0 ]; then
    printf '%s\n' "$(conf_get db_name)"
    return
  fi
  # keep an active dbfilter pointing at the same db, or Odoo would hide it
  if [ -n "$(conf_get dbfilter)" ]; then
    cmd_conf -d "$1" "dbfilter=^$1\$" "${@:2}"
  else
    cmd_conf -d "$1" "${@:2}"
  fi
}

# odooNN pg            -> which PostgreSQL this server talks to
# odooNN pg 18 [-R]    -> point it at PostgreSQL 18 (db_port + pg_path), -R restarts
# Ports come from the pg-cli registry (~/.pg-cli/versions.conf).
PG_REGISTRY="${PG_CLI_HOME:-$HOME/.pg-cli}/versions.conf"

pg_ver_for_port() {
  grep -E "^[0-9]+\|$1\$" "$PG_REGISTRY" 2>/dev/null | head -1 | cut -d'|' -f1
}

cmd_pg() {
  [ -f "$CONF_PATH" ] || die "config not found: $CONF_PATH"
  local port; port=$(conf_get db_port); port="${port:-5432}"

  if [ $# -eq 0 ]; then
    local v; v=$(pg_ver_for_port "$port")
    printf '  %-10s %s\n' "postgres" "${v:-?} (port $port)"
    printf '  %-10s %s\n' "pg_path"  "$(conf_get pg_path)"
    printf '%s\n' "${C_D}  available:${C_0}"
    grep -E '^[0-9]+\|' "$PG_REGISTRY" 2>/dev/null | while IFS='|' read -r pv pp; do
      printf '    %-6s port %s\n' "$pv" "$pp"
    done
    printf '%s\n' "${C_D}  switch: ${TAG} pg <ver> [-R]${C_0}"
    return
  fi

  local want="$1" restart=0; shift
  case "${1:-}" in -R|--restart) restart=1 ;; esac
  local row; row=$(grep -E "^${want}\|" "$PG_REGISTRY" 2>/dev/null | head -1)
  [ -n "$row" ] || die "PostgreSQL $want is not in $PG_REGISTRY"
  local newport="${row#*|}" bin="/opt/homebrew/opt/postgresql@${want}/bin"
  [ -x "$bin/pg_dump" ] || die "PostgreSQL $want is not installed ($bin)"
  "$bin/pg_isready" -q -h localhost -p "$newport" || warn "PostgreSQL $want is not running on $newport - start it: postgres$want start"

  # pg_path makes Odoo's backup/restore use the matching pg_dump/pg_restore.
  local -a args=(db_port="$newport" pg_path="$bin")
  [ "$restart" = 1 ] && args+=(-R)
  cmd_conf "${args[@]}"
}

# ---------- instances ----------
# Odoo 8-10 call the web port xmlrpc_port; 11+ call it http_port.
# The live-chat/bus port is longpolling_port up to 15, gevent_port from 16.
port_key()     { if [ "$VER" -lt 11 ]; then echo xmlrpc_port;  else echo http_port;   fi; }
old_port_key() { if [ "$VER" -lt 11 ]; then echo http_port;    else echo xmlrpc_port; fi; }
bus_key()      { if [ "$VER" -lt 16 ]; then echo longpolling_port; else echo gevent_port; fi; }
old_bus_key()  { if [ "$VER" -lt 16 ]; then echo gevent_port;  else echo longpolling_port; fi; }

# Is a port listening, or already promised to some config of ANY version?
port_taken() {
  local p="$1" roots r
  lsof -nP -iTCP:"$p" -sTCP:LISTEN -t >/dev/null 2>&1 && return 0
  roots=$(grep -E '^[0-9]+\|' "$REGISTRY" | cut -d'|' -f2)
  for r in $roots; do
    grep -qsE "^[[:space:]]*(http_port|xmlrpc_port|gevent_port|longpolling_port)[[:space:]]*=[[:space:]]*${p}[[:space:]]*$" \
      "$r"/*.conf && return 0
  done
  return 1
}

# Next free web port: default port + 100, +200, ...  (9019 -> 9119, 9219, ...)
# so the last two digits still tell you the Odoo version.
next_free_port() {
  local base="$1" k p
  for k in 1 2 3 4 5 6 7 8 9; do
    p=$((base + 100 * k))
    port_taken "$p" || { printf '%s' "$p"; return 0; }
  done
  return 1
}

# Comment out every active occurrence of a key.
conf_unset_all() { while [ -n "$(conf_get "$1")" ]; do conf_unset "$1"; done; }

cmd_new() {
  require_install
  local name="" port="" db="" addons="" from="" pg=""
  # name can come as `odoo19 new <name>` or `odoo19 @<name> new`
  [ -n "$INST" ] && name="$INST"
  while [ $# -gt 0 ]; do
    case "$1" in
      -p|--port)   [ -n "${2:-}" ] || die "$1 needs a value"; port="$2"; shift 2 ;;
      -d|--db)     [ -n "${2:-}" ] || die "$1 needs a value"; db="$2"; shift 2 ;;
      -a|--addons) [ -n "${2:-}" ] || die "$1 needs a value"; addons="$2"; shift 2 ;;
      --from)      [ -n "${2:-}" ] || die "$1 needs a value"; from="${2#@}"; shift 2 ;;
      --pg)        [ -n "${2:-}" ] || die "$1 needs a value"; pg="$2"; shift 2 ;;
      -*)          die "unknown option: $1" ;;
      *)           [ -z "$name" ] || die "only one instance name, got '$name' and '$1'"
                   name="${1#@}"; shift ;;
    esac
  done
  [ -n "$name" ] || die "usage: odoo${VER} new <name> [-a <addons>[,<more>]] [-d <db>] [-p <port>] [--pg 17|18] [--from <instance>]
       e.g. odoo${VER} new yigtl -a yigtl -d yigtl_db"
  valid_inst_name "$name" || die "bad instance name '$name' (letters, digits, - and _; not 'default')"

  # Source config: the default one, or another instance with --from.
  local src="$BASE_CONF"
  [ -n "$from" ] && src=$(inst_conf_path "$from")
  [ -f "$src" ] || die "source config not found: $src"

  local dest; dest=$(inst_conf_path "$name")
  [ -e "$dest" ] && die "instance '$name' already exists: $dest
       use: odoo${VER} @$name conf     (or: odoo${VER} rm $name)"

  # Resolve everything BEFORE writing anything.
  if [ -n "$pg" ]; then
    grep -qE "^${pg}\|" "$PG_REGISTRY" 2>/dev/null || die "PostgreSQL $pg is not in $PG_REGISTRY"
    [ -x "/opt/homebrew/opt/postgresql@${pg}/bin/pg_dump" ] || die "PostgreSQL $pg is not installed"
  fi
  local addons_path=""
  if [ -n "$addons" ]; then
    addons_path=$(resolve_addons "$addons") || die "aborting - fix the paths above (see: odoo${VER} addons)"
  fi
  if [ -z "$port" ]; then
    local base; base=$(conf_get http_port); [ -n "$base" ] || base=$(conf_get xmlrpc_port)
    base="${base//[[:space:]]/}"; [ -n "$base" ] || base=$((9000 + VER))
    port=$(next_free_port "$base") || die "no free port found near $base - pass one with -p"
  else
    case "$port" in *[!0-9]*) die "port must be a number: $port" ;; esac
    port_taken "$port" && die "port $port is already used (listening, or in another config)"
  fi
  local bus=$((port + 1000))
  while port_taken "$bus"; do bus=$((bus + 1)); done

  # Write a clean copy: only the active lines of the source config.
  {
    printf '; odoo%s instance "%s"  -  manage with: odoo%s @%s <command>\n' "$VER" "$name" "$VER" "$name"
    printf '; created %s by odoo-cli from %s\n' "$(date '+%Y-%m-%d %H:%M')" "${src##*/}"
    printf '[options]\n'
    grep -vE '^[[:space:]]*([;#]|$|\[options\])' "$src"
  } > "$dest"

  select_instance "$name"
  conf_set "$(port_key)" "$port";   conf_unset_all "$(old_port_key)"
  conf_set "$(bus_key)"  "$bus";    conf_unset_all "$(old_bus_key)"
  # These must never be shared between two running servers.
  conf_unset_all logfile
  conf_unset_all pidfile
  if [ -n "$db" ]; then
    conf_set db_name  "$db"
    conf_set dbfilter "^${db}\$"     # this instance only ever shows its own db
  elif [ -z "$from" ]; then
    conf_unset_all db_name; conf_unset_all dbfilter
  fi
  [ -n "$addons_path" ] && conf_set addons_path "$addons_path"
  [ -n "$pg" ] && cmd_pg "$pg" >/dev/null

  ok "created ${TAG}"
  printf '  %-8s %s\n' conf "$CONF_PATH"
  printf '  %-8s %s\n' url  "http://localhost:$port"
  printf '  %-8s %s\n' db   "$(conf_get db_name || true)${db:+ (dbfilter ^$db\$)}"
  [ -n "$(conf_get db_name)" ] || printf '  %-8s %s\n' "" "${C_D}none - set one: ${TAG} db <name>${C_0}"
  printf '  %-8s %s\n' addons "$(conf_get addons_path)"
  printf '  %-8s %s\n' postgres "$(pg_ver_for_port "$(conf_get db_port || echo 5432)") (port $(conf_get db_port || echo 5432))"
  [ -z "$addons_path" ] && [ -z "$from" ] && \
    printf '%s\n' "${C_Y}note${C_0} addons copied from the default instance - change with: ${TAG} run <folder> -n"
  printf '\n  start it:  %s\n' "${C_B}${TAG} start${C_0}"
}

# One table of every instance of this version.
cmd_instances() {
  local n p db st add pids
  printf '%s\n' "${C_B}odoo${VER} instances${C_0}"
  printf '  %-14s %-6s %-9s %-24s %s\n' INSTANCE PORT STATE DB ADDONS
  for n in "" $(list_instances); do
    select_instance "$n"
    p=$(conf_port); p="${p//[[:space:]]/}"
    db=$(conf_get db_name); db="${db//[[:space:]]/}"
    pids=$(running_pids)
    # addons_path minus the core dir, shown as folder names
    add=$(conf_get addons_path | tr ',' '\n' | sed 's#/*[[:space:]]*$##' \
          | grep -vxF "$CORE_ADDONS" | sed 's#.*/##' | paste -sd, -)
    # pad first, colour after - escape codes would throw the columns off
    if [ -n "$pids" ]; then st="${C_G}$(printf '%-9s' running)${C_0}"; else st="${C_D}$(printf '%-9s' stopped)${C_0}"; fi
    printf '  %-14s %-6s %s %-24s %s\n' "${n:-default}" "${p:--}" "$st" "${db:--}" "${add:--}"
  done
  printf '%s\n' "${C_D}  new: odoo${VER} new <name> -a <addons> -d <db>    use: odoo${VER} @<name> start${C_0}"
}

# Machine-readable list of RUNNING instances of this version, for odoo-ps /
# odoo-killall. One line each:  ver|instance|port|pids|uptime|db|listening
cmd__running() {
  local n p db pids up lis
  for n in "" $(list_instances); do
    select_instance "$n"
    pids=$(running_pids); pids="${pids% }"
    [ -n "$pids" ] || continue
    p=$(conf_port); p="${p//[[:space:]]/}"
    db=$(conf_get db_name); db="${db//[[:space:]]/}"
    up=$(ps -o etime= -p "${pids%% *}" 2>/dev/null | tr -d ' ')
    lis=no; [ -n "$p" ] && [ -n "$(port_owner)" ] && lis=yes
    printf '%s|%s|%s|%s|%s|%s|%s\n' "$VER" "${n:-default}" "$p" "$pids" "$up" "$db" "$lis"
  done
}

# Machine-readable list of ALL instances of this version (running or not),
# for the OdooWeb dashboard:  ver|instance|port|pids|uptime|db|listening|db_port
cmd__all() {
  local n p db pids up lis dp
  for n in "" $(list_instances); do
    select_instance "$n"
    [ -f "$CONF_PATH" ] || continue
    pids=$(running_pids); pids="${pids% }"
    p=$(conf_port); p="${p//[[:space:]]/}"
    db=$(conf_get db_name); db="${db//[[:space:]]/}"
    dp=$(conf_get db_port); dp="${dp//[[:space:]]/}"
    up=; lis=no
    if [ -n "$pids" ]; then
      up=$(ps -o etime= -p "${pids%% *}" 2>/dev/null | tr -d ' ')
      [ -n "$p" ] && [ -n "$(port_owner)" ] && lis=yes
    fi
    printf '%s|%s|%s|%s|%s|%s|%s|%s\n' "$VER" "${n:-default}" "$p" "$pids" "$up" "$db" "$lis" "${dp:-5432}"
  done
}

# Project folders of this instance: addons_path minus the core addons. When a
# folder sits inside a git repo under custom_addons, the repo root is used.
repo_dirs() {
  local d top base out=""
  base="${CUSTOM_ADDONS%/}"
  while IFS= read -r d; do
    d="${d%/}"; [ -n "$d" ] || continue
    [ "$d" = "${CORE_ADDONS%/}" ] && continue
    case "$d" in */odoo/addons|*/openerp/addons) continue ;; esac
    [ -d "$d" ] || continue
    top=$(git -C "$d" rev-parse --show-toplevel 2>/dev/null)
    if [ -n "$top" ] && [ -n "$base" ] && [[ "$top" == "$base"/* ]]; then d="$top"; fi
    case $'\n'"$out" in *$'\n'"$d"$'\n'*) continue ;; esac
    out+="$d"$'\n'
  done < <(conf_get addons_path | tr ',' '\n' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')
  [ -n "$out" ] || out="$ROOT"$'\n'
  printf '%s' "$out"
}

cmd_repo() { repo_dirs; }

# Open the project in the Zed editor (all project folders in one window).
cmd_zed() {
  local cli=/Applications/Zed.app/Contents/MacOS/cli dirs=()
  [ -x "$cli" ] || cli=$(command -v zed 2>/dev/null)
  [ -n "$cli" ] || die "Zed is not installed (/Applications/Zed.app)"
  while IFS= read -r d; do [ -n "$d" ] && dirs+=("$d"); done < <(repo_dirs)
  info "opening ${TAG} in Zed: ${dirs[*]}"
  "$cli" "${dirs[@]}" >/dev/null 2>&1 </dev/null &
  disown 2>/dev/null
  return 0
}

# Web port "new" would pick for the next instance (used by the Instances app).
cmd__nextport() {
  local base; base=$(INST= ; select_instance ""; conf_get http_port); [ -n "$base" ] || base=$(conf_get xmlrpc_port)
  base="${base//[[:space:]]/}"; [ -n "$base" ] || base=$((9000 + VER))
  next_free_port "$base"
}

# psql on this instance's database, with the config's host/port/user/password
cmd_psql() {
  local db port host user pw bin v
  db=$(conf_get db_name | tr -d '[:space:]'); [ -n "$db" ] && [ "$db" != False ] || die "${TAG} has no db_name - set one first: ${TAG} db <name>"
  port=$(conf_get db_port | tr -d '[:space:]'); case "$port" in ''|False) port=5432 ;; esac
  host=$(conf_get db_host | tr -d '[:space:]'); case "$host" in False) host= ;; esac
  user=$(conf_get db_user | tr -d '[:space:]'); case "$user" in False) user= ;; esac
  pw=$(conf_get db_password | sed 's/[[:space:]]*$//'); case "$pw" in False) pw= ;; esac
  bin=$(conf_get pg_path | tr -d '[:space:]')
  if [ ! -x "$bin/psql" ]; then
    v=$(pg_ver_for_port "$port")
    for bin in "/opt/homebrew/opt/postgresql@$v/bin" "/usr/lib/postgresql/$v/bin" "$(dirname "$(command -v psql 2>/dev/null || echo /x/psql)")"; do
      [ -x "$bin/psql" ] && break
    done
  fi
  [ -x "$bin/psql" ] || die "psql not found (set pg_path, or: ${TAG} pg 17|18)"
  printf '%s\n' "${C_D}  ${TAG} -> $db on port $port${user:+ as $user}  (\\q to quit)${C_0}" >&2
  PGPASSWORD="$pw" exec "$bin/psql" ${host:+-h "$host"} -p "$port" ${user:+-U "$user"} -d "$db" "$@"
}

# Open the Odoo SERVER source (not the project) in Zed.
cmd_src() {
  require_install
  local cli=/Applications/Zed.app/Contents/MacOS/cli
  [ -x "$cli" ] || cli=$(command -v zed 2>/dev/null)
  [ -n "$cli" ] || die "Zed is not installed (/Applications/Zed.app)"
  info "opening odoo${VER} server code in Zed: $ROOT"
  "$cli" "$ROOT" >/dev/null 2>&1 </dev/null &
  disown 2>/dev/null
  return 0
}

# Open a terminal window for this instance (iTerm if installed, else Terminal):
#   odooNN @x term          -> the Odoo shell of the instance (odooNN @x shell)
#   odooNN @x term --cd     -> a plain zsh in the instance's project folder
#   odooNN @x term --psql   -> psql connected to the instance's database
cmd_term() {
  local line target
  if [ "${1:-}" = "--psql" ]; then
    [ -n "$(conf_get db_name)" ] || die "${TAG} has no db_name - set one first: ${TAG} db <name>"
    line="odoo${VER}${INST:+ @$INST} psql"
  elif [ "${1:-}" = "--cd" ]; then
    target=$(repo_dirs | head -1); [ -n "$target" ] || target="$ROOT"
    line="cd $(printf '%q' "$target")"
  else
    [ -n "$(conf_get db_name)" ] || die "${TAG} has no db_name - set one first: ${TAG} db <name>"
    line="odoo${VER}${INST:+ @$INST} shell"
  fi
  # passed to AppleScript as an argument, never pasted into the script text
  if [ "$(uname -s)" = Linux ]; then          # Linux: the desktop's terminal
    local t
    for t in gnome-terminal konsole x-terminal-emulator xterm; do
      command -v "$t" >/dev/null || continue
      case "$t" in
        gnome-terminal) setsid "$t" -- zsh -ic "$line; exec zsh" >/dev/null 2>&1 & ;;
        *)              setsid "$t" -e zsh -ic "$line; exec zsh" >/dev/null 2>&1 & ;;
      esac
      info "opened a terminal: $line"; return 0
    done
    die "no terminal program found - run it yourself: $line"
  elif [ -d /Applications/iTerm.app ]; then
    osascript - "$line" >/dev/null <<'OSA' || die "could not open iTerm (allow Automation for it in System Settings > Privacy)"
on run argv
  tell application "iTerm"
    activate
    set w to (create window with default profile)
    tell current session of w to write text (item 1 of argv)
  end tell
end run
OSA
  else
    osascript - "$line" >/dev/null <<'OSA' || die "could not open Terminal"
on run argv
  tell application "Terminal"
    activate
    do script (item 1 of argv)
  end tell
end run
OSA
  fi
  info "opened a terminal: $line"
}

cmd_rm() {
  local name="${1:-$INST}"; name="${name#@}"
  [ -n "$name" ] || die "usage: odoo${VER} rm <name>"
  valid_inst_name "$name" || die "the default instance (odoo.conf) cannot be removed"
  select_instance "$name"
  [ -f "$CONF_PATH" ] || die "no instance '$name' ($CONF_PATH)"
  is_running && die "${TAG} is running (pid $(running_pids)) - stop it first: ${TAG} stop"
  local saved="$BAKDIR/${ID}.conf.removed-$(date +%Y%m%d-%H%M%S)"
  mv "$CONF_PATH" "$saved"
  rm -f "$CONF_PATH.bak" "$PIDFILE" "$LOGFILE"
  ok "removed ${TAG}"
  printf '%s\n' "${C_D}     config kept at $saved${C_0}"
}

# ---------- browser: one isolated Chromium profile per instance ----------
# Every instance opens in its own --user-data-dir, so cookies, login session,
# local storage and cache are never shared - not with your normal Chrome, not
# with any other instance. Profiles live in ~/.odoo-cli/browser-profiles/ and
# are never cleared or overwritten by "open".
PROFILES_DIR="$ODOO_CLI_HOME/browser-profiles"

# Path of a Chromium-family .app: the one asked for (-b / $ODOO_BROWSER:
# chrome|chromium|brave|edge), or the first installed. Arc/Safari/Firefox can't run a separate --user-data-dir.
pick_browser() {
  local want="${1:-${ODOO_BROWSER:-}}" names=() n d
  case "$want" in
    '')        names=("Chromium" "Google Chrome" "Brave Browser" "Microsoft Edge") ;;
    chrome)    names=("Google Chrome") ;;
    chromium)  names=("Chromium") ;;
    brave)     names=("Brave Browser") ;;
    edge)      names=("Microsoft Edge") ;;
    # Only browsers known to honour --user-data-dir. (Don't search by the
    # raw word: macOS paths ignore case, so "arc" would find Arc.app.)
    *)         die "unsupported browser '$want' - use chrome, chromium, brave or edge
       (Arc, Safari and Firefox can't open a separate profile per instance)" ;;
  esac
  for n in "${names[@]}"; do
    for d in /Applications "$HOME/Applications"; do
      [ -d "$d/$n.app" ] && { printf '%s' "$d/$n.app"; return 0; }
    done
  done
  return 1
}

cmd_open() {
  local acct="" start=0 browser="" dry=0 path=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --as|-a)       [ -n "${2:-}" ] || die "$1 needs a name"; acct="$2"; shift 2 ;;
      -s|--start)    start=1; shift ;;
      -b|--browser)  [ -n "${2:-}" ] || die "$1 needs a value (chrome|chromium|brave|edge)"; browser="$2"; shift 2 ;;
      -n|--dry-run)  dry=1; shift ;;
      /*)            path="$1"; shift ;;
      *)             die "unknown option: $1
       usage: ${TAG} open [/path] [--as <account>] [-s] [-b chrome|chromium|brave|edge]" ;;
    esac
  done
  if [ -n "$acct" ]; then
    case "$acct" in *[!A-Za-z0-9_-]*) die "--as name: letters, digits, - and _ only" ;; esac
  fi

  local port; port=$(conf_port); port="${port//[[:space:]]/}"
  [ -n "$port" ] || die "${TAG} has no http_port in $CONF_PATH"

  if ! is_running; then
    if [ "$start" = 1 ] && [ "$dry" = 0 ]; then
      cmd_start || exit 1
    elif [ "$dry" = 0 ]; then
      die "${TAG} is not running - start it first: ${TAG} start   (or: ${TAG} open -s)"
    fi
  fi
  # Server up but port not open yet (loading modules): wait a little.
  if [ "$dry" = 0 ] && [ -z "$(port_owner)" ]; then
    info "waiting for port $port ..."
    local i; for i in $(seq 1 60); do [ -n "$(port_owner)" ] && break; sleep 1; done
    [ -n "$(port_owner)" ] || warn "port $port still not open - opening anyway (${TAG} log to see why)"
  fi

  local db; db=$(conf_get db_name); db="${db//[[:space:]]/}"
  local url="http://localhost:${port}${path:-/web/login}"
  if [ -z "$path" ] && [ -n "$db" ] && [ "$db" != False ]; then url="$url?db=$db"; fi

  local pid_name="${ID}${acct:++$acct}"          # odoo19@vimpex  /  odoo19@vimpex+admin
  local label="${TAG}${acct:+ ($acct)}"
  local profile="$PROFILES_DIR/$pid_name"
  local app; app=$(pick_browser "$browser") || die "no Chromium-based browser found${browser:+ for '$browser'}.
       install one:  brew install --cask chromium     (or Google Chrome / Brave / Edge)"

  local -a args=(--user-data-dir="$profile" --no-first-run --no-default-browser-check
                 --window-name="$label" "$url")
  if [ "$dry" = 1 ]; then
    printf 'open -na %q --args' "$app"; printf ' %q' "${args[@]}"; printf '\n'
    return 0
  fi

  if [ ! -d "$profile" ]; then
    # First use only: name the profile so the window/avatar says which instance it is.
    mkdir -p "$profile/Default"
    printf '{"profile":{"name":"%s"},"browser":{"has_seen_welcome_page":true}}\n' "$label" \
      > "$profile/Default/Preferences"
    info "new browser profile for ${label}"
  fi

  # -n is essential: without it macOS hands the URL to your already-running
  # normal Chrome and the --user-data-dir is ignored.
  open -na "$app" --args "${args[@]}" || die "could not launch ${app##*/}"
  ok "opened ${C_B}$url${C_0}  in ${app##*/}"
  printf '%s\n' "${C_D}     profile $profile  (own cookies, login, cache)${C_0}"
  printf '%s\n' "${C_D}     close it: ${TAG} close${acct:+ --as $acct}${C_0}"
}

cmd_close() {
  local acct=""
  case "${1:-}" in --as|-a) acct="${2:-}"; [ -n "$acct" ] || die "--as needs a name" ;; esac
  exec "$ODOO_CLI_HOME/bin/odoo-browser" close "${ID}${acct:++$acct}"
}

cmd_info() {
  printf '%s\n' "${C_B}${TAG} paths${C_0}"
  printf '  %-14s %s\n' "root"          "${ROOT:-<unset>}"
  printf '  %-14s %s\n' "bin"           "$BIN_PATH"
  printf '  %-14s %s\n' "conf"          "$CONF_PATH"
  printf '  %-14s %s\n' "python"        "${PYTHON:-<unset>}"
  printf '  %-14s %s\n' "core addons"   "$CORE_ADDONS"
  printf '  %-14s %s\n' "custom addons" "$CUSTOM_ADDONS"
  printf '  %-14s %s\n' "log"           "$(effective_log)"
  printf '  %-14s %s\n' "registry"      "$REGISTRY"
}

cmd_shell() {
  require_install; require_python
  cd "$ROOT" || die "cannot cd to $ROOT"
  exec "$PYTHON" "$BIN_PATH" shell -c "$CONF_PATH" "$@"
}

usage() {
  cat <<USAGE
${C_B}${TAG}${C_0} - manage the local Odoo ${VER} server

${C_B}Several projects of the same version at once (instances)${C_0}
  ${C_B}odoo${VER} new <name>${C_0} [-a <addons>] [-d <db>] [-p <port>] [--pg 17|18] [--from <inst>]
                              create odoo.<name>.conf (port auto: +100 per instance)
  ${C_B}odoo${VER} instances${C_0}           list all instances, ports, dbs, running or not
  ${C_B}odoo${VER} @<name> <command>${C_0}   any command below, on that instance
                              e.g. odoo${VER} @yigtl start | log | update mymod
  ${C_B}odoo${VER} rm <name>${C_0}           delete an instance (config is kept in backups)
  plain ${C_B}odoo${VER} <command>${C_0} = the default instance (odoo.conf), as before

  ${C_B}${TAG} start${C_0} [args]        start the server in the background
  ${C_B}${TAG} stop${C_0}                stop it
  ${C_B}${TAG} restart${C_0} [args]      stop then start (use this to reload code)
  ${C_B}${TAG} status${C_0}              is it up? on which port, which db, which addons
  ${C_B}${TAG} log${C_0} [N]             tail -f the log (last N lines, default 100)
  ${C_B}${TAG} log path${C_0}            print the log file path
  ${C_B}${TAG} conf${C_0}                open the config (vim by default)
  ${C_B}${TAG} conf vim${C_0} | ${C_B}nano${C_0}      open it with that editor
  ${C_B}${TAG} conf -d <db>${C_0}        set db_name in the config
  ${C_B}${TAG} conf <key>=<val>${C_0}    set any config key
  ${C_B}${TAG} conf get <key>${C_0}      read one key
  ${C_B}${TAG} conf unset <key>${C_0}    comment a key out
  ${C_B}${TAG} conf show${C_0} / ${C_B}path${C_0}      print the config / its path
  ${C_B}${TAG} db${C_0} [<name>]         show or set the database
  ${C_B}${TAG} pg${C_0} [17|18] [-R]      show / switch PostgreSQL version (port + pg_path)
  ${C_B}${TAG} update <mods>${C_0}       restart with -u <mods>
  ${C_B}${TAG} install <mods>${C_0}      restart with -i <mods>
  ${C_B}${TAG} run <a>[,<b>]${C_0} [args] rewrite addons_path to those folders, then restart
  ${C_B}${TAG} run <a> -n${C_0}         ...but only rewrite, do not restart
  ${C_B}${TAG} addons${C_0}              list the folders 'run' can take
  ${C_B}${TAG} open${C_0} [/path]       open in its OWN browser profile (own cookies/login/cache)
  ${C_B}${TAG} open --as <who>${C_0}     another isolated profile, e.g. a second user
  ${C_B}${TAG} open -s${C_0}             start the server first if needed
  ${C_B}${TAG} close${C_0} [--as <who>]   close that browser window/profile
  ${C_B}${TAG} shell${C_0} [args]        odoo interactive shell
  ${C_B}${TAG} term${C_0} [--cd|--psql]  new iTerm window: odoo shell (--cd: zsh in the project, --psql: psql)
  ${C_B}${TAG} psql${C_0} [args]         psql on this instance's database (right PG port/user)
  ${C_B}${TAG} src${C_0}                 open the Odoo server source in Zed
  ${C_B}${TAG} info${C_0}                show every path this command uses

The word "service" is optional: '${TAG} service start' == '${TAG} start'.
Config flags: -d/--db  --db-host --db-port --db-user --db-password
              -p/--port  --workers  <key>=<value>   -R (restart after)

Anything after a command is passed straight through to odoo, e.g.
  ${TAG} run vm -d mydb -u vm --dev=xml
  ${TAG} update 7c_sale_ext --stop
  ${TAG} restart --dev=xml,qweb

USAGE
}

# "service" is an optional noun: odoo19 service start == odoo19 start
CMD="${1:-}"; shift || true
[ "$CMD" = "service" ] && { CMD="${1:-}"; shift || true; }

# `odoo19 @x` alone = status of x.  Any other command needs x to exist.
[ -n "$INST" ] && [ -z "$CMD" ] && CMD=status
if [ -n "$INST" ] && [ ! -f "$CONF_PATH" ]; then
  case "$CMD" in
    new|create|help|-h|--help) : ;;
    *) die "no instance '@$INST' for odoo${VER}  ($CONF_PATH)
       create it:  odoo${VER} new $INST -a <addons> -d <db>
       existing:   odoo${VER} instances" ;;
  esac
fi

case "$CMD" in
  new|create)        cmd_new "$@" ;;
  instances|ls)      cmd_instances ;;
  _running)          cmd__running ;;
  _all)              cmd__all ;;
  _nextport)         cmd__nextport ;;
  src|source)        cmd_src ;;
  term|terminal)     cmd_term "$@" ;;
  psql|sql)          cmd_psql "$@" ;;
  rm|remove|delete)  cmd_rm "$@" ;;
  start)             cmd_start "$@" ;;
  stop)              cmd_stop ;;
  restart|reload)    cmd_restart "$@" ;;
  status|ps)         cmd_status ;;
  log|logs)          cmd_log "$@" ;;
  conf|config)       cmd_conf "$@" ;;
  run)               cmd_run "$@" ;;
  addons|list)       cmd_addons ;;
  update|upgrade)    cmd_update "$@" ;;
  install)           cmd_install "$@" ;;
  db|database)       cmd_db "$@" ;;
  pg|postgres)       cmd_pg "$@" ;;
  shell)             cmd_shell "$@" ;;
  open|browse)       cmd_open "$@" ;;
  close)             cmd_close "$@" ;;
  zed|edit)          cmd_zed ;;
  repo)              cmd_repo ;;
  info|which)        cmd_info ;;
  ''|help|-h|--help) usage ;;
  *)                 printf '%s\n' "${C_R}ERROR${C_0} unknown command: $CMD" >&2; usage >&2; exit 1 ;;
esac
