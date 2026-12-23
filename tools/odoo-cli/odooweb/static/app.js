// Instances dashboard - talks to server.py (same origin, 127.0.0.1 only).
(function () {
  "use strict";

  const GREET_NAME = "st";                     // name in "Welcome back, st"
  const $ = (id) => document.getElementById(id);
  const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
  const key = (r) => r.ver + "|" + r.inst;
  const nameOf = (r) => `odoo${r.ver}${r.inst === "default" ? "" : " @" + r.inst}`;
  const label = (r) => `Odoo ${r.ver} (${r.inst})`;
  const mb = (m) => (m >= 1024 ? (m / 1024).toFixed(2) + " GB" : Math.round(m) + " MB");
  function bytes(n) {
    if (n == null) return "—";
    const u = ["B", "KB", "MB", "GB", "TB"]; let i = 0;
    while (n >= 1024 && i < u.length - 1) { n /= 1024; i++; }
    return (n >= 100 || i === 0 ? Math.round(n) : n.toFixed(1)) + " " + u[i];
  }

  let data = { versions: [], instances: [], strays: [], chart: {}, host: "" };
  const busy = new Map();
  let searchQuery = "";
  let runningOnly = localStorage.runningOnly === "1";
  let versionFilter = localStorage.versionFilter || "all";
  let chartRange = localStorage.chartRange || "15m";
  const collapsed = new Set(JSON.parse(localStorage.collapsed || "[]"));
  let isZen = localStorage.zen === "1";

  /* ------------------------------------------------------------ api */
  async function post(url, body) {
    const res = await fetch(url, {
      method: "POST", headers: { "Content-Type": "application/json", "X-OdooWeb": "1" },
      body: JSON.stringify(body || {}),
    });
    return res.json();
  }
  let loading = false;
  async function load() {
    if (loading) return;
    loading = true;
    try {
      data = await (await fetch("/api/instances", { cache: "no-store" })).json();
      render();
    } catch (e) {
      $("greeting-subtitle").textContent = "Dashboard server not reachable - run: odooweb restart";
    } finally { loading = false; }
  }

  function toast(msg, err) {
    const t = document.createElement("div");
    t.className = "animate-fade-up max-w-md whitespace-pre-wrap rounded-md border px-gutter-md py-gutter-sm font-body text-body-sm shadow-lg "
      + (err ? "bg-dark-error-container text-dark-on-error-container border-dark-error/40"
             : "bg-dark-surface-container-high text-dark-on-surface border-dark-outline-variant");
    t.textContent = msg;
    $("toasts").append(t);
    setTimeout(() => t.remove(), err ? 12000 : 4500);
  }

  /* ------------------------------------------------------------ actions */
  // small menu under a clicked port: Odoo shell / psql / terminal
  function portMenu(r, anchor) {
    closePortMenu();
    const m = document.createElement("div");
    m.id = "port-menu";
    m.className = "animate-fade-up fixed z-50 min-w-56 rounded-md border border-dark-outline-variant bg-dark-surface-container-high shadow-lg p-gutter-2xs flex flex-col";
    const item = (a, icon, title, sub, off) => `<button type="button" data-pm="${a}" ${off ? "disabled" : ""} class="flex items-center gap-gutter-sm px-gutter-sm py-gutter-xs rounded-sm text-left hover:bg-dark-surface-container-highest disabled:opacity-40 disabled:pointer-events-none">
        <span class="material-symbols-outlined text-body-md text-dark-primary" aria-hidden="true">${icon}</span>
        <span class="flex flex-col"><span class="font-body text-body-sm text-dark-on-surface">${title}</span><span class="font-mono text-mono-sm text-dark-on-surface-variant">${esc(sub)}</span></span></button>`;
    const cmd = `odoo${r.ver}${r.inst === "default" ? "" : " @" + r.inst}`;
    m.innerHTML = item("term", "terminal", "Odoo shell", r.db ? `${cmd} shell · python, env` : "no database set", !r.db)
      + item("termsql", "database", "psql", r.db ? `${cmd} psql · ${r.db} ${r.pg}` : "no database set", !r.db)
      + item("termcd", "folder_open", "Terminal", "zsh in the project folder", false);
    document.body.append(m);
    const b = anchor.getBoundingClientRect();
    m.style.left = Math.min(b.left, innerWidth - m.offsetWidth - 12) + "px";
    m.style.top = (b.bottom + m.offsetHeight + 6 > innerHeight ? b.top - m.offsetHeight - 6 : b.bottom + 6) + "px";
    m.addEventListener("click", (e) => { const x = e.target.closest("[data-pm]"); if (x) { closePortMenu(); act(r, x.dataset.pm); } });
    setTimeout(() => document.addEventListener("click", closePortMenu, { once: true }), 0);
  }
  function closePortMenu() { const m = $("port-menu"); if (m) m.remove(); }
  async function act(r, action, anchor) {
    if (action === "portmenu") return portMenu(r, anchor);
    if (action === "logs") return openLogs(r);
    if (action === "sql") return openSql(r);
    const k = key(r);
    const words = { start: "starting", stop: "stopping", restart: "restarting" };
    if (words[action]) { busy.set(k, words[action]); render(); }
    try {
      const j = await post("/api/action", { ver: r.ver, inst: r.inst, action });
      if (!j.ok) toast(`${nameOf(r)}: ${action} failed\n\n${(j.output || j.error || "").split("\n").slice(-12).join("\n")}`, true);
      else if (action === "zed") toast(`Opening ${nameOf(r)} in Zed`);
      else if (action === "src") toast(`Opening the Odoo ${r.ver} server code in Zed`);
      else if (action === "term" || action === "termcd" || action === "termsql") toast(`Opening ${{ term: "the Odoo shell", termsql: "psql", termcd: "a terminal" }[action]} for ${nameOf(r)}`);
      else if (words[action]) toast(`${nameOf(r)}: ${action} done`);
    } catch (e) {
      toast(`${action} failed: ${e}`, true);
    } finally {
      busy.delete(k);
      if (words[action]) load();
    }
  }
  async function stopAll() {
    const n = data.instances.filter((r) => r.state !== "stopped").length + data.strays.length;
    if (!n || !confirm(`Stop all ${n} running Odoo server(s)?`)) return;
    $("stop-all-btn").disabled = true;
    const j = await post("/api/killall");
    toast(j.ok ? "All Odoo servers stopped" : "Stop all: " + (j.output || j.error), !j.ok);
    load();
  }

  /* ------------------------------------------------------------ render */
  function renderHeader() {
    const all = data.instances;
    const running = all.filter((r) => r.state !== "stopped");
    const ram = running.reduce((a, r) => a + (r.mem || 0), 0);
    const cpu = running.reduce((a, r) => a + (r.cpu || 0), 0);
    const dbBytes = running.reduce((a, r) => a + ((r.dbsize && r.dbsize.bytes) || 0), 0);
    const conns = running.reduce((a, r) => a + ((r.dbsize && r.dbsize.conns) || 0), 0);
    const vers = [...data.versions].map(Number).sort((a, b) => a - b);

    $("host-chip").textContent = data.host || "localhost";
    $("greeting-title").textContent = `Welcome back, ${GREET_NAME}`;
    $("online-label").textContent = running.length ? `${running.length} online` : "idle";
    $("kpi-running-count").textContent = `${running.length} / ${all.length}`;
    $("kpi-running-dot").className = "inline-block w-2 h-2 rounded-full " + (running.length ? "bg-status-running" : "bg-status-stopped");
    $("kpi-ram-usage").textContent = mb(ram);
    $("kpi-db-usage").textContent = running.length ? bytes(dbBytes) : "0 MB";
    $("kpi-db-conn").textContent = `${conns} conn`;
    $("kpi-versions").textContent = vers.length;
    $("kpi-versions-range").textContent = vers.length ? `Odoo ${vers[0]} – ${vers[vers.length - 1]}` : "";
    $("stop-all-btn").disabled = running.length === 0 && data.strays.length === 0;

    const sub = $("greeting-subtitle");
    if (!running.length) sub.textContent = "All Odoo instances are stopped — start one below whenever you are ready.";
    else if (running.length === 1) {
      const r = running[0];
      sub.textContent = r.state === "up"
        ? `Odoo ${r.ver} (${r.inst}) is humming on :${r.port} — everything else is standing by.`
        : `Odoo ${r.ver} (${r.inst}) is starting on :${r.port}…`;
    } else sub.textContent = `${running.length} Odoo instances are active right now, using ${mb(ram)} RAM and ${cpu.toFixed(1)}% CPU.`;
    if (data.strays.length) sub.textContent += ` ${data.strays.length} unmanaged Odoo process(es) found.`;

    const first = running.find((r) => r.state === "up") || running[0];
    $("quick-open-btn").hidden = !(first && first.state === "up");
    $("quick-zed-btn").hidden = !first;
    if (first) {
      $("quick-open-label").textContent = `Open ${first.inst === "default" ? "odoo" + first.ver : first.inst}`;
      $("quick-zed-label").textContent = "Code";
      $("quick-open-btn").onclick = () => act(first, "open");
      $("quick-zed-btn").onclick = () => act(first, "zed");
    }
  }

  function renderChart() {
    const c = (data.chart || {})[chartRange] || { bars: [], peak: 0 };
    document.querySelectorAll(".chart-range-btn").forEach((b) => {
      const on = b.dataset.chartRange === chartRange;
      b.className = "chart-range-btn btn-motion px-gutter-sm py-gutter-2xs rounded-full font-label text-label-sm "
        + (on ? "bg-dark-primary-container text-dark-on-primary-container" : "text-dark-on-surface-variant hover:text-dark-on-surface");
    });
    const running = data.instances.filter((r) => r.state !== "stopped");
    const ram = running.reduce((a, r) => a + (r.mem || 0), 0);
    const cpu = running.reduce((a, r) => a + (r.cpu || 0), 0);
    $("chart-headline").textContent = running.length ? `RAM ${mb(ram)} · CPU ${cpu.toFixed(1)}%` : "Idle · 0 MB active";
    $("chart-start-label").textContent = "-" + chartRange;
    $("chart-peak-label").textContent = c.peak ? `Peak: ${mb(c.peak)}` : "Peak: –";
    const maxRam = Math.max(c.peak || 0, 1) * 1.1;
    const maxCpu = Math.max(100, ...c.bars.filter(Boolean).map((b) => b[0]));
    const fresh = $("usage-chart-bars").childElementCount === 0;
    $("usage-chart-bars").innerHTML = c.bars.map((b, i) => {
      const anim = fresh ? ` animate-chart-bar" style="animation-delay:${i * 18}ms;` : `" style="`;
      if (!b) return `<div class="flex-1 h-full flex items-end justify-center gap-px"><div class="w-full rounded-t-sm bg-dark-outline-variant/30" style="height:4%"></div></div>`;
      const rh = Math.max(4, Math.round((b[1] / maxRam) * 100));
      const ch = Math.max(3, Math.round((b[0] / maxCpu) * 100));
      return `<div class="flex-1 h-full flex items-end justify-center gap-px group" title="RAM ${mb(b[1])} · CPU ${b[0]}%">
        <div class="w-3/5 rounded-t-sm bg-dark-primary/85 group-hover:bg-dark-primary transition-colors duration-state-change${anim}height:${rh}%"></div>
        <div class="w-2/5 rounded-t-sm bg-status-running/75 group-hover:bg-status-running transition-colors duration-state-change${anim}height:${ch}%"></div>
      </div>`;
    }).join("");
  }

  function renderFilters() {
    const vers = [...data.versions].sort((a, b) => b - a);
    if (versionFilter !== "all" && !vers.includes(versionFilter)) versionFilter = "all";
    const pill = (v, txt) => {
      const on = versionFilter === v;
      const n = v === "all" ? 0 : data.instances.filter((r) => r.ver === v && r.state !== "stopped").length;
      return `<button type="button" data-version-filter="${v}" class="btn-motion inline-flex items-center gap-gutter-2xs px-gutter-md py-gutter-2xs rounded-full font-label text-label-lg ${on
        ? "bg-dark-primary-container text-dark-on-primary-container"
        : "bg-dark-surface-container border border-dark-outline-variant/60 text-dark-on-surface-variant hover:text-dark-on-surface hover:bg-dark-surface-container-high"}">${txt}${n ? `<span class="w-1.5 h-1.5 rounded-full bg-status-running"></span>` : ""}</button>`;
    };
    $("version-filters").innerHTML = pill("all", "All") + vers.map((v) => pill(v, "Odoo " + v)).join("");
  }

  function stateCell(r, b) {
    if (b) return `<span class="inline-flex items-center gap-gutter-2xs px-gutter-xs py-gutter-2xs rounded-full bg-dark-primary-container/40 text-dark-on-primary-container">
        <span class="w-2 h-2 rounded-full bg-dark-primary animate-pulse"></span><span class="font-label text-label-sm">${esc(b)}…</span></span>`;
    if (r.state === "up") return `<span role="status" class="inline-flex items-center gap-gutter-2xs px-gutter-xs py-gutter-2xs rounded-full bg-status-running-bg text-on-status-running-bg">
        <span class="w-2 h-2 rounded-full bg-status-running"></span><span class="font-label text-label-sm">running</span></span>`;
    if (r.state === "busy") return `<span role="status" class="inline-flex items-center gap-gutter-2xs px-gutter-xs py-gutter-2xs rounded-full bg-dark-surface-container-highest text-status-warning">
        <span class="w-2 h-2 rounded-full bg-status-warning animate-pulse"></span><span class="font-label text-label-sm">starting</span></span>`;
    return `<span class="inline-flex items-center gap-gutter-xs text-dark-on-surface-variant">
        <span role="status" aria-label="Stopped" class="inline-block w-2 h-2 rounded-full bg-status-stopped"></span><span class="font-body text-body-sm">stopped</span></span>`;
  }

  function usageCell(r) {
    const d = r.dbsize || {};
    if (r.state === "stopped" || r.cpu == null)
      return `<div class="flex flex-col font-mono text-mono-sm tabular-nums">
          <span class="text-dark-on-surface-variant">—</span>
          <span class="text-dark-outline">${d.bytes != null ? bytes(d.bytes) + " DB" : ""}</span></div>`;
    const pct = Math.min(100, Math.round((r.mem / 1024) * 100));
    return `<div class="flex flex-col gap-gutter-2xs min-w-0" title="${esc(`Uptime ${r.uptime || "-"}\nCPU ${r.cpu}% · RAM ${mb(r.mem)} (bar = share of 1 GB)\nDB ${r.db}: ${bytes(d.bytes)}, ${d.conns ?? "?"} connections`)}">
        <span class="font-mono text-mono-sm tabular-nums text-dark-on-surface">${esc(r.uptime || "—")}</span>
        <div class="w-full h-1.5 rounded-full bg-dark-surface-container-lowest overflow-hidden">
          <div class="h-full rounded-full bg-dark-primary transition-all duration-surface-enter ease-surface-enter" style="width:${Math.max(pct, 2)}%"></div>
        </div>
        <div class="flex items-center gap-gutter-2xs whitespace-nowrap font-mono text-mono-sm tabular-nums text-dark-on-surface-variant">
          <span>${r.cpu}%</span><span aria-hidden="true">·</span>
          <span class="text-dark-on-surface">${mb(r.mem)}</span><span aria-hidden="true">·</span>
          <span>${d.conns ?? "?"} conn</span>
        </div>
      </div>`;
  }

  function actionsCell(r, b) {
    const k = esc(key(r));
    const dis = b ? "disabled" : "";
    const logs = `<button type="button" data-action="logs" data-k="${k}" class="btn-motion inline-flex items-center px-gutter-xs py-gutter-2xs rounded-full text-dark-on-surface-variant hover:text-dark-on-surface hover:bg-dark-surface-container-highest"><span class="font-label text-label-lg">Logs</span></button>`;
    if (r.state !== "stopped") return `<div class="flex flex-nowrap items-center justify-end gap-gutter-2xs">
        <button type="button" data-action="open" data-k="${k}" ${dis || (r.state !== "up" ? "disabled" : "")} class="btn-motion btn-shimmer group inline-flex items-center gap-gutter-2xs px-gutter-sm py-gutter-2xs rounded-full bg-dark-primary-container text-dark-on-primary-container disabled:opacity-40 disabled:pointer-events-none">
          <span class="font-label text-label-lg">Open</span>
          <span class="material-symbols-outlined text-body-sm transition-transform duration-state-change ease-state-change group-hover:translate-x-0.5 group-hover:-translate-y-0.5" aria-hidden="true">arrow_outward</span>
        </button>
        <button type="button" data-action="restart" data-k="${k}" ${dis} title="Restart" aria-label="Restart" class="btn-motion group inline-flex items-center gap-gutter-2xs px-gutter-xs py-gutter-2xs rounded-full bg-dark-surface-container border border-dark-outline-variant/70 text-dark-on-surface hover:bg-dark-surface-container-highest disabled:opacity-40 disabled:pointer-events-none">
          <span class="material-symbols-outlined text-body-md transition-transform duration-surface-enter ease-surface-enter group-hover:rotate-90" aria-hidden="true">restart_alt</span>
        </button>
        <button type="button" data-action="stop" data-k="${k}" ${dis} class="btn-motion btn-shimmer inline-flex items-center px-gutter-sm py-gutter-2xs rounded-full bg-dark-error-container text-dark-on-error-container disabled:opacity-40 disabled:pointer-events-none">
          <span class="font-label text-label-lg">Stop</span>
        </button>${logs}</div>`;
    return `<div class="flex flex-nowrap items-center justify-end gap-gutter-2xs">
        <button type="button" data-action="start" data-k="${k}" ${dis} class="btn-motion btn-shimmer group inline-flex items-center gap-gutter-2xs px-gutter-md py-gutter-2xs rounded-full bg-dark-surface-container-high border border-dark-outline-variant/70 text-dark-on-surface hover:border-dark-primary/60 disabled:opacity-40 disabled:pointer-events-none">
          <span class="material-symbols-outlined text-body-sm text-status-running transition-transform duration-state-change ease-state-change group-hover:translate-x-0.5" aria-hidden="true">play_arrow</span>
          <span class="font-label text-label-lg">Start</span>
        </button>${logs}</div>`;
  }

  function rowHtml(r) {
    const b = busy.get(key(r));
    const run = r.state !== "stopped";
    const k = esc(key(r));
    const rowStyle = run ? "bg-dark-surface-container-high border-dark-outline-variant/80"
      : "zen-dim-idle bg-transparent border-transparent hover:bg-dark-surface-container-high/50";
    const db = r.db
      ? `<button type="button" data-action="sql" data-k="${k}" title="Run SQL in ${esc(r.db)}" class="min-w-0 font-mono text-mono-sm text-dark-on-surface truncate border-b border-dashed border-dark-outline/60 hover:text-dark-primary hover:border-dark-primary transition-colors duration-state-change">${esc(r.db)}</button>`
      : `<span class="font-mono text-mono-sm text-dark-outline">—</span>`;
    return `<div class="grid grid-cols-12 items-center gap-gutter-sm px-gutter-md py-gutter-sm rounded-md border ${rowStyle} transition-colors duration-state-change ease-state-change">
        <div class="col-span-2 min-w-0">
          <button type="button" data-action="zed" data-k="${k}" title="Open ${esc(nameOf(r))} project in Zed" class="group max-w-full inline-flex items-center gap-gutter-xs text-left">
            <span class="font-title text-title-md text-dark-on-surface truncate group-hover:text-dark-primary transition-colors duration-state-change">${esc(r.inst)}</span>
            <span class="material-symbols-outlined text-body-sm text-dark-outline opacity-0 -translate-x-1 group-hover:opacity-100 group-hover:translate-x-0 group-hover:text-dark-primary transition-all duration-state-change" aria-hidden="true">code</span>
          </button>
        </div>
        <div class="col-span-1 min-w-0">${stateCell(r, b)}</div>
        <div class="col-span-1 min-w-0">
          ${r.port ? `<button type="button" data-action="portmenu" data-k="${k}" title="Odoo shell · psql · terminal for ${esc(nameOf(r))}" class="group inline-flex items-center gap-gutter-2xs font-mono text-mono-md tabular-nums ${r.state === "up" ? "text-dark-primary" : "text-dark-on-surface-variant"} hover:underline">:${esc(r.port)}<span class="material-symbols-outlined text-body-sm opacity-0 group-hover:opacity-100 transition-opacity duration-state-change" aria-hidden="true">terminal</span></button>` : "—"}
        </div>
        <div class="col-span-3 min-w-0 flex items-center gap-gutter-xs">
          ${db}
          <span class="inline-flex items-center px-gutter-xs py-gutter-2xs rounded-sm bg-dark-surface-container-lowest text-dark-on-surface-variant shrink-0"><span class="font-mono text-mono-sm">${esc(r.pg)}</span></span>
        </div>
        <div class="col-span-2 min-w-0">${usageCell(r)}</div>
        <div class="col-span-3 min-w-0 flex justify-end">${actionsCell(r, b)}</div>
      </div>`;
  }

  function renderGroups() {
    const q = searchQuery.trim().toLowerCase();
    const vers = [...data.versions].sort((a, b) => b - a).filter((v) => versionFilter === "all" || versionFilter === v);
    let shown = 0, html = "";
    vers.forEach((v, gi) => {
      const items = data.instances.filter((r) => r.ver === v
        && (!runningOnly || r.state !== "stopped" || busy.has(key(r)))
        && (!q || `${r.inst} ${r.db} ${r.port} ${r.pg} odoo${r.ver}`.toLowerCase().includes(q)));
      if (!items.length) return;
      shown += items.length;
      const up = items.filter((r) => r.state !== "stopped").length;
      const isCol = collapsed.has(v) && !q;
      html += `<section class="rounded-lg border border-dark-outline-variant/60 bg-dark-surface-container-low/70 p-gutter-sm">
        <div class="flex items-center gap-gutter-2xs">
        <button type="button" data-toggle-version="${v}" aria-expanded="${!isCol}" class="flex-1 px-gutter-sm py-gutter-xs rounded-md flex items-center justify-between gap-gutter-md hover:bg-dark-surface-container transition-colors duration-state-change ease-state-change text-left">
          <div class="flex items-center gap-gutter-sm">
            <span class="material-symbols-outlined text-body-md text-dark-on-surface-variant transition-transform duration-state-change ease-state-change ${isCol ? "" : "rotate-90"}" aria-hidden="true">chevron_right</span>
            <h2 class="font-headline text-headline-md text-dark-on-surface">Odoo ${esc(v)}</h2>
            <span class="font-mono text-mono-sm tabular-nums text-dark-on-surface-variant">${items.length}</span>
            ${up ? `<span class="inline-flex items-center gap-gutter-2xs px-gutter-xs py-gutter-2xs rounded-full bg-status-running-bg text-on-status-running-bg"><span class="w-2 h-2 rounded-full bg-status-running"></span><span class="font-label text-label-sm tabular-nums">${up} running</span></span>` : ""}
          </div>
        </button>
        <button type="button" data-ver-src="${v}" title="Open the Odoo ${v} server code in Zed" class="btn-motion inline-flex items-center gap-gutter-2xs px-gutter-sm py-gutter-2xs rounded-full text-dark-on-surface-variant hover:text-dark-primary hover:bg-dark-surface-container">
          <span class="material-symbols-outlined text-body-md" aria-hidden="true">code</span><span class="font-label text-label-lg">Server code</span></button>
        <button type="button" data-ver-new="${v}" title="New Odoo ${v} instance" class="btn-motion inline-flex items-center gap-gutter-2xs px-gutter-sm py-gutter-2xs rounded-full text-dark-on-surface-variant hover:text-dark-primary hover:bg-dark-surface-container">
          <span class="material-symbols-outlined text-body-md" aria-hidden="true">add</span><span class="font-label text-label-lg">Instance</span></button>
        </div>
        ${isCol ? "" : `<div class="mt-gutter-xs flex flex-col gap-gutter-2xs">
          <div class="grid grid-cols-12 items-center gap-gutter-sm px-gutter-md py-gutter-2xs text-dark-outline">
            <span class="col-span-2 font-label text-label-sm uppercase">Instance</span>
            <span class="col-span-1 font-label text-label-sm uppercase">State</span>
            <span class="col-span-1 font-label text-label-sm uppercase">Port</span>
            <span class="col-span-3 font-label text-label-sm uppercase">Database</span>
            <span class="col-span-2 font-label text-label-sm uppercase">Uptime · Usage</span>
            <span class="col-span-3 font-label text-label-sm uppercase text-right">Controls</span>
          </div>
          ${items.map(rowHtml).join("")}
        </div>`}
      </section>`;
    });
    if (data.strays.length && !q && versionFilter === "all") {
      html += `<section class="rounded-lg border border-status-warning/40 bg-dark-surface-container-low/70 p-gutter-sm">
        <div class="px-gutter-sm py-gutter-xs flex items-center gap-gutter-sm">
          <span class="material-symbols-outlined text-body-md text-status-warning" aria-hidden="true">warning</span>
          <h2 class="font-headline text-headline-md">Unmanaged Odoo processes</h2>
          <span class="font-body text-body-sm text-dark-on-surface-variant">started outside odoo-cli (PyCharm, by hand…)</span>
        </div>
        ${data.strays.map((s) => `<div class="grid grid-cols-12 gap-gutter-sm px-gutter-md py-gutter-xs font-mono text-mono-sm">
          <span class="col-span-1">${esc(s.pid)}</span><span class="col-span-1 text-dark-on-surface-variant">${esc(s.cpu)}%</span>
          <span class="col-span-1 text-dark-on-surface-variant">${mb(s.mem)}</span><span class="col-span-9 truncate text-dark-on-surface-variant" title="${esc(s.cmd)}">${esc(s.cmd)}</span></div>`).join("")}
      </section>`;
    }
    $("version-groups-container").innerHTML = html;
    $("empty-state").hidden = shown > 0 || !data.instances.length;
    const allCol = data.versions.length && data.versions.every((v) => collapsed.has(v));
    $("toggle-all-icon").textContent = allCol ? "unfold_more" : "unfold_less";
    $("toggle-all-label").textContent = allCol ? "Expand all" : "Collapse all";
  }

  function render() {
    renderHeader();
    renderChart();
    renderFilters();
    renderGroups();
  }

  /* ------------------------------------------------------------ drawers */
  function openDrawer(id) { $(id).hidden = false; }
  function closeDrawer(id) { $(id).hidden = true; }
  document.querySelectorAll("[data-close]").forEach((b) => b.addEventListener("click", () => closeDrawer(b.dataset.close)));
  ["log-drawer-backdrop", "sql-drawer-backdrop", "cmd-palette-backdrop", "new-inst-backdrop", "add-ver-backdrop"].forEach((id) =>
    $(id).addEventListener("click", (e) => { if (e.target.id === id) closeDrawer(id); }));

  // logs
  let logTarget = null, logTimer = null;
  async function openLogs(r) {
    logTarget = r;
    $("log-drawer-title").textContent = `${r.inst} — Server Logs`;
    $("log-drawer-subtitle").textContent = `Odoo ${r.ver} · port ${r.port || "—"} · ${r.db || "no db"} (${r.pg})`;
    $("log-drawer-content").textContent = "loading…";
    openDrawer("log-drawer-backdrop");
    await refreshLog(true);
    clearInterval(logTimer);
    logTimer = setInterval(() => ($("log-drawer-backdrop").hidden ? clearInterval(logTimer) : refreshLog(false)), 2000);
  }
  async function refreshLog(first) {
    if (!logTarget) return;
    const j = await (await fetch(`/api/log?ver=${encodeURIComponent(logTarget.ver)}&inst=${encodeURIComponent(logTarget.inst)}`)).json();
    $("log-path").textContent = j.path ? `tail -n 400 ${j.path}` : "";
    const box = $("log-scroll");
    const atBottom = box.scrollTop + box.clientHeight >= box.scrollHeight - 40;
    $("log-drawer-content").innerHTML = esc(j.text || j.error || "").split("\n").map((l) =>
      / (ERROR|CRITICAL) /.test(l) ? `<span class="text-dark-error">${l}</span>`
        : / WARNING /.test(l) ? `<span class="text-status-warning">${l}</span>` : l).join("\n");
    if (first || ($("log-follow").checked && atBottom)) box.scrollTop = box.scrollHeight;
  }
  $("copy-logs-btn").addEventListener("click", async () => {
    await navigator.clipboard.writeText($("log-drawer-content").textContent);
    toast("Log copied");
  });

  // sql
  let sqlTarget = null, lastResult = null;
  const histKey = () => "sqlhist:" + sqlTarget.db;
  function loadHist() {
    const h = JSON.parse(localStorage[histKey()] || "[]");
    $("sql-hist").innerHTML = `<option value="">History (${h.length})…</option>`
      + h.map((s, i) => `<option value="${i}">${esc(s.replace(/\s+/g, " ").slice(0, 80))}</option>`).join("");
    return h;
  }
  function setWrite(on) {
    $("sql-write").checked = on;
    $("sql-write-lbl").className = "inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-2xs rounded-full border cursor-pointer "
      + (on ? "bg-dark-error-container text-dark-on-error-container border-dark-error/50" : "bg-dark-surface-container border-dark-outline-variant/70 text-dark-on-surface-variant");
  }
  function openSql(r) {
    sqlTarget = r;
    $("sql-title").textContent = r.db;
    $("sql-subtitle").textContent = `${r.pg} · ${nameOf(r)} · read-only unless "Allow changes" is ticked`;
    setWrite(false);
    $("sql-input").value = localStorage["sqllast:" + r.db] || "";
    $("sql-out").innerHTML = `<div class="p-gutter-lg font-body text-body-sm text-dark-on-surface-variant whitespace-pre-line">Read-only by default: SELECT runs, changes are refused by PostgreSQL.
Tick "Allow changes" to run UPDATE / INSERT / DELETE (asks before saving).
Up to 2000 rows are shown. With several statements, the last one's result is shown.</div>`;
    $("sql-status").textContent = ""; $("sql-copy").disabled = true;
    loadHist();
    openDrawer("sql-drawer-backdrop");
    $("sql-input").focus();
  }
  $("sql-snip").addEventListener("change", (e) => { if (e.target.value) { $("sql-input").value = e.target.value; e.target.value = ""; $("sql-input").focus(); } });
  $("sql-hist").addEventListener("change", (e) => { if (e.target.value !== "") $("sql-input").value = loadHist()[+e.target.value]; e.target.value = ""; $("sql-input").focus(); });
  $("sql-write").addEventListener("change", (e) => setWrite(e.target.checked));
  $("sql-input").addEventListener("keydown", (e) => { if ((e.metaKey || e.ctrlKey) && e.key === "Enter") { e.preventDefault(); runSql(); } });
  $("sql-run").addEventListener("click", runSql);

  async function runSql() {
    const sql = $("sql-input").value.trim();
    if (!sql || !sqlTarget) return;
    const write = $("sql-write").checked;
    if (write && !confirm(`Run this and SAVE the changes in database "${sqlTarget.db}" (${sqlTarget.pg})?\n\n${sql.slice(0, 400)}`)) return;
    localStorage["sqllast:" + sqlTarget.db] = sql;
    const h = loadHist().filter((s) => s !== sql); h.unshift(sql);
    localStorage[histKey()] = JSON.stringify(h.slice(0, 30)); loadHist();
    $("sql-run").disabled = true; $("sql-status").textContent = "running…";
    try { showResult(await post("/api/sql", { ver: sqlTarget.ver, inst: sqlTarget.inst, sql, write })); }
    catch (e) { showResult({ error: String(e) }); }
    finally { $("sql-run").disabled = false; }
  }
  function showResult(j) {
    lastResult = j;
    const out = $("sql-out");
    $("sql-copy").disabled = !(j.columns && j.columns.length);
    if (j.error) {
      out.innerHTML = `<pre class="p-gutter-lg font-mono text-mono-sm text-dark-error whitespace-pre-wrap">${esc(j.error)}</pre>`;
      $("sql-status").textContent = `error · ${j.ms ?? "?"} ms · nothing saved`;
      return;
    }
    const saved = j.write ? (j.committed ? " · changes SAVED" : "") : " · read-only";
    if (j.columns && j.columns.length) {
      const num = j.columns.map((_, c) => j.rows.length > 0 && j.rows.every((r) => r[c] == null || typeof r[c] === "number"));
      const td = "px-gutter-sm py-1 border-b border-r border-dark-outline-variant/50 max-w-md truncate align-top";
      out.innerHTML = `<table class="border-collapse font-mono text-mono-sm"><thead><tr>
          <th class="${td} sticky top-0 bg-dark-surface-container text-dark-outline text-left">#</th>
          ${j.columns.map((c) => `<th class="${td} sticky top-0 bg-dark-surface-container text-left text-dark-on-surface font-semibold">${esc(c)}</th>`).join("")}</tr></thead><tbody>`
        + j.rows.map((r, i) => `<tr class="hover:bg-dark-surface-container"><td class="${td} text-dark-outline">${i + 1}</td>${r.map((v, c) => v == null
            ? `<td class="${td} italic text-dark-outline">null</td>`
            : `<td class="${td} ${num[c] ? "text-right" : ""}" title="${esc(String(v).slice(0, 2000))}">${esc(v)}</td>`).join("")}</tr>`).join("")
        + `</tbody></table>`;
      $("sql-status").textContent = `${j.status} · ${j.rows.length} row${j.rows.length === 1 ? "" : "s"}${j.truncated ? " (first 2000 only)" : ""} · ${j.ms} ms${saved}`;
    } else {
      out.innerHTML = `<div class="p-gutter-lg font-mono text-mono-md whitespace-pre-wrap">${esc(j.status || "done")}${j.rowcount >= 0 ? ` (${j.rowcount} row(s) affected)` : ""}${j.notices && j.notices.length ? "\n\n" + esc(j.notices.join("\n")) : ""}</div>`;
      $("sql-status").textContent = `${j.ms} ms${saved}`;
    }
  }
  $("sql-copy").addEventListener("click", async () => {
    const j = lastResult; if (!j || !j.columns) return;
    const cell = (v) => (v == null ? "" : /[",\n]/.test(String(v)) ? `"${String(v).replace(/"/g, '""')}"` : String(v));
    await navigator.clipboard.writeText([j.columns, ...j.rows].map((r) => r.map(cell).join(",")).join("\n"));
    toast(`Copied ${j.rows.length} rows as CSV`);
  });


  /* ------------------------------------------------------------ new instance */
  let ni = { opts: null, picked: new Set(), pg: "" };
  const segBtn = (on) => "btn-motion px-gutter-sm py-gutter-2xs rounded-full font-label text-label-sm "
    + (on ? "bg-dark-primary-container text-dark-on-primary-container" : "text-dark-on-surface-variant hover:text-dark-on-surface");
  async function openNewInstance(ver) {
    const vers = [...data.versions].sort((a, b) => b - a);
    ver = ver || (versionFilter !== "all" ? versionFilter : vers[0]);
    $("ni-ver").innerHTML = vers.map((v) => `<option value="${v}" ${v === ver ? "selected" : ""}>Odoo ${v}</option>`).join("");
    $("ni-name").value = ""; $("ni-db").value = ""; $("ni-addons-filter").value = "";
    $("ni-error").hidden = true; $("ni-start").checked = false;
    openDrawer("new-inst-backdrop");
    $("ni-name").focus();
    await loadNiOptions(ver);
  }
  async function loadNiOptions(ver) {
    ni.picked = new Set(); ni.opts = null;
    $("ni-addons").innerHTML = `<p class="col-span-2 p-gutter-sm font-body text-body-sm text-dark-outline">loading…</p>`;
    const o = await (await fetch(`/api/options?ver=${encodeURIComponent(ver)}`, { cache: "no-store" })).json();
    if (o.error) { $("ni-error").hidden = false; $("ni-error").textContent = o.error; return; }
    ni.opts = o;
    const running = o.pg.filter((p) => p.running);
    ni.pg = (running.find((p) => p.ver === "18") || running[0] || o.pg[0] || {}).ver || "";
    $("ni-port").value = o.port || "";
    $("ni-addons-path").textContent = o.custom;
    renderNi();
  }
  function renderNi() {
    const o = ni.opts; if (!o) return;
    const f = $("ni-addons-filter").value.trim().toLowerCase();
    const list = o.addons.filter((a) => !f || a.toLowerCase().includes(f));
    $("ni-addons").innerHTML = list.length ? list.map((a) => `<label class="flex items-center gap-gutter-xs px-gutter-xs py-1 rounded-sm cursor-pointer hover:bg-dark-surface-container-high min-w-0">
        <input type="checkbox" data-addon="${esc(a)}" ${ni.picked.has(a) ? "checked" : ""} class="rounded bg-dark-surface-container-lowest border-dark-outline text-dark-primary-container focus:ring-dark-primary focus:ring-offset-0">
        <span class="font-mono text-mono-sm text-dark-on-surface truncate">${esc(a)}</span></label>`).join("")
      : `<p class="col-span-2 p-gutter-sm font-body text-body-sm text-dark-outline">No repo matches. Put it in custom_addons first.</p>`;
    $("ni-addons-count").textContent = `${ni.picked.size} picked · ${o.addons.length} repos`;
    $("ni-addons-chips").innerHTML = [...ni.picked].map((a) => `<span class="inline-flex items-center gap-gutter-2xs px-gutter-xs py-gutter-2xs rounded-full bg-dark-primary-container/40 text-dark-on-primary-container font-mono text-mono-sm">${esc(a)}<button type="button" data-unpick="${esc(a)}" aria-label="Remove ${esc(a)}" class="material-symbols-outlined text-body-sm leading-none">close</button></span>`).join("");
    $("ni-pg").innerHTML = o.pg.map((p) => `<button type="button" data-pg="${p.ver}" title="${p.running ? "running" : "not running - start it: postgres" + p.ver + " start"}" class="${segBtn(p.ver === ni.pg)}">PG${p.ver}${p.running ? "" : " ⚠"}</button>`).join("");
    const dbs = o.dbs[ni.pg] || [];
    $("ni-db-list").innerHTML = dbs.map((d) => `<option value="${esc(d)}">`).join("");
    niHints();
  }
  function niHints() {
    const o = ni.opts; if (!o) return;
    const ver = $("ni-ver").value, name = $("ni-name").value.trim(), db = $("ni-db").value.trim(), port = $("ni-port").value.trim();
    const dbs = o.dbs[ni.pg] || [];
    const taken = name && o.names.includes(name);
    $("ni-name-hint").textContent = taken ? `odoo${ver} @${name} already exists` : "letters, digits, - and _";
    $("ni-name-hint").className = "font-body text-body-sm " + (taken ? "text-dark-error" : "text-dark-outline");
    $("ni-db-hint").textContent = !db ? `${dbs.length} databases on PG${ni.pg} · leave empty to choose in the browser`
      : dbs.includes(db) ? `existing database on PG${ni.pg} · this instance will only show it`
      : `new database · Odoo creates it (with base) on the first start`;
    $("ni-port-hint").textContent = port === o.port ? "next free port, suggested" : "your port · checked when you create";
    const q = (x) => (/^[A-Za-z0-9_.\/,-]+$/.test(x) ? x : `'${x}'`);
    $("ni-cmd").textContent = `odoo${ver} new ${name || "<name>"}` + (ni.picked.size ? ` -a ${q([...ni.picked].join(","))}` : "")
      + (db ? ` -d ${q(db)}` : "") + (port ? ` -p ${port}` : "") + (ni.pg ? ` --pg ${ni.pg}` : "");
    $("ni-submit").disabled = !name || taken;
  }
  $("new-inst-btn").addEventListener("click", () => openNewInstance());
  $("ni-ver").addEventListener("change", (e) => loadNiOptions(e.target.value));
  ["ni-name", "ni-db", "ni-port"].forEach((id) => $(id).addEventListener("input", niHints));
  $("ni-addons-filter").addEventListener("input", renderNi);
  $("ni-addons").addEventListener("change", (e) => {
    const a = e.target.dataset.addon; if (!a) return;
    e.target.checked ? ni.picked.add(a) : ni.picked.delete(a); renderNi();
  });
  $("ni-addons-chips").addEventListener("click", (e) => { const a = e.target.dataset.unpick; if (a) { ni.picked.delete(a); renderNi(); } });
  $("ni-pg").addEventListener("click", (e) => { const b = e.target.closest("[data-pg]"); if (b) { ni.pg = b.dataset.pg; renderNi(); } });
  $("new-inst-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    const ver = $("ni-ver").value, name = $("ni-name").value.trim();
    $("ni-submit").disabled = true; $("ni-error").hidden = true;
    try {
      const j = await post("/api/instance/new", { ver, name, addons: [...ni.picked], db: $("ni-db").value.trim(), port: $("ni-port").value.trim(), pg: ni.pg });
      if (!j.ok) { $("ni-error").hidden = false; $("ni-error").textContent = (j.output || j.error || "failed").split("\n").slice(-8).join("\n"); return; }
      closeDrawer("new-inst-backdrop");
      toast(`Created odoo${ver} @${name}`);
      collapsed.delete(ver); localStorage.collapsed = JSON.stringify([...collapsed]);
      await load();
      if ($("ni-start").checked) act({ ver, inst: name }, "start");
    } finally { $("ni-submit").disabled = false; }
  });

  /* ------------------------------------------------------------ add version */
  let av = { found: [], pick: null, pg: "18", job: null };
  async function openAddVersion() {
    $("av-log").hidden = true; $("av-log").textContent = "";
    openDrawer("add-ver-backdrop");
    await scanVersions();
  }
  async function scanVersions() {
    $("av-found").innerHTML = `<p class="font-body text-body-sm text-dark-outline">scanning…</p>`;
    const j = await (await fetch("/api/newversions", { cache: "no-store" })).json();
    av.found = j.found.filter((f) => f.state === "new");
    av.ws = j.workspace;
    if (!av.pick || !av.found.some((f) => f.src === av.pick.src)) av.pick = av.found[0] || null;
    $("av-python").innerHTML = j.pythons.map((p) => `<option value="${p}">${p}</option>`).join("");
    const pgs = j.pg; av.pg = (pgs.find((p) => p.ver === "18") || pgs[0] || {}).ver || "";
    av.pgs = pgs;
    renderAv();
  }
  function renderAv() {
    $("av-found").innerHTML = av.found.length ? av.found.map((f) => `<label class="flex items-center gap-gutter-sm px-gutter-sm py-gutter-xs rounded-md border cursor-pointer ${av.pick && av.pick.src === f.src ? "border-dark-primary/60 bg-dark-surface-container-high" : "border-dark-outline-variant/60 hover:bg-dark-surface-container"}">
        <input type="radio" name="av-pick" value="${esc(f.src)}" ${av.pick && av.pick.src === f.src ? "checked" : ""} class="bg-dark-surface-container-lowest border-dark-outline text-dark-primary-container focus:ring-dark-primary">
        <span class="font-headline text-title-md text-dark-on-surface">Odoo ${esc(f.ver)}</span>
        <span class="font-mono text-mono-sm text-dark-on-surface-variant truncate">${esc(f.src.replace(av.ws + "/", ""))}</span></label>`).join("")
      : `<div class="rounded-md border border-dashed border-dark-outline-variant p-gutter-md font-body text-body-sm text-dark-on-surface-variant">
          No new Odoo server found. To add e.g. Odoo 21:<br>
          1. unpack the server source into <code class="font-mono text-mono-sm text-dark-on-surface">${esc(av.ws)}/odoo21/</code> (the folder holding odoo-bin)<br>
          2. press <b>Rescan</b> - or in a terminal: <code class="font-mono text-mono-sm text-dark-on-surface">odoo-version add 21</code></div>`;
    $("av-fields").hidden = !av.pick;
    $("av-submit").disabled = !av.pick || !!av.job;
    if (!av.pick) return;
    $("av-pg").innerHTML = (av.pgs || []).map((p) => `<button type="button" data-pg="${p.ver}" class="${segBtn(p.ver === av.pg)}">PG${p.ver}</button>`).join("");
    if (!$("av-port").dataset.touched) $("av-port").value = String(9000 + Number(av.pick.ver));
    avCmd();
  }
  function avCmd() {
    if (!av.pick) return;
    $("av-cmd").textContent = `odoo-version add ${av.pick.ver} --python ${$("av-python").value.split(".").slice(0, 2).join(".")} --pg ${av.pg} -p ${$("av-port").value}`;
  }
  $("add-version-btn").addEventListener("click", openAddVersion);
  $("av-rescan").addEventListener("click", scanVersions);
  $("av-found").addEventListener("change", (e) => { av.pick = av.found.find((f) => f.src === e.target.value) || null; $("av-port").dataset.touched = ""; renderAv(); });
  $("av-pg").addEventListener("click", (e) => { const b = e.target.closest("[data-pg]"); if (b) { av.pg = b.dataset.pg; renderAv(); } });
  $("av-python").addEventListener("change", avCmd);
  $("av-port").addEventListener("input", () => { $("av-port").dataset.touched = "1"; avCmd(); });
  $("add-ver-form").addEventListener("submit", async (e) => {
    e.preventDefault();
    if (!av.pick || av.job) return;
    const j = await post("/api/version/add", { ver: av.pick.ver, src: av.pick.src, python: $("av-python").value, pg: av.pg, port: $("av-port").value.trim() });
    if (!j.ok) return toast("Add version: " + (j.error || "failed"), true);
    av.job = j.job; $("av-submit").disabled = true; $("av-submit-label").textContent = "Working…";
    $("av-log").hidden = false; $("av-status").textContent = "creating venv and installing requirements - a few minutes";
    const ver = av.pick.ver;
    const tick = async () => {
      const s = await (await fetch("/api/job?id=" + av.job, { cache: "no-store" })).json();
      const box = $("av-log"); box.textContent = s.text || ""; box.scrollTop = box.scrollHeight;
      if (!s.done) return setTimeout(tick, 1500);
      av.job = null; $("av-submit-label").textContent = "Add version";
      if (s.rc === 0) { $("av-status").textContent = `Odoo ${ver} is ready - start it from its row`; toast(`Odoo ${ver} added`); await load(); scanVersions(); }
      else { $("av-status").textContent = `failed (exit ${s.rc}) - see the output above`; $("av-submit").disabled = false; }
    };
    tick();
  });

  /* ------------------------------------------------------------ zen */
  function setZen(on, fromUser) {
    isZen = on;
    localStorage.zen = on ? "1" : "";
    document.body.classList.toggle("zen-mode", on);
    $("zen-mode-btn").setAttribute("aria-pressed", String(on));
    $("zen-mode-icon").textContent = on ? "fullscreen_exit" : "fullscreen";
    $("zen-mode-label").textContent = on ? "Exit Zen" : "Zen";
    $("zen-mode-btn").className = "btn-motion btn-shimmer btn-zen-glow group inline-flex items-center gap-gutter-xs px-gutter-sm py-gutter-xs rounded-full border border-dark-primary/40 "
      + (on ? "bg-dark-primary-container text-dark-on-primary-container" : "bg-dark-surface-container text-dark-primary");
    if (!fromUser) return;
    const native = window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.native;
    if (native) { native.postMessage({ fullscreen: on }); return; }   // AdminOdoo app window
    try {
      if (on && !document.fullscreenElement) document.documentElement.requestFullscreen().catch(() => {});
      if (!on && document.fullscreenElement) document.exitFullscreen().catch(() => {});
    } catch (_) { /* not allowed */ }
  }
  $("zen-mode-btn").addEventListener("click", () => setZen(!isZen, true));
  // the app window went in / out of full screen (green button, ⌃⌘F, Esc): follow it
  window.__nativeFullscreen = (on) => { if (on !== isZen) setZen(on, false); };
  document.addEventListener("fullscreenchange", () => { if (!document.fullscreenElement && isZen) setZen(false, false); });

  /* ------------------------------------------------------------ palette */
  let palItems = [], palIndex = 0;
  function paletteItems(q) {
    const items = [
      { icon: isZen ? "fullscreen_exit" : "fullscreen", title: isZen ? "Exit full screen (Zen)" : "Full screen (Zen)", meta: "Z", run: () => setZen(!isZen, true) },
      { icon: "refresh", title: "Refresh now", meta: "", run: load },
      { icon: "stop_circle", title: "Stop all Odoo servers", meta: "asks first", run: stopAll },
      { icon: "add", title: "New instance", meta: "N", run: () => openNewInstance() },
      { icon: "new_releases", title: "Add Odoo version (e.g. 21)", meta: "", run: openAddVersion },
      ...[...data.versions].sort((a, b) => b - a).map((v) => ({ icon: "code", title: `Odoo ${v} server code in Zed`, meta: "server source", run: () => act({ ver: v, inst: "default" }, "src") })),
    ];
    const order = [...data.instances].sort((a, b) => (b.state !== "stopped") - (a.state !== "stopped") || b.ver - a.ver);
    for (const r of order) {
      const m = `:${r.port} · ${r.db || "no db"}`;
      if (r.state === "up") items.push({ icon: "arrow_outward", title: `Open ${label(r)} in browser`, meta: m, run: () => act(r, "open") });
      if (r.state !== "stopped") {
        items.push({ icon: "stop_circle", title: `Stop ${label(r)}`, meta: m, run: () => act(r, "stop") });
        items.push({ icon: "restart_alt", title: `Restart ${label(r)}`, meta: m, run: () => act(r, "restart") });
      } else items.push({ icon: "play_arrow", title: `Start ${label(r)}`, meta: m, run: () => act(r, "start") });
      items.push({ icon: "code", title: `Open ${label(r)} in Zed`, meta: "project repo", run: () => act(r, "zed") });
      if (r.db) items.push({ icon: "database", title: `SQL in ${r.db}`, meta: `${label(r)} · ${r.pg}`, run: () => act(r, "sql") });
      items.push({ icon: "terminal", title: `Logs of ${label(r)}`, meta: m, run: () => act(r, "logs") });
      if (r.db) items.push({ icon: "terminal", title: `Odoo shell of ${label(r)} in iTerm`, meta: m, run: () => act(r, "term") });
      if (r.db) items.push({ icon: "database", title: `psql of ${label(r)} in iTerm`, meta: `${r.db} · ${r.pg}`, run: () => act(r, "termsql") });
      items.push({ icon: "folder_open", title: `Terminal in ${label(r)} project`, meta: "zsh", run: () => act(r, "termcd") });
    }
    const words = q.trim().toLowerCase().split(/\s+/).filter(Boolean);
    return items.filter((it) => words.every((w) => `${it.title} ${it.meta} odoo${it.title.match(/Odoo (\d+)/)?.[1] || ""}`.toLowerCase().includes(w))).slice(0, 40);
  }
  function renderPalette() {
    palItems = paletteItems($("cmd-palette-input").value);
    palIndex = Math.min(palIndex, Math.max(0, palItems.length - 1));
    $("cmd-palette-list").innerHTML = palItems.length ? palItems.map((it, i) => `
      <button type="button" data-pal="${i}" class="w-full px-gutter-md py-gutter-xs rounded-md flex items-center justify-between gap-gutter-sm text-left transition-colors duration-state-change ${i === palIndex ? "bg-dark-surface-container-high" : "hover:bg-dark-surface-container-high"}">
        <span class="flex items-center gap-gutter-sm min-w-0">
          <span class="material-symbols-outlined text-body-md text-dark-primary" aria-hidden="true">${it.icon}</span>
          <span class="font-body text-body-sm text-dark-on-surface truncate">${esc(it.title)}</span>
        </span>
        <span class="font-mono text-mono-sm text-dark-on-surface-variant shrink-0">${esc(it.meta)}</span>
      </button>`).join("")
      : `<p class="px-gutter-md py-gutter-sm font-body text-body-sm text-dark-on-surface-variant">No matching command</p>`;
    const sel = $("cmd-palette-list").querySelector(`[data-pal="${palIndex}"]`);
    if (sel) sel.scrollIntoView({ block: "nearest" });
  }
  function openPalette() {
    openDrawer("cmd-palette-backdrop");
    $("cmd-palette-input").value = ""; palIndex = 0;
    renderPalette();
    $("cmd-palette-input").focus();
  }
  function runPal(i) {
    const it = palItems[i];
    closeDrawer("cmd-palette-backdrop");
    if (it) it.run();
  }
  $("cmd-palette-btn").addEventListener("click", openPalette);
  $("cmd-palette-input").addEventListener("input", () => { palIndex = 0; renderPalette(); });
  $("cmd-palette-input").addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown") { e.preventDefault(); palIndex = Math.min(palIndex + 1, palItems.length - 1); renderPalette(); }
    else if (e.key === "ArrowUp") { e.preventDefault(); palIndex = Math.max(palIndex - 1, 0); renderPalette(); }
    else if (e.key === "Enter") { e.preventDefault(); runPal(palIndex); }
  });
  $("cmd-palette-list").addEventListener("click", (e) => { const b = e.target.closest("[data-pal]"); if (b) runPal(+b.dataset.pal); });

  /* ------------------------------------------------------------ events */
  $("version-groups-container").addEventListener("click", (e) => {
    const vs = e.target.closest("[data-ver-src]");
    if (vs) return act({ ver: vs.dataset.verSrc, inst: "default" }, "src");
    const vn = e.target.closest("[data-ver-new]");
    if (vn) return openNewInstance(vn.dataset.verNew);
    const t = e.target.closest("[data-toggle-version]");
    if (t) {
      const v = t.dataset.toggleVersion;
      collapsed.has(v) ? collapsed.delete(v) : collapsed.add(v);
      localStorage.collapsed = JSON.stringify([...collapsed]);
      return renderGroups();
    }
    const b = e.target.closest("[data-action]");
    if (!b || b.disabled) return;
    const r = data.instances.find((x) => key(x) === b.dataset.k);
    if (r) act(r, b.dataset.action, b);
  });
  $("version-filters").addEventListener("click", (e) => {
    const b = e.target.closest("[data-version-filter]");
    if (!b) return;
    versionFilter = b.dataset.versionFilter; localStorage.versionFilter = versionFilter;
    renderFilters(); renderGroups();
  });
  $("toggle-all-groups").addEventListener("click", () => {
    const allCol = data.versions.every((v) => collapsed.has(v));
    collapsed.clear();
    if (!allCol) data.versions.forEach((v) => collapsed.add(v));
    localStorage.collapsed = JSON.stringify([...collapsed]);
    renderGroups();
  });
  document.querySelectorAll(".chart-range-btn").forEach((b) => b.addEventListener("click", () => {
    chartRange = b.dataset.chartRange; localStorage.chartRange = chartRange;
    $("usage-chart-bars").innerHTML = ""; renderChart();
  }));
  $("instance-search").addEventListener("input", (e) => { searchQuery = e.target.value; renderGroups(); });
  $("running-only-toggle").checked = runningOnly;
  $("running-only-toggle").addEventListener("change", (e) => { runningOnly = e.target.checked; localStorage.runningOnly = runningOnly ? "1" : ""; renderGroups(); });
  $("refresh-btn").addEventListener("click", () => {
    const i = $("refresh-icon"); i.classList.remove("animate-spin-once"); void i.offsetWidth; i.classList.add("animate-spin-once");
    load();
  });
  $("stop-all-btn").addEventListener("click", stopAll);

  document.addEventListener("keydown", (e) => {
    if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
      e.preventDefault();
      $("cmd-palette-backdrop").hidden ? openPalette() : closeDrawer("cmd-palette-backdrop");
      return;
    }
    if (e.key === "Escape" && $("port-menu")) { closePortMenu(); return; }
    if (e.key === "Escape") {
      for (const id of ["cmd-palette-backdrop", "new-inst-backdrop", "add-ver-backdrop", "sql-drawer-backdrop", "log-drawer-backdrop"])
        if (!$(id).hidden) { closeDrawer(id); return; }
      return;
    }
    const tag = (document.activeElement && document.activeElement.tagName) || "";
    if (["INPUT", "TEXTAREA", "SELECT"].includes(tag) || e.metaKey || e.ctrlKey || e.altKey) return;
    if (e.key.toLowerCase() === "z") setZen(!isZen, true);
    if (e.key.toLowerCase() === "n") { e.preventDefault(); openNewInstance(); }
    if (e.key === "/") { e.preventDefault(); $("instance-search").focus(); }
  });

  // heartbeat: lets "odooweb open" know a window is already open
  const cid = Math.random().toString(36).slice(2);
  const hello = () => fetch("/api/hello?id=" + cid).catch(() => {});
  hello(); setInterval(hello, 5000);
  addEventListener("pagehide", () => navigator.sendBeacon("/api/bye?id=" + cid));

  setZen(isZen, false);
  load().then(() => {
    // deep link: /#sql=19|7c opens the SQL console of odoo19 @7c
    const m = location.hash.match(/^#sql=(\d+)\|(.+)$/);
    const r = m && data.instances.find((x) => x.ver === m[1] && x.inst === decodeURIComponent(m[2]));
    if (r && r.db) openSql(r);
    if (location.hash === "#palette") openPalette();
    if (location.hash === "#new") openNewInstance();
    if (location.hash === "#addver") openAddVersion();
  });
  setInterval(() => {
    if (!document.hidden && $("sql-drawer-backdrop").hidden && $("cmd-palette-backdrop").hidden
        && $("new-inst-backdrop").hidden && $("add-ver-backdrop").hidden) load();
  }, 4000);
})();
