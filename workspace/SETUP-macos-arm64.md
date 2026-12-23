# Odoo 8 / 12 venvs on macOS arm64

Both follow the existing `.venvNN` convention (same as odoo15/odoo18).

| | Odoo 8 | Odoo 12 |
|---|---|---|
| venv | `odoo8/.venv8` | `odoo12/.venv12` |
| Python | 2.7.18 (pyenv) | 3.9.20 (pyenv) |
| entrypoint | `odoo-server/openerp-server` | `odoo-12.0+e.20190514/odoo-bin` |
| pins | `requirements-macos-arm64.txt` | same name |
| exact lock | `requirements-lock-macos-arm64.txt` | same name |

The upstream `requirements.txt` files are untouched; their 2014/2019 pins have no
arm64 wheels and no longer compile. The `-macos-arm64` files are the relaxed
equivalents actually installed here.

## Rebuilding

Both builds need Homebrew headers that aren't on the default search path:

```sh
export SDK="$(xcrun --show-sdk-path)"
export PATH="/opt/homebrew/opt/postgresql@17/bin:$PATH"          # pg_config, for psycopg2
export CFLAGS="-Wno-incompatible-function-pointer-types -Wno-int-conversion -Wno-implicit-function-declaration \
  -I/opt/homebrew/opt/libxml2/include -I/opt/homebrew/opt/libxslt/include \
  -I/opt/homebrew/opt/openldap/include -I/opt/homebrew/opt/openssl@3/include"
export LDFLAGS="-L/opt/homebrew/opt/libxml2/lib -L/opt/homebrew/opt/libxslt/lib \
  -L/opt/homebrew/opt/openldap/lib -L/opt/homebrew/opt/openssl@3/lib"
# Pillow 6 reads these two rather than CFLAGS/LDFLAGS:
export CPATH="/opt/homebrew/opt/zlib/include:/opt/homebrew/opt/jpeg-turbo/include:/opt/homebrew/opt/freetype/include/freetype2:/opt/homebrew/include:$SDK/usr/include"
export LIBRARY_PATH="/opt/homebrew/opt/zlib/lib:/opt/homebrew/opt/jpeg-turbo/lib:/opt/homebrew/opt/freetype/lib:/opt/homebrew/lib:$SDK/usr/lib"
```

`-Wno-incompatible-function-pointer-types` is required because lxml 4.9 predates
libxml2 2.14's `const xmlError` signature change. The mismatch is const-only and
ABI-safe; without the flag current clang rejects it as an error.

## One host-level fix was needed

pyenv's Python 2.7.18 was built against `MacOSX26.4.sdk`, which a later Xcode
removed, so every C extension failed with `'stdio.h' file not found`. The stale
`-isysroot` was repointed at the stable `MacOSX.sdk` symlink in:

- `~/.pyenv/versions/2.7.18/lib/python2.7/config/Makefile`
- `~/.pyenv/versions/2.7.18/lib/python2.7/_sysconfigdata.py`

Both have `.bak-20260922` copies alongside. Rebuilding 2.7.18 via pyenv would
undo this and reintroduce the failure.

## Notes

- Odoo 8 keeps upstream's `Werkzeug==0.9.6`; it breaks on werkzeug >= 0.15.
- Odoo 12 pins `setuptools==80.9.0`; 81+ drops `pkg_resources`, which
  `odoo/modules/module.py` imports unconditionally.
- Dropped from Odoo 8: `gdata` (py2-only, lazily imported by google_docs only).
  Dropped from Odoo 12: `suds-jurko` (uses 2to3, uninstallable on modern
  setuptools; only the legacy edi addons import it).
- Neither venv has been pointed at a database yet — `odoo8.conf` / `odoo.conf`
  in each tree still hold whatever they held before.
