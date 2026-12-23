#!/bin/bash
# install.sh - set up the Odoo dev kit on a new Mac (Apple Silicon) or Linux.
#
#   ./install.sh                 install the tools + configs (safe to run again)
#   ./install.sh --venvs         ...and rebuild each Odoo venv from manifest/pip-freeze
#   ./install.sh --repos         ...and git clone the addons repos from manifest/repos.txt
#   ./install.sh --all           both
#   ./install.sh --ws <dir>      workspace folder (default ~/coding_space/odoo_workspace)
#   ./install.sh --no-app        do not build the Mac app
#
# Before: install the system programs (see USER-MANUAL.md, step 1) and put the
# Odoo server source folders into the workspace (manifest/servers.txt lists them).
# Nothing of yours is deleted: an existing ~/.odoo-cli is moved aside first,
# and an existing odoo*.conf is kept (the kit's copy is saved next to it).

set -uo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
WS="$HOME/coding_space/odoo_workspace"; VENVS=0; REPOS=0; APP=1
while [ $# -gt 0 ]; do
  case "$1" in
    --ws) WS="${2:?}"; shift 2 ;;
    --venvs) VENVS=1; shift ;;
    --repos) REPOS=1; shift ;;
    --all) VENVS=1; REPOS=1; shift ;;
    --no-app) APP=0; shift ;;
    -h|--help) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done
WS="${WS%/}"
OS=$(uname -s)
G=$'\033[32m'; Y=$'\033[33m'; B=$'\033[36m'; R=$'\033[31m'; Z=$'\033[0m'
say()  { printf '%s\n' "${B}==>${Z} $*"; }
ok()   { printf '%s\n' "${G}OK${Z}  $*"; }
warn() { printf '%s\n' "${Y}WARN${Z} $*"; }
TODO=()

. "$KIT/manifest/kit.env"
say "installing the Odoo dev kit made on $MADE_ON ($MADE_AT)"
say "workspace: $WS"
mkdir -p "$WS"

# 0. prerequisites -------------------------------------------------------
need() { command -v "$1" >/dev/null 2>&1 || { warn "missing: $1 - $2"; TODO+=("install $1 ($2)"); }; }
need git    "needed for the addons repos"
need rsync  "needed to copy the tools"
need python3 "runs the Instances dashboard"
need perl   "used to rewrite paths"
if [ "$OS" = Darwin ]; then
  need brew  "https://brew.sh"
  for v in $(cut -d'|' -f1 "$KIT/tools/pg-cli/versions.conf" | grep -E '^[0-9]+$'); do
    [ -x "/opt/homebrew/opt/postgresql@$v/bin/postgres" ] || { warn "missing: PostgreSQL $v - brew install postgresql@$v"; TODO+=("brew install postgresql@$v"); }
  done
else
  for v in $(cut -d'|' -f1 "$KIT/tools/pg-cli/versions.conf" | grep -E '^[0-9]+$'); do
    [ -x "/usr/lib/postgresql/$v/bin/postgres" ] || { warn "missing: PostgreSQL $v - see USER-MANUAL.md (apt.postgresql.org)"; TODO+=("install PostgreSQL $v"); }
  done
fi
[ -d "$HOME/.pyenv" ] || { warn "missing: pyenv (Python versions for the venvs)"; TODO+=("install pyenv"); }

