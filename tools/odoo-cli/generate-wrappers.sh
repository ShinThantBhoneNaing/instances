#!/bin/bash
# Recreate one wrapper command per enabled version in ~/.odoo-cli/versions.conf.
# Re-run this after adding or enabling a version in the registry.
set -euo pipefail
HOME_DIR="${ODOO_CLI_HOME:-$HOME/.odoo-cli}"
rm -f "$HOME_DIR"/bin/odoo[0-9]*
while IFS='|' read -r ver rest; do
  case "$ver" in ''|\#*) continue ;; esac
  printf '#!/bin/bash\nexec "%s/odoo-cli.sh" "%s" "$@"\n' "$HOME_DIR" "$ver" > "$HOME_DIR/bin/odoo$ver"
  chmod +x "$HOME_DIR/bin/odoo$ver"
  echo "  odoo$ver"
done < "$HOME_DIR/versions.conf"
