#!/usr/bin/env python3
"""OdooWeb - small local dashboard for the odoo-cli instances.

Serves index.html and a tiny JSON API on 127.0.0.1 only. Every start/stop/open
is delegated to the existing CLI (~/.odoo-cli/bin/odooNN ...), so the dashboard
and the terminal always agree.

  GET  /api/instances          all instances (cached, refreshed every 4 s)
                               + CPU / RAM history and db size of running ones
  GET  /api/log?ver=19&inst=x  last lines of an instance log
  POST /api/action             {"ver":"19","inst":"7c","action":"start"}
  POST /api/sql                {"ver":"19","inst":"7c","sql":"...","write":false}
  POST /api/killall            stop every running Odoo server
  GET  /api/options?ver=19     what the "New instance" form can pick from
  POST /api/instance/new       {"ver","name","addons":[..],"db","port","pg"}
  GET  /api/newversions        server folders found by odoo-version + pythons
  POST /api/version/add        {"ver","src","python","pg","port"} -> background job
  GET  /api/job?id=..          output of a background job
"""
import json
import os
import re
import subprocess
import sys
import threading
import time
from collections import deque
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HOME = os.path.expanduser("~")
CLI_HOME = os.environ.get("ODOO_CLI_HOME", os.path.join(HOME, ".odoo-cli"))
BIN = os.path.join(CLI_HOME, "bin")
HERE = os.path.dirname(os.path.abspath(__file__))
PORT = int(os.environ.get("ODOOWEB_PORT", "8765"))
REFRESH = 4          # seconds between samples
HISTORY = 90         # samples kept per instance (= 6 minutes)
DBSIZE_EVERY = 30    # seconds between db size checks

ENV = dict(os.environ)
ENV["PATH"] = ":".join([
    BIN, os.path.join(HOME, ".pg-cli", "bin"), "/opt/homebrew/bin",
    "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
])

NAME_RE = re.compile(r"^[A-Za-z0-9_-]{1,40}$")
ACTIONS = {"start", "stop", "restart", "open", "close", "zed", "src", "term", "termcd", "termsql"}
ACTION_ARGS = {"termcd": ["term", "--cd"], "termsql": ["term", "--psql"]}     # action -> CLI words, when they differ
DB_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]{0,62}$")
ADDON_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9_.-]*(/[A-Za-z0-9][A-Za-z0-9_.-]*)?$")
PG_REG = os.path.join(HOME, ".pg-cli", "versions.conf")
ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
ODOO_PROC_RE = re.compile(r"odoo-bin|openerp-server|odoo\.py")


def versions():
    out = []
    for f in os.listdir(BIN):
        m = re.fullmatch(r"odoo(\d+)", f)
        if m and os.access(os.path.join(BIN, f), os.X_OK):
            out.append(m.group(1))
    return sorted(out, key=int)


def run(args, timeout=120, stdin_data=None):
    p = subprocess.run(args, env=ENV, input=stdin_data,
                       stdin=None if stdin_data is not None else subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=timeout,
                       start_new_session=True)
    return p.returncode, ANSI_RE.sub("", p.stdout + p.stderr)


def cli(ver, inst, *rest, timeout=120):
    args = [os.path.join(BIN, "odoo" + ver)]
    if inst and inst != "default":
        args.append("@" + inst)
    args.extend(rest)
    return run(args, timeout=timeout)


def pg_label(port):
    return {"5432": "PG17", "5433": "PG18"}.get(port, "pg:" + port)


def pg_bin(port, name):
    ver = {"5432": "17", "5433": "18"}.get(port, "18")
    return "/opt/homebrew/opt/postgresql@%s/bin/%s" % (ver, name)


# A Python that has psycopg2 (the newest Odoo venv), used for the SQL console.
def find_sql_python():
    reg = os.path.join(CLI_HOME, "versions.conf")
    cands = []
    try:
        for line in open(reg):
            line = line.strip()
            if not line or line.startswith("#"):
                continue
            f = line.split("|")
            if len(f) >= 5 and f[0].isdigit() and f[4]:
                cands.append((int(f[0]), f[4]))
    except OSError:
        pass
    for _v, py in sorted(cands, reverse=True):
        if os.access(py, os.X_OK):
            rc, _ = run([py, "-c", "import psycopg2"], timeout=20)
            if rc == 0:
                return py
    return None


