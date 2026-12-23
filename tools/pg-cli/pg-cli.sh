#!/bin/bash
# pg-cli.sh - run several Homebrew PostgreSQL versions side by side.
# Invoked as: pg-cli.sh <VER> <command> [args...]   (the postgresNN wrappers supply <VER>)
#             pg-cli.sh <VER> tool <pg tool> [args...]  (the psqlNN / pg_dumpNN ... wrappers)
set -uo pipefail

HOME_DIR="${PG_CLI_HOME:-$HOME/.pg-cli}"
VER="${1:-}"; shift || true
ROW=$(grep -E "^${VER}\|" "$HOME_DIR/versions.conf" 2>/dev/null | head -1)
[ -n "$ROW" ] || { echo "postgres${VER} is not configured in $HOME_DIR/versions.conf" >&2; exit 1; }
PORT="${ROW#*|}"

BIN="/opt/homebrew/opt/postgresql@${VER}/bin"
DATA="/opt/homebrew/var/postgresql@${VER}"
LOG="/opt/homebrew/var/log/postgresql@${VER}.log"
SVC="postgresql@${VER}"
export PGPORT="$PORT" PGHOST="${PGHOST:-localhost}"

[ -x "$BIN/postgres" ] || { echo "postgresql@${VER} is not installed: brew install $SVC" >&2; exit 1; }

usage() {
  cat <<USAGE
postgres${VER} - PostgreSQL ${VER} on port ${PORT}

  postgres${VER}                  open psql (same as psql${VER})
  postgres${VER} start|stop|restart   control the brew service
  postgres${VER} status           running? port, data dir, version
  postgres${VER} log [N]          tail -f the server log
  postgres${VER} conf             edit postgresql.conf
  postgres${VER} dbs              list databases
  postgres${VER} info             paths used

  psql${VER} pg_dump${VER} pg_restore${VER} createdb${VER} dropdb${VER}
                              those tools from ${VER}, already pointed at port ${PORT}
USAGE
}

CMD="${1:-psql}"; shift || true
case "$CMD" in
  tool)            T="${1:?tool name}"; shift
                   [ "$T" = psql ] && export PGDATABASE="${PGDATABASE:-postgres}"
                   exec "$BIN/$T" "$@" ;;
  psql)            exec "$BIN/psql" -d "${PGDATABASE:-postgres}" "$@" ;;
  start|stop|restart) brew services "$CMD" "$SVC" ;;
  status)
    echo "postgres${VER}"
    echo "  port      $PORT"
    echo "  data      $DATA"
    echo "  bin       $BIN"
    if "$BIN/pg_isready" -q; then
      echo "  state     running"
      echo "  version   $("$BIN/psql" -d postgres -Atc 'show server_version')"
    else
      echo "  state     stopped   (postgres${VER} start)"
    fi ;;
  log|logs)        tail -n "${1:-100}" -f "$LOG" ;;
  conf|config)     ${EDITOR:-vim} "$DATA/postgresql.conf" ;;
  dbs|list)        exec "$BIN/psql" -d postgres -c '\l' ;;
  info)            printf '  %-6s %s\n' port "$PORT" bin "$BIN" data "$DATA" log "$LOG" ;;
  help|-h|--help)  usage ;;
  *)               echo "unknown command: $CMD" >&2; usage >&2; exit 1 ;;
esac