# rewrite old paths -> new paths in the given files (text only)
rewrite() {
  local f
  for f in "$@"; do
    [ -f "$f" ] && grep -Iq . "$f" 2>/dev/null || continue
    OLD_WS="$OLD_WS" NEW_WS="$WS" OLD_HOME="$OLD_HOME" NEW_HOME="$HOME" OS="$OS" perl -pi -e '
      s/\Q$ENV{OLD_WS}\E/$ENV{NEW_WS}/g;
      s/\Q$ENV{OLD_HOME}\E/$ENV{NEW_HOME}/g;
      if ($ENV{OS} eq "Linux") { s#/opt/homebrew/opt/postgresql\@(\d+)/bin#/usr/lib/postgresql/$1/bin#g; }
    ' "$f"
  done
}

# 1. tools ----------------------------------------------------------------
TS=$(date +%Y%m%d-%H%M%S)
for pair in "odoo-cli:.odoo-cli" "pg-cli:.pg-cli"; do
  src="${pair%%:*}"; dst="$HOME/${pair#*:}"
  if [ -d "$dst" ]; then
    # keep runtime folders (logs, browser logins) of an existing install
    mv "$dst" "$dst.before-kit-$TS"; say "existing $dst moved to $dst.before-kit-$TS"
    mkdir -p "$dst"
    for keep in run browser-profiles backups; do
      [ -d "$dst.before-kit-$TS/$keep" ] && cp -R "$dst.before-kit-$TS/$keep" "$dst/"
    done
  fi
  mkdir -p "$dst"; rsync -a "$KIT/tools/$src/" "$dst/"
done
[ -f "$HOME/.odoo_nav.zsh" ] && cp "$HOME/.odoo_nav.zsh" "$HOME/.odoo_nav.zsh.before-kit-$TS"
cp "$KIT/tools/odoo_nav.zsh" "$HOME/.odoo_nav.zsh"
mkdir -p "$HOME/.odoo-cli/run" "$HOME/.odoo-cli/backups"
rewrite $(grep -rIl . "$HOME/.odoo-cli" --exclude-dir=node_modules --exclude-dir=run --exclude-dir=browser-profiles --exclude-dir=backups 2>/dev/null) \
        $(grep -rIl . "$HOME/.pg-cli" 2>/dev/null) "$HOME/.odoo_nav.zsh"
chmod +x "$HOME"/.odoo-cli/bin/* "$HOME"/.odoo-cli/*.sh "$HOME"/.pg-cli/*.sh "$HOME"/.pg-cli/bin/* 2>/dev/null
ok "tools installed in ~/.odoo-cli and ~/.pg-cli"

# 2. shell setup (zsh, and bash on Linux) ---------------------------------
block='# >>> odoo dev kit >>>
export ODOO_WS="'"$WS"'"
export PATH="$HOME/.odoo-cli/bin:$HOME/.pg-cli/bin:$PATH"
[ -n "$ZSH_VERSION" ] && [ -f ~/.odoo_nav.zsh ] && source ~/.odoo_nav.zsh
# <<< odoo dev kit <<<'
for rc in "$HOME/.zshrc" $([ "$OS" = Linux ] && echo "$HOME/.bashrc"); do
  touch "$rc"
  if grep -q '>>> odoo dev kit >>>' "$rc"; then ok "$(basename "$rc") already set up"
  elif grep -q 'odoo_nav.zsh' "$rc" && grep -q '.odoo-cli/bin' "$rc"; then ok "$(basename "$rc") already loads the tools"
  else printf '\n%s\n' "$block" >> "$rc"; ok "added the tools to $(basename "$rc")"; fi
done

# 3. instance configs ------------------------------------------------------
missing_src=()
while IFS= read -r -d '' f; do
  rel="${f#"$KIT/configs/"}"; dest="$WS/$rel"; dir=$(dirname "$dest")
  if [ ! -d "$dir" ]; then
    missing_src+=("$(dirname "$rel")"); continue
  fi
  if [ -f "$dest" ] && ! cmp -s "$f" "$dest"; then
    cp "$f" "$dest.from-kit"; rewrite "$dest.from-kit"; warn "kept your $rel (kit copy: $rel.from-kit)"
  else
    cp "$f" "$dest"; rewrite "$dest"
  fi
done < <(find "$KIT/configs" -name '*.conf' -print0)
if [ ${#missing_src[@]} -gt 0 ]; then
  warn "these Odoo server folders are not in the workspace yet, so their configs wait in the kit:"
  printf '%s\n' "${missing_src[@]}" | sort -u | sed "s#^#       $WS/#"
  TODO+=("put the Odoo server source into those folders, then run ./install.sh again")
else ok "instance configs restored"; fi

# make the custom_addons folders the registry expects
while IFS='|' read -r v root bin conf py core custom; do
  case "$v" in ''|\#*|*[!0-9]*) continue ;; esac
  [ -d "$root" ] && mkdir -p "$custom"
done < "$HOME/.odoo-cli/versions.conf"

# 4. venvs (optional) -----------------------------------------------------
if [ "$VENVS" = 1 ]; then
  while IFS='|' read -r v root bin conf py core custom; do
    case "$v" in ''|\#*|*[!0-9]*) continue ;; esac
    [ -d "$root" ] || continue
    if [ -x "$py" ]; then ok "odoo$v venv exists"; continue; fi
    pv=$(grep -E "^$v\|" "$KIT/manifest/servers.txt" | cut -d'|' -f3); mm="${pv%.*}"
    base=$(ls -d "$HOME/.pyenv/versions/$mm".* 2>/dev/null | sort -V | tail -1)
    if [ -z "$base" ]; then warn "odoo$v needs Python $pv: pyenv install $pv"; TODO+=("pyenv install $pv, then ./install.sh --venvs"); continue; fi
    venv="$(dirname "$(dirname "$py")")"
    say "odoo$v: creating $venv with Python $(basename "$base")"
    "$base/bin/python" -m venv "$venv" || { warn "venv failed for odoo$v"; continue; }
    "$py" -m pip install -q --upgrade pip wheel setuptools
    req="$KIT/manifest/pip-freeze/odoo$v.txt"; [ -s "$req" ] || req="$root/requirements.txt"
    pgb=$( [ "$OS" = Darwin ] && echo /opt/homebrew/opt/postgresql@17/bin || echo /usr/lib/postgresql/17/bin )
    PATH="$pgb:$PATH" "$py" -m pip install -r "$req" || { warn "some packages failed for odoo$v - see above"; TODO+=("fix pip errors of odoo$v"); }
  done < "$HOME/.odoo-cli/versions.conf"
fi

# 5. addons repos (optional) ------------------------------------------------
if [ "$REPOS" = 1 ]; then
  while IFS='|' read -r v name url br c; do
    case "$v" in ''|\#*) continue ;; esac
    custom=$(grep -E "^$v\|" "$HOME/.odoo-cli/versions.conf" | cut -d'|' -f7)
    [ -n "$custom" ] && [ -n "$url" ] || continue
    [ -d "$custom" ] || mkdir -p "$custom"
    if [ -d "$custom/$name" ]; then ok "odoo$v $name already there"; continue; fi
    say "cloning $name ($br) for odoo$v"
    git clone -q --branch "$br" "$url" "$custom/$name" 2>/dev/null || git clone -q "$url" "$custom/$name" \
      || { warn "clone failed: $url (check your git login)"; TODO+=("clone $url"); }
  done < "$KIT/manifest/repos.txt"
fi

# 6. the Instances app ------------------------------------------------------
if [ "$APP" = 0 ]; then :
elif [ "$OS" = Darwin ]; then
  if command -v swiftc >/dev/null; then
    bash "$HOME/.odoo-cli/odooweb/app/build.sh" >/dev/null 2>&1 && ok "Instances app built in ~/Applications" \
      || { warn "app build failed - run: ~/.odoo-cli/odooweb/app/build.sh"; TODO+=("build the app"); }
  else
    warn "swiftc missing - xcode-select --install, then ~/.odoo-cli/odooweb/app/build.sh"; TODO+=("xcode-select --install && ~/.odoo-cli/odooweb/app/build.sh")
  fi
else
  ok "Linux: the dashboard runs in your browser - type: instances"
fi

# 7. databases in the kit -----------------------------------------------------
if ls "$KIT"/databases/*.dump >/dev/null 2>&1; then
  say "database dumps in the kit - restore each one with:"
  for d in "$KIT"/databases/*.dump; do
    n=$(basename "$d" .dump); db="${n%.pg*}"; pv="${n##*.pg}"
    port=$(grep -E "^$pv\|" "$HOME/.pg-cli/versions.conf" | cut -d'|' -f2)
    printf '       createdb -p %s %s && pg_restore -p %s -d %s --no-owner "%s"\n' "$port" "$db" "$port" "$db" "$d"
  done
fi

echo
ok "done - open a NEW terminal, then try:  odoo-help   odoo-ps   instances"
if [ ${#TODO[@]} -gt 0 ]; then
  printf '%s\n' "${Y}still to do:${Z}"; printf '   - %s\n' "${TODO[@]}"
fi
