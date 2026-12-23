# ---------------------------------------------------------------------------
# Odoo workspace navigation
# Gives you:  odoo18        -> source root   (…/odoo-18.0+e.2026…)
#             odoo18custom  -> custom addons (…/odoo/custom_addons)
#             odoo18custom mymodule  -> straight into that addon
#             odoos         -> list every version + where it points
# Works the same for every odooNN folder in $ODOO_WS (auto-detected).
# ---------------------------------------------------------------------------

export ODOO_WS="${ODOO_WS:-$HOME/coding_space/odoo_workspace}"

# Source root for a version: the subfolder holding odoo-bin / odoo.py,
# falling back to the version folder itself (e.g. odoo13 has no server source).
_odoo_root() {
  local v=$1 d
  for d in $ODOO_WS/odoo$v/*(/N); do
    if [[ -e $d/odoo-bin || -e $d/odoo-bin.py || -e $d/odoo.py || -e $d/openerp-server ]]; then
      print -r -- "$d"
      return 0
    fi
  done
  [[ -d $ODOO_WS/odoo$v ]] && { print -r -- "$ODOO_WS/odoo$v"; return 0; }
  return 1
}

# custom_addons for a version, wherever it happens to live.
_odoo_custom() {
  local v=$1 root c
  root=$(_odoo_root $v) || return 1
  for c in "$root"/odoo/custom_addons "$root"/openerp/custom_addons \
           "$root"/custom_addons "$ODOO_WS/odoo$v/custom_addons"; do
    [[ -d $c ]] && { print -r -- "$c"; return 0; }
  done
  print -r -- "$root"   # no custom_addons yet -> land on the root
}

# cd helper: $1 target dir, $2 optional sub-path (addon name)
_odoo_cd() {
  local target=$1 sub=$2
  [[ -z $target ]] && { print -u2 "odoo: unknown version"; return 1; }
  [[ -n $sub ]] && target="$target/$sub"
  if [[ ! -d $target ]]; then
    print -u2 "odoo: no such directory: $target"
    return 1
  fi
  cd "$target"
}

# ---------------------------------------------------------------------------
# Service dispatch: odooNN <verb> runs ~/.odoo-cli/odoo-cli.sh for that version,
# anything else keeps the original "cd into the source root" behaviour.
# Use `odooNN cd <name>` to force navigation if a folder is named like a verb.
# ---------------------------------------------------------------------------
_odoo_cli_verbs=(start stop restart reload status ps log logs conf config pg postgres
                 run addons list update upgrade install db database
                 shell info which service help -h --help
                 new create instances ls rm remove delete open browse close zed edit repo
                 src source term terminal psql sql)

_odoo_dispatch() {
  local v=$1; shift
  local sub=${1:-}
  # `odoo19 @name <verb>` -> that instance (odoo.<name>.conf)
  if [[ $sub == @* || ( -n $sub && ${_odoo_cli_verbs[(r)$sub]} == $sub ) ]]; then
    "$HOME/.odoo-cli/odoo-cli.sh" "$v" "$@"
    return $?
  fi
  [[ $sub == cd ]] && shift
  _odoo_cd "$(_odoo_root $v)" "${1:-}"
}

# Build odooNN / odooNNcustom for every version present.
() {
  local d v
  for d in $ODOO_WS/odoo*(/N); do
    v=${${d:t}#odoo}
    [[ $v == <-> ]] || continue
    eval "odoo${v}()       { _odoo_dispatch ${v} \"\$@\"; }"
    eval "odoo${v}custom() { _odoo_cd \"\$(_odoo_custom ${v})\" \"\$1\"; }"
  done
}

# Overview of everything.
odoos() {
  local d v c
  for d in $ODOO_WS/odoo*(/N); do
    v=${${d:t}#odoo}
    [[ $v == <-> ]] || continue
    c=$(_odoo_custom $v)
    printf '%-14s %s\n' "odoo${v}custom" "${c/#$HOME/~}"
  done
}

# Completion: `odoo18custom <TAB>` lists the addons inside that version.
_odoo_addon_complete() {
  local v=${${words[1]#odoo}%custom}
  local dir
  if [[ ${words[1]} == *custom ]]; then
    dir=$(_odoo_custom $v)
  else
    dir=$(_odoo_root $v)
  fi
  if [[ ${words[1]} != *custom ]]; then
    _describe -t commands 'odoo command' _odoo_cli_verbs
  fi
  [[ -d $dir ]] && _path_files -W "$dir" -/
}
() {
  local d v
  for d in $ODOO_WS/odoo*(/N); do
    v=${${d:t}#odoo}
    [[ $v == <-> ]] || continue
    compdef _odoo_addon_complete "odoo${v}" "odoo${v}custom" 2>/dev/null
  done
}
