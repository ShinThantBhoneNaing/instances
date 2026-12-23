# Odoo Dev Kit: User Manual

This kit lets you run **many Odoo versions and many projects side by side on
one laptop**, each with its own port, database, addons and browser login. You
control them from the terminal or from a small desktop app called
**Instances**.

You need about 30–60 minutes for the first setup. Most of that time is
downloading.

---

## What you get

| Piece | What it does |
|---|---|
| `odoo19`, `odoo18`, … | one command per Odoo version: `odoo19 start`, `odoo19 stop`, `odoo19 log` … |
| instances | several projects of the same version at once: `odoo19 @apollo start` |
| `odoo-ps`, `odoo-all`, `odoo-killall` | what is running / everything / stop everything |
| `postgres17`, `postgres18` | several PostgreSQL versions side by side (5432, 5433) |
| `odoo-version` | add a new Odoo version (e.g. 21) |
| `odoo-backup` | save the whole setup into a kit folder (this one) |
| **Instances app** | a window with every instance: start/stop, logs, SQL, new instance, new version |
| `odoo19custom`, `odoo19` (alone) | `cd` shortcuts into custom addons / server source (zsh) |

Works on **macOS (Apple Silicon)**. On **Linux** everything works except the
native app window (the same dashboard opens in your browser) and `postgresNN
start/stop` (use `systemctl`).

---

## Step 1: Install the programs

### macOS

```sh
xcode-select --install                     # compilers (also builds the Instances app)
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
brew install git rsync pyenv postgresql@17 postgresql@18 wkhtmltopdf
brew services start postgresql@17          # port 5432
brew services start postgresql@18          # port 5433 - see "PostgreSQL ports" below
pyenv install 3.12  &&  pyenv install 3.11  &&  pyenv install 3.10
```

