#!/bin/bash
# Rebuild static/app.css after changing index.html / static/app.js classes.
# Needs: npm i -D tailwindcss@3 @tailwindcss/forms  (in $TW_DIR)
set -e
cd "$(dirname "$0")"
cp index.html ../index.html
TW_DIR="${TW_DIR:-$HOME/.odoo-cli/odooweb/src/tw}"
NODE_PATH="$TW_DIR/node_modules" "$TW_DIR/node_modules/.bin/tailwindcss" -c tailwind.config.js -i input.css -o ../static/app.css --minify
