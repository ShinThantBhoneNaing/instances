# odoo-dev-kit

A backup of my local Odoo setup, made by `odoo-backup`. It is everything needed
to rebuild it on a new Mac or Linux machine.

**Start here:** [USER-MANUAL.md](USER-MANUAL.md), then run `./install.sh --all`.

| Folder | Holds |
|---|---|
| `tools/odoo-cli/` | the `odooNN` commands, `odoo-ps`, `odoo-version`, `odoo-backup`, the Instances app source |
| `tools/pg-cli/` | the `postgres17` / `postgres18` commands |
| `tools/odoo_nav.zsh` | zsh `cd` shortcuts (`odoo19custom` …) |
| `configs/` | every instance config (`odoo.conf`, `odoo.<project>.conf`), placed by workspace path |
| `manifest/servers.txt` | Odoo versions, their server folders and Python versions |
| `manifest/repos.txt` | addons git repos: url, branch, commit (`install.sh --repos` clones them) |
| `manifest/not-git.txt` | addons folders that are not in git: copy those by hand |
| `manifest/pip-freeze/` | the exact Python packages of each venv |
| `manifest/brew-leaves.txt`, `pyenv-versions.txt` | programs that were installed |
| `workspace/` | workspace notes (README, setup notes) |
| `databases/` | only if made with `odoo-backup --dbs …` |

Not inside: Odoo server source (download it again), virtualenvs (rebuilt),
browser logins, logs.

**Private:** the configs hold database and admin passwords.