Optional: [Zed](https://zed.dev) (the code editor the app opens), iTerm2,
Google Chrome (each project gets its own isolated Chrome profile).

### Linux (Ubuntu / Debian)

```sh
sudo apt install git rsync curl build-essential libpq-dev libxml2-dev libxslt1-dev \
     libldap2-dev libsasl2-dev libjpeg-dev zlib1g-dev python3 wkhtmltopdf
# PostgreSQL 17 and 18 from apt.postgresql.org:
sudo apt install postgresql-common && sudo /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh
sudo apt install postgresql-17 postgresql-18
curl https://pyenv.run | bash               # then follow its note to add pyenv to ~/.bashrc / ~/.zshrc
pyenv install 3.12 && pyenv install 3.11 && pyenv install 3.10
```

### PostgreSQL ports and user

The kit expects **PG17 on port 5432** and **PG18 on port 5433**
(`~/.pg-cli/versions.conf`). Each instance config names its own `db_port`.
Odoo connects as the user in the configs (`db_user`, usually `odoo`). Create it
once in every PostgreSQL:

```sh
createuser -p 5432 -s odoo   &&   createuser -p 5433 -s odoo
# Linux: sudo -u postgres createuser -p 5432 -s odoo   (and -p 5433), plus your own login:
#        sudo -u postgres createuser -p 5432 -s $USER
```

---

## Step 2: Put the Odoo server source in place

All Odoo code lives in one **workspace** folder:

```
~/coding_space/odoo_workspace/
   odoo19/odoo-19.0+e.20260104/        <- the server (holds odoo-bin)
        odoo/addons/                    <- Odoo's own modules
        odoo/custom_addons/<repo>/      <- your project repos
        odoo.conf, odoo.<project>.conf  <- one config per instance
   odoo18/…   odoo17/…
```

`manifest/servers.txt` in this kit lists the exact folders. Download the same
Odoo versions (community from GitHub, enterprise from your Odoo account) and
unpack each into the folder named there. You only need the versions you
actually use.

---

## Step 3: Run the installer

```sh
cd "path/to/odoo-dev-kit"
./install.sh --all
```

- `--all` = also create each version's Python venv (`--venvs`) and git-clone
  your addons repos (`--repos`). You can also run those separately.
- `--ws <folder>` if your workspace is somewhere else.
- Safe to run again. It never deletes anything: an old `~/.odoo-cli` is moved
  aside, and your existing configs are kept.
- At the end it prints a **"still to do"** list (a missing program, a server
  folder not unpacked yet…). Fix those and run it again.

Then **open a new terminal** and check:

```sh
odoo-help        # the full command guide
odoo-all         # every version and instance it knows
instances        # open the Instances app
```

Databases: if the kit has a `databases/` folder, `install.sh` prints the
`createdb … && pg_restore …` line for each dump. Otherwise start with an empty
database: Odoo creates it on the first start.

---

## Step 4: Daily use

```sh
odoo19 start                 # start the main Odoo 19 instance
odoo19 open                  # open it in its own browser profile
odoo19 log                   # live log (Ctrl-C to leave)
odoo19 restart               # after Python changes
odoo19 update my_module      # upgrade a module and restart
odoo19 stop

odoo19 instances             # all projects of Odoo 19
odoo19 @apollo start         # the "apollo" project
odoo19 @apollo term          # its Odoo shell in a new terminal window
odoo19 @apollo psql          # psql on its database
odoo19 src                   # Odoo 19 server source in Zed
odoo-ps                      # what runs right now, all versions
odoo-killall                 # stop everything (asks first)
```

### A new project (instance)

In the terminal:

```sh
odoo19 new apollo -a apollo -d apollo_db --pg 18
#            name   addons repo  database   PostgreSQL     (port: next free one, e.g. 9119)
odoo19 @apollo start
```

Or in the app: **New instance**, fill in the form, then **Create**. The form
shows the same command at the bottom.

### A new Odoo version (e.g. 21)

1. Unpack it into `~/coding_space/odoo_workspace/odoo21/<folder>`.
2. Run `odoo-version add 21`, or in the app click **Add Odoo version**, then **Add version**.
3. Open a new terminal, then run `odoo21 start`.

---

## The Instances app

| Click | Does |
|---|---|
| instance name | its project repo in Zed |
| `:port` | menu: Odoo shell · psql · terminal for that instance |
| database name | SQL console (read-only unless you tick "Allow changes") |
| Server code | the Odoo server source in Zed |
| + Instance / New instance | create a project instance |
| Add Odoo version | register a new Odoo version |
| Start / Stop / Restart / Open / Logs | what they say |

Keys: **N** new instance · **⌘K** command palette · **Z** full screen · **/** search · **Esc** close.

On Linux, `instances` opens the same dashboard in your browser at
http://127.0.0.1:8765.

---

## Keeping your backup fresh

```sh
odoo-backup                        # refreshes the kit folder
odoo-backup --dbs apollo_db,hr_db  # also saves those databases (pg_dump)
```

Run it after you add instances, versions or repos. Then copy the kit folder to
a USB drive or cloud storage.
⚠️ The kit holds your configs, which include database passwords and the Odoo
admin password, so keep it private.

---

## Problems

| You see | Do |
|---|---|
| `command not found: odoo19` | open a new terminal, or `source ~/.zshrc` |
| `port 9019 is already in use` | `odoo-ps` shows who; `odoo19 stop` or another port |
| `database … does not exist` | normal for a new db: Odoo creates it at start, or pick another in `odoo19 db <name>` |
| `could not connect to server … 5433` | start that PostgreSQL: `postgres18 start` (Linux: `sudo systemctl start postgresql`) |
| `role "odoo" does not exist` | Step 1, "PostgreSQL ports and user" |
| pip errors in `install.sh --venvs` | install the dev libraries of Step 1, then run `./install.sh --venvs` again |
| app does not open | `instances` in a terminal prints why; log: `~/.odoo-cli/run/odooweb.log` |
| clicking a port does nothing (Mac) | System Settings → Privacy & Security → Automation → allow Instances → iTerm |

Full command reference: `odoo-help` (the workspace `README.md`).