SQL_PY = None


# ---------------------------------------------------------------- sampling
LOCK = threading.Lock()
CACHE = {"versions": [], "instances": [], "strays": [], "ts": 0}
HIST = {}            # "ver|inst" -> deque of [t, cpu%, rss MB]
DBSIZE = {}          # "port|db" -> {"bytes":..,"conns":..,"t":..}
WAKE = threading.Event()
TOTAL = deque(maxlen=86400 // REFRESH + 10)   # [t, cpu total, ram total MB]
HOST = __import__("socket").gethostname().split(".")[0]
WINDOWS = {}         # open dashboard windows: client id -> last heartbeat
WINDOW_TTL = 150     # hidden/minimised pages may only beat once a minute


def proc_table():
    """pid -> (ppid, cpu%, rss KB, command)"""
    _rc, out = run(["ps", "-axo", "pid=,ppid=,pcpu=,rss=,command="], timeout=15)
    t = {}
    for line in out.splitlines():
        f = line.split(None, 4)
        if len(f) < 4:
            continue
        try:
            t[int(f[0])] = (int(f[1]), float(f[2]), int(f[3]), f[4] if len(f) > 4 else "")
        except ValueError:
            pass
    return t


# Memory as Activity Monitor shows it ("phys_footprint"): ps RSS is far too
# low on macOS because idle memory gets compressed.
try:
    import ctypes
    _libproc = ctypes.CDLL("/usr/lib/libproc.dylib")
except OSError:
    _libproc = None


def footprint_kb(pid):
    if _libproc is None:
        return None
    buf = ctypes.create_string_buffer(512)
    if _libproc.proc_pid_rusage(int(pid), 0, buf) != 0:   # RUSAGE_INFO_V0
        return None
    # rusage_info_v0: uuid[16], then uint64 fields; ri_phys_footprint is the 8th
    return int.from_bytes(buf.raw[16 + 7 * 8:16 + 8 * 8], "little") // 1024


def tree_usage(pids, table):
    """CPU% and RSS of the given pids plus all their children (workers)."""
    kids = {}
    for pid, (ppid, *_r) in table.items():
        kids.setdefault(ppid, []).append(pid)
    seen, stack = set(), list(pids)
    while stack:
        p = stack.pop()
        if p in seen or p not in table:
            continue
        seen.add(p)
        stack.extend(kids.get(p, []))
    cpu = sum(table[p][1] for p in seen)
    rss = 0
    for p in seen:
        fp = footprint_kb(p)
        rss += fp if fp is not None else table[p][2]
    return round(cpu, 1), round(rss / 1024.0, 1), seen


CLUSTER = {}         # port -> {"t": .., "dbs": {name: {"bytes":..,"conns":..}}}


def cluster_sizes(port):
    now = time.time()
    c = CLUSTER.get(port)
    if c and now - c["t"] < DBSIZE_EVERY:
        return c["dbs"]
    rc, out = run([pg_bin(port, "psql"), "-X", "-A", "-t", "-q", "-p", port, "-d", "postgres", "-c",
                   "select d.datname, pg_database_size(d.datname), "
                   "(select count(*) from pg_stat_activity a where a.datname = d.datname) "
                   "from pg_database d where not d.datistemplate and d.datallowconn"],
                  timeout=30)
    dbs = {}
    if rc == 0:
        for line in out.splitlines():
            f = line.split("|")
            if len(f) == 3 and f[1].isdigit():
                dbs[f[0]] = {"bytes": int(f[1]), "conns": int(f[2] or 0)}
    CLUSTER[port] = {"t": now, "dbs": dbs}
    return dbs


def db_size(port, db):
    return cluster_sizes(port).get(db) or {"bytes": None, "conns": None, "missing": True}


def collect():
    vers = versions()
    with ThreadPoolExecutor(max_workers=8) as ex:
        results = list(ex.map(lambda v: cli(v, None, "_all", timeout=30), vers))
    table = proc_table()
    now = time.time()
    rows, known = [], set()
    for _rc, out in results:
        for line in out.splitlines():
            f = line.split("|")
            if len(f) != 8:
                continue
            ver, inst, port, pids, up, db, lis, dbport = f
            if db in ("False", "None"):
                db = ""
            dbport = dbport or "5432"
            r = {"ver": ver, "inst": inst, "port": port, "pids": pids, "uptime": up,
                 "db": db, "dbport": dbport, "pg": pg_label(dbport), "state": "stopped",
                 "url": "http://localhost:%s" % port if port else ""}
            k = ver + "|" + inst
            if pids:
                r["state"] = "up" if lis == "yes" else "busy"
                plist = [int(p) for p in pids.split() if p.isdigit()]
                cpu, mem, seen = tree_usage(plist, table)
                known |= seen
                h = HIST.setdefault(k, deque(maxlen=HISTORY))
                h.append([round(now), cpu, mem])
                r["cpu"], r["mem"], r["hist"] = cpu, mem, list(h)
            else:
                HIST.pop(k, None)
            if db:
                r["dbsize"] = db_size(dbport, db)
            rows.append(r)
    strays = []
    for pid, (_pp, cpu, rss, cmd) in table.items():
        if pid in known or not ODOO_PROC_RE.search(cmd):
            continue
        if "odoo-ps" in cmd or "odoo-killall" in cmd or "grep" in cmd:
            continue
        strays.append({"pid": str(pid), "cpu": cpu, "mem": round(rss / 1024.0, 1), "cmd": cmd})
    run_rows = [r for r in rows if r["state"] != "stopped"]
    TOTAL.append([now, round(sum(r.get("cpu", 0) for r in run_rows), 1),
                  round(sum(r.get("mem", 0) for r in run_rows), 1)])
    return {"versions": vers, "instances": rows, "strays": strays, "ts": now,
            "host": HOST, "chart": chart(now)}


RANGES = {"15m": 900, "1h": 3600, "24h": 86400}
BARS = 24


def chart(now):
    """Average CPU / RAM of all running Odoo servers, in BARS buckets per range."""
    out = {}
    pts = list(TOTAL)
    for name, secs in RANGES.items():
        start, step = now - secs, secs / BARS
        sums = [[0.0, 0.0, 0] for _ in range(BARS)]
        peak = 0.0
        for t, cpu, mem in pts:
            if t < start:
                continue
            b = min(BARS - 1, int((t - start) / step))
            sums[b][0] += cpu; sums[b][1] += mem; sums[b][2] += 1
            peak = max(peak, mem)
        out[name] = {"bars": [[round(c / n, 1), round(m / n, 1)] if n else None for c, m, n in sums],
                     "peak": peak}
    return out


def refresh():
    with LOCK:
        data = collect()
        CACHE.clear()
        CACHE.update(data)


def sampler():
    while True:
        try:
            refresh()
        except Exception as e:  # keep sampling whatever happens
            print("sample error:", e, file=sys.stderr, flush=True)
        WAKE.wait(REFRESH)
        WAKE.clear()


def find_instance(ver, inst):
    for r in CACHE.get("instances", []):
        if r["ver"] == ver and r["inst"] == inst:
            return r
    return None


def valid_target(ver, inst):
    if ver not in versions():
        return False
    return inst == "default" or bool(NAME_RE.match(inst or ""))


# ---------------------------------------------------------------- new instance / version
def registry_row(ver):
    try:
        for line in open(os.path.join(CLI_HOME, "versions.conf")):
            f = line.strip().split("|")
            if len(f) >= 7 and f[0] == ver:
                return {"root": f[1], "bin": f[2], "conf": f[3], "python": f[4], "core": f[5], "custom": f[6]}
    except OSError:
        pass
    return None


def pg_versions():
    out = []
    try:
        for line in open(PG_REG):
            f = line.strip().split("|")
            if len(f) == 2 and f[0].isdigit() and f[1].isdigit():
                rc, _ = run([pg_bin(f[1], "pg_isready"), "-q", "-h", "localhost", "-p", f[1]], timeout=10)
                out.append({"ver": f[0], "port": f[1], "running": rc == 0})
    except OSError:
        pass
    return out


def has_modules(d):
    try:
        for c in os.listdir(d):
            if os.path.isfile(os.path.join(d, c, "__manifest__.py")) or os.path.isfile(os.path.join(d, c, "__openerp__.py")):
                return True
    except OSError:
        pass
    return False


def addons_folders(custom):
    """Folders under custom_addons that hold modules (one level deeper too), like 'odooNN addons'."""
    out = []
    try:
        names = sorted(os.listdir(custom), key=str.lower)
    except OSError:
        return out
    for n in names:
        d = os.path.join(custom, n)
        if n.startswith(".") or not os.path.isdir(d):
            continue
        if has_modules(d):
            out.append(n)
            continue
        for sub in sorted(os.listdir(d), key=str.lower):
            if not sub.startswith(".") and os.path.isdir(os.path.join(d, sub)) and has_modules(os.path.join(d, sub)):
                out.append(n + "/" + sub)
    return out


def options(ver):
    row = registry_row(ver)
    if not row:
        return {"error": "unknown version"}
    pgs = pg_versions()
    dbs = {}
    for p in pgs:
        if p["running"]:
            CLUSTER.pop(p["port"], None)
            dbs[p["ver"]] = sorted(cluster_sizes(p["port"]).keys())
    _rc, port = cli(ver, None, "_nextport", timeout=30)
    port = port.strip().splitlines()[-1] if port.strip() else ""
    used = sorted({r["inst"] for r in CACHE.get("instances", []) if r["ver"] == ver})
    return {"ver": ver, "addons": addons_folders(row["custom"]), "custom": row["custom"],
            "pg": pgs, "dbs": dbs, "port": port if port.isdigit() else "", "names": used}


def pythons():
    out = []
    base = os.path.join(HOME, ".pyenv", "versions")
    try:
        for n in os.listdir(base):
            if re.fullmatch(r"3\.\d+\.\d+", n) and os.access(os.path.join(base, n, "bin", "python"), os.X_OK):
                out.append(n)
    except OSError:
        pass
    return sorted(out, key=lambda v: [int(x) for x in v.split(".")], reverse=True)


JOBS = {}            # id -> {"proc": Popen, "log": path, "title": str}


def start_job(title, args):
    jid = "%d" % (time.time() * 1000)
    log = os.path.join(CLI_HOME, "run", "job-%s.log" % jid)
    fh = open(log, "w")
    proc = subprocess.Popen(args, env=ENV, stdin=subprocess.DEVNULL, stdout=fh, stderr=subprocess.STDOUT,
                            start_new_session=True)
    fh.close()
    JOBS[jid] = {"proc": proc, "log": log, "title": title}
    return jid


# ---------------------------------------------------------------- http
class Handler(BaseHTTPRequestHandler):
    server_version = "OdooWeb"

    def log_message(self, fmt, *args):  # quiet
        pass

    # Only answer requests addressed to us (blocks DNS-rebinding tricks).
    def host_ok(self):
        host = self.headers.get("Host", "")
        return host in ("127.0.0.1:%d" % PORT, "localhost:%d" % PORT)

    def send_json(self, obj, code=200):
        body = json.dumps(obj, default=str).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if not self.host_ok():
            return self.send_json({"error": "bad host"}, 403)
        u = urlparse(self.path)
        if u.path in ("/", "/index.html"):
            with open(os.path.join(HERE, "index.html"), "rb") as fh:
                body = fh.read()
            self.send_response(200)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            return self.wfile.write(body)
        if u.path.startswith("/static/"):
            return self.static(u.path[len("/static/"):])
        if u.path == "/api/ping":
            return self.send_json({"ok": True})
        if u.path == "/api/hello":          # heartbeat from an open window
            cid = parse_qs(u.query).get("id", [""])[0][:40]
            if cid:
                WINDOWS[cid] = time.time()
            return self.send_json({"ok": True})
        if u.path == "/api/windows":        # used by "odooweb open"
            now = time.time()
            for c in [c for c, t in WINDOWS.items() if now - t > WINDOW_TTL]:
                WINDOWS.pop(c, None)
            return self.send_json({"open": len(WINDOWS)})
        if u.path == "/api/instances":
            if not CACHE.get("ts"):
                refresh()
            return self.send_json(CACHE)
        if u.path == "/api/options":
            ver = parse_qs(u.query).get("ver", [""])[0]
            if ver not in versions():
                return self.send_json({"error": "unknown version"}, 400)
            return self.send_json(options(ver))
        if u.path == "/api/newversions":
            rc, out = run([os.path.join(BIN, "odoo-version"), "list", "--json"], timeout=30)
            found = []
            for line in out.splitlines():
                f = line.split("|")
                if len(f) == 4 and f[0].isdigit():
                    found.append({"ver": f[0], "src": f[1], "bin": f[2], "state": f[3]})
            ws = os.environ.get("ODOO_WS", os.path.join(HOME, "coding_space", "odoo_workspace"))
            return self.send_json({"found": found, "pythons": pythons(), "pg": pg_versions(), "workspace": ws})
        if u.path == "/api/job":
            j = JOBS.get(parse_qs(u.query).get("id", [""])[0])
            if not j:
                return self.send_json({"error": "no such job"}, 404)
            rc = j["proc"].poll()
            try:
                with open(j["log"], "rb") as fh:
                    text = ANSI_RE.sub("", fh.read()[-200_000:].decode("utf-8", "replace"))
            except OSError:
                text = ""
            return self.send_json({"title": j["title"], "done": rc is not None, "rc": rc, "text": text})
        if u.path == "/api/log":
            q = parse_qs(u.query)
            ver = q.get("ver", [""])[0]
            inst = q.get("inst", ["default"])[0]
            if not valid_target(ver, inst):
                return self.send_json({"error": "unknown instance"}, 400)
            _rc, path = cli(ver, inst, "log", "path", timeout=15)
            path = path.strip().splitlines()[-1] if path.strip() else ""
            if not path or not os.path.isfile(path):
                return self.send_json({"path": path, "text": "(no log file yet)"})
            with open(path, "rb") as fh:
                fh.seek(0, 2)
                fh.seek(max(0, fh.tell() - 200_000))
                text = fh.read().decode("utf-8", "replace")
            lines = text.splitlines()[-400:]
            return self.send_json({"path": path, "text": "\n".join(lines)})
        self.send_json({"error": "not found"}, 404)

    TYPES = {".css": "text/css", ".js": "text/javascript", ".woff2": "font/woff2",
             ".png": "image/png", ".svg": "image/svg+xml"}

    def static(self, rel):
        base = os.path.realpath(os.path.join(HERE, "static"))
        path = os.path.realpath(os.path.join(base, rel))
        if not path.startswith(base + os.sep) or not os.path.isfile(path):
            return self.send_json({"error": "not found"}, 404)
        with open(path, "rb") as fh:
            body = fh.read()
        self.send_response(200)
        self.send_header("Content-Type", self.TYPES.get(os.path.splitext(path)[1], "application/octet-stream"))
        # fonts may be cached; code and styles are always re-checked
        self.send_header("Cache-Control", "max-age=86400" if path.endswith(".woff2") else "no-cache")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        u0 = urlparse(self.path)
        if u0.path == "/api/bye":           # window closed (sendBeacon, no custom header)
            if self.host_ok():
                WINDOWS.pop(parse_qs(u0.query).get("id", [""])[0][:40], None)
            return self.send_json({"ok": True})
        # The custom header makes browsers send a CORS preflight, which we
        # never answer, so other web pages cannot press these buttons.
        if not self.host_ok() or self.headers.get("X-OdooWeb") != "1":
            return self.send_json({"error": "forbidden"}, 403)
        try:
            n = int(self.headers.get("Content-Length", "0"))
            data = json.loads(self.rfile.read(n) or b"{}")
        except (ValueError, json.JSONDecodeError):
            return self.send_json({"error": "bad json"}, 400)
        u = urlparse(self.path)
        if u.path == "/api/action":
            ver, inst, act = str(data.get("ver", "")), str(data.get("inst", "default")), data.get("action")
            if act not in ACTIONS or not valid_target(ver, inst):
                return self.send_json({"error": "bad request"}, 400)
            rc, out = cli(ver, inst, *ACTION_ARGS.get(act, [act]), timeout=150)
            if act not in ("open", "zed", "src", "term", "termcd", "termsql"):
                refresh()
            return self.send_json({"ok": rc == 0, "output": out.strip()})
        if u.path == "/api/sql":
            return self.sql(data)
        if u.path == "/api/instance/new":
            return self.new_instance(data)
        if u.path == "/api/version/add":
            return self.add_version(data)
        if u.path == "/api/killall":
            rc, out = run([os.path.join(BIN, "odoo-killall"), "-y"], timeout=60)
            refresh()
            return self.send_json({"ok": rc == 0, "output": out.strip()})
        self.send_json({"error": "not found"}, 404)

    def new_instance(self, data):
        ver, name = str(data.get("ver", "")), str(data.get("name", "")).strip()
        db, port, pg = str(data.get("db", "")).strip(), str(data.get("port", "")).strip(), str(data.get("pg", "")).strip()
        addons = [str(a).strip() for a in (data.get("addons") or []) if str(a).strip()]
        if ver not in versions():
            return self.send_json({"error": "unknown version"}, 400)
        if not NAME_RE.match(name) or name == "default":
            return self.send_json({"error": "name: letters, digits, - and _ only"}, 400)
        if db and not DB_RE.match(db):
            return self.send_json({"error": "database: letters, digits, _ . - only"}, 400)
        if port and not port.isdigit():
            return self.send_json({"error": "port must be a number"}, 400)
        if pg and not pg.isdigit():
            return self.send_json({"error": "bad PostgreSQL version"}, 400)
        if any(not ADDON_RE.match(a) for a in addons):
            return self.send_json({"error": "bad addons folder name"}, 400)
        args = ["new", name]
        if addons:
            args += ["-a", ",".join(addons)]
        if db:
            args += ["-d", db]
        if port:
            args += ["-p", port]
        if pg:
            args += ["--pg", pg]
        rc, out = cli(ver, None, *args, timeout=60)
        refresh()
        return self.send_json({"ok": rc == 0, "output": out.strip()})

    def add_version(self, data):
        ver, src = str(data.get("ver", "")), str(data.get("src", ""))
        py, pg, port = str(data.get("python", "")), str(data.get("pg", "")), str(data.get("port", ""))
        if not ver.isdigit() or ver in versions():
            return self.send_json({"error": "that version is not new"}, 400)
        rc, out = run([os.path.join(BIN, "odoo-version"), "list", "--json"], timeout=30)
        if not any(l.split("|")[:2] == [ver, src] for l in out.splitlines()):
            return self.send_json({"error": "server folder not found by odoo-version"}, 400)
        args = [os.path.join(BIN, "odoo-version"), "add", ver, "--src", src]
        if py:
            if py not in pythons():
                return self.send_json({"error": "unknown python"}, 400)
            args += ["--python", os.path.join(HOME, ".pyenv", "versions", py, "bin", "python")]
        if pg:
            if not pg.isdigit():
                return self.send_json({"error": "bad PostgreSQL version"}, 400)
            args += ["--pg", pg]
        if port:
            if not port.isdigit():
                return self.send_json({"error": "port must be a number"}, 400)
            args += ["-p", port]
        return self.send_json({"ok": True, "job": start_job("Add Odoo %s" % ver, args)})

    def sql(self, data):
        global SQL_PY
        ver, inst = str(data.get("ver", "")), str(data.get("inst", "default"))
        sql = str(data.get("sql", "")).strip()
        if not valid_target(ver, inst) or not sql:
            return self.send_json({"error": "bad request"}, 400)
        r = find_instance(ver, inst)
        if not r or not r["db"]:
            return self.send_json({"error": "this instance has no db_name in its config"}, 400)
        if SQL_PY is None:
            SQL_PY = find_sql_python()
        if not SQL_PY:
            return self.send_json({"error": "no Odoo venv with psycopg2 found"}, 500)
        req = json.dumps({"db": r["db"], "port": r["dbport"], "sql": sql,
                          "write": bool(data.get("write")), "limit": 2000})
        try:
            rc, out = run([SQL_PY, "-I", os.path.join(HERE, "sqlrun.py")],
                          timeout=150, stdin_data=req)
        except subprocess.TimeoutExpired:
            return self.send_json({"error": "query took longer than 150 s"})
        try:
            res = json.loads(out.strip().splitlines()[-1])
        except (ValueError, IndexError):
            res = {"error": out.strip()[-2000:] or "no output"}
        res["db"], res["pg"] = r["db"], r["pg"]
        if res.get("committed"):
            CLUSTER.pop(r["dbport"], None)
        return self.send_json(res)


def main():
    srv = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    srv.daemon_threads = True
    threading.Thread(target=sampler, daemon=True).start()
    print("OdooWeb on http://127.0.0.1:%d" % PORT, flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    sys.exit(0)


if __name__ == "__main__":
    main()
