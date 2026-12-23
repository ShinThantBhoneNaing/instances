"""Run one SQL request for OdooWeb and print the result as JSON (one line).

Runs with an Odoo venv Python (it has psycopg2). Input on stdin:
  {"db": "...", "port": "5432", "sql": "...", "write": false, "limit": 2000}

Read-only mode (default): the transaction is READ ONLY and rolled back, so
UPDATE / DELETE / DROP are refused by PostgreSQL itself.
Write mode: the statements are committed.
"""
import datetime
import decimal
import json
import sys
import time

import psycopg2


def conv(v):
    if v is None or isinstance(v, (bool, int, float, str)):
        return v
    if isinstance(v, decimal.Decimal):
        return str(v)  # exact, no float rounding
    if isinstance(v, (datetime.datetime, datetime.date, datetime.time)):
        return v.isoformat(sep=" ") if isinstance(v, datetime.datetime) else v.isoformat()
    if isinstance(v, (bytes, memoryview)):
        return "<%d bytes>" % len(bytes(v))
    if isinstance(v, (dict, list)):
        return json.dumps(v, default=str, ensure_ascii=False)
    return str(v)


def main():
    req = json.loads(sys.stdin.read())
    out = {"columns": [], "rows": [], "rowcount": None, "status": "",
           "truncated": False, "notices": [], "write": bool(req.get("write"))}
    t0 = time.time()
    conn = None
    try:
        conn = psycopg2.connect(dbname=req["db"], port=int(req["port"]),
                                application_name="odooweb", connect_timeout=10)
        cur = conn.cursor()
        cur.execute("SET statement_timeout = '120s'")
        if not req.get("write"):
            cur.execute("SET TRANSACTION READ ONLY")
        cur.execute(req["sql"])
        out["status"] = cur.statusmessage or ""
        out["rowcount"] = cur.rowcount
        if cur.description:
            out["columns"] = [d[0] for d in cur.description]
            limit = int(req.get("limit", 2000))
            rows = cur.fetchmany(limit + 1)
            if len(rows) > limit:
                rows = rows[:limit]
                out["truncated"] = True
            out["rows"] = [[conv(v) for v in r] for r in rows]
        if req.get("write"):
            conn.commit()
            out["committed"] = True
        else:
            conn.rollback()
        out["notices"] = [n.strip() for n in conn.notices][-20:]
    except Exception as e:  # psycopg2 errors, bad db, ...
        if conn is not None:
            try:
                conn.rollback()
            except Exception:
                pass
        msg = str(e).strip()
        if "read-only transaction" in msg:
            msg += "\n\nThis is read-only mode. Tick \"Allow changes\" to run UPDATE / DELETE / INSERT."
        out["error"] = msg
    finally:
        if conn is not None:
            conn.close()
    out["ms"] = int((time.time() - t0) * 1000)
    print(json.dumps(out, default=str, ensure_ascii=False))


main()
