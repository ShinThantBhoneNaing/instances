#!/bin/bash
# Recreate postgresNN / psqlNN / pg_dumpNN ... for every version in versions.conf.
set -euo pipefail
H="${PG_CLI_HOME:-$HOME/.pg-cli}"
rm -f "$H"/bin/*
while IFS='|' read -r ver port; do
  case "$ver" in ''|\#*) continue ;; esac
  printf '#!/bin/bash\nexec "%s/pg-cli.sh" "%s" "$@"\n' "$H" "$ver" > "$H/bin/postgres$ver"
  for t in psql pg_dump pg_restore createdb dropdb pg_isready; do
    printf '#!/bin/bash\nexec "%s/pg-cli.sh" "%s" tool %s "$@"\n' "$H" "$ver" "$t" > "$H/bin/$t$ver"
  done
  chmod +x "$H"/bin/*"$ver"
  echo "  postgres$ver  psql$ver  pg_dump$ver  pg_restore$ver  createdb$ver  dropdb$ver  (port $port)"
done < "$H/versions.conf"
