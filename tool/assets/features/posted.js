"use strict";
// Posted answers and solutions, and packages that stay with an Other-work folder (the buildout's
// Phase 2, "Posted and marks"; docs/posted.md). The server half is src/features/Posted.jl.
//
// - The Answer tab beside a script: an in-class activity's answer, released the day after its
//   class, set beside the group's script (its picks, and the values it submitted); or, beside a
//   working copy of a homework's posted solution, the posted file as posted, read only, with the
//   lines the copy has changed.
// - After a homework's deadline, Posted solution ▾ in its top bar: each question's posted solution
//   opens as a working copy (work/<item>/posted/), never the posted file itself. Submit is held off
//   on a copy. To do reads "HW 1: rehearse the posted solution" until the paper assessment.
// - On a class day once the answer is out, Answer in the top bar, and To do carries it that day.
// - Other work's Packages ▾: keep packages with the folder (its own environment), add one, or open
//   Julia there.
(() => {
  const P = window.T453posted = { texts: new Map(), rel: null, lastAdd: null };

  // ---------- what is released, from the course state (cstate.posted, cstate.otherenv) ----------
  const posted = () => (cstate && cstate.posted) || { answers: {}, solutions: {} };
  const answerOf = (m) => { const a = m && m.activity; return a && a.id ? posted().answers[a.id] || null : null; };
  const COPY = /^([a-z0-9]+)\/posted\/\1-([a-z0-9]+)-solution\.jl$/;      // as the items folder's own (itemRel)
  const copyRel = (item, q) => itemPath(item, "posted", item + "-" + q + "-solution.jl");
  function postedCopy(f) { const ir = f && itemRel(f.rel), x = ir && ir.match(COPY); return x ? { item: x[1], q: x[2] } : null; }
  function activityOfFile(f) {
    if (!f) return null;
    for (const m of meetings()) { const a = actOf(m); if (a && a.written && a.file === f.rel) return { m, a }; }
    return null;
  }
  // What the Answer tab holds for a script: a working copy's posted solution, or an activity's released answer.
  function answerKind(f) {
    const pc = postedCopy(f);
    if (pc) return Object.assign({ type: "posted" }, pc);
    const am = activityOfFile(f), ans = am && answerOf(am.m);
    return ans && ans.released ? { type: "activity", m: am.m, a: am.a, ans } : null;
  }
  // A question's short name and title, from the item's definition (work.json).
  function qInfo(item, q) {
    const def = workDef(item), x = def ? (def.questions || def.problems || []).find(d => d.id === q) : null;
    return { short: x ? x.short : q.toUpperCase(), title: x ? x.title : "" };
  }
  async function fetchText(key, path, body) {
    if (P.texts.has(key)) return P.texts.get(key);
    const r = (await api(path, body)).data || {};
    if (r.ok) P.texts.set(key, r);
    return r;
  }

  // ---------- the Answer tab ----------
  const panel = T453.registerPanel({ id: "answer", label: "Answer", icon: "check",
    title: "Answer: an in-class activity's released answer beside your group's script, or the posted solution a working copy came from",
    render: (pane) => renderAnswer(pane) });
  panel.tab.hidden = true;

  T453.onFile((f) => {
    const k = answerKind(f);
    panel.tab.hidden = !k;
    if (!panel.pane.hidden) {
      if (!k) showPanel(document.querySelector('#ptabs [data-p="problem"]').hidden ? "vars" : "problem");
      else if (f && f.rel !== P.rel) renderAnswer(panel.pane);
    }
    if (k && !P.hooked && typeof cm !== "undefined" && cm) {
      P.hooked = true;
      // A working copy's changes show against the posted file as they are typed.
      cm.on("change", () => {
        clearTimeout(P.timer);
        P.timer = setTimeout(() => { if (!panel.pane.hidden && postedCopy(file)) renderAnswer(panel.pane); }, 400);
      });
    }
  });
  // A working copy of a posted solution is for rehearsing, never submitted (T453.holdSubmit).
  T453.holdSubmit((f) => postedCopy(f) ? "A working copy of the posted solution, for rehearsing: it is not submitted." : "");

  async function renderAnswer(pane) {
    const f = file, k = answerKind(f);
    P.rel = f ? f.rel : null;
    pane.innerHTML = "";
    if (!k) {
      pane.appendChild(el("p", "empty", "Nothing is released for this script: an in-class activity's answer comes the day after class, and a homework's posted solution at its deadline."));
      return;
    }
    const box = el("div", "pa");
    pane.appendChild(box);
    if (k.type === "activity") await drawActivity(box, k, f);
    else await drawPosted(box, k, f);
  }

  // A number as the script shows it ("14.71", "1,234.5") agrees with the answer's to its decimals.
  function agrees(shown, v) {
    const s = String(shown || "").replace(/,/g, "").trim(), x = parseFloat(s);
    if (!/^-?[0-9.]+(e-?\d+)?$/i.test(s) || isNaN(x)) return null;
    const dec = (s.split("e")[0].split(".")[1] || "").length;
    return Math.abs(x - v) <= 0.5 * Math.pow(10, -dec) + 1e-9 * Math.abs(v);
  }
  const codeOf = (line) => line.replace(/\s+#.*$/, "").replace(/\s+/g, "");
  // The values the group submitted (submitted/<stamp>-<stem>-values.txt beside the activity), by line's code.
  async function submittedValues(k) {
    const st = k.a.path ? cstate.activities[k.a.path] : null, stamps = st ? st.submitted || [] : [];
    if (!stamps.length) return null;
    const stamp = stamps[stamps.length - 1], stem = k.a.file.split("/").pop().replace(/\.jl$/, "");
    const r = (await api("/api/view", { rel: dirOf(k.a.file) + "/submitted/" + stamp + "-" + stem + "-values.txt" })).data || {};
    if (!r.text) return null;
    const map = new Map();
    for (const ln of r.text.split("\n")) { const x = ln.match(/^\s*\d+ \| (.*?)  =>  (.*)$/); if (x) map.set(codeOf(x[1]), x[2].trim()); }
    return { stamp, map };
  }
  // Else the values beside the lines in this session, by line's code.
  function liveValues() {
    const map = new Map();
    for (const s of (typeof steps !== "undefined" ? steps : [])) {
      if (s.data || !s.handle) continue;
      const n = lineOf(s.handle);
      if (n >= 0) map.set(codeOf(cm.getLine(n)), s.short);
    }
    return map;
  }
  const cells = (tag, xs) => { const tr = el("tr"); for (const x of xs) { const c = el(tag); if (x instanceof Node) c.appendChild(x); else c.textContent = x; tr.appendChild(c); } return tr; };
  const verdict = (ok, bad) => el("span", ok === true ? "ok" : ok === false ? "bad" : "dim", ok === true ? "agrees" : ok === false ? bad : "not compared");

  async function drawActivity(box, k, f) {
    box.appendChild(el("div", "pa-head", "Released answer · " + (k.a.title || k.a.id)));
    box.appendChild(el("div", "pa-sub", "Released " + fmtDate(k.ans.on) + ", the day after class, and set beside your group's script."));
    const r = await fetchText("a:" + k.a.id, "/api/posted/answer", { id: k.a.id });
    if (file !== f) return;
    if (!r.ok) { box.appendChild(el("p", "empty", r.reason || "The answer could not be read.")); return; }
    const md = r.text;
    const picks = [...md.matchAll(/<!--\s*pick\s+(\S+)\s*=\s*([a-z])\s*-->/g)].map(x => ({ id: x[1], label: x[2] }));
    const values = [...md.matchAll(/<!--\s*value\s+(.+?)\s*=\s*([-0-9.eE]+)\s*-->/g)].map(x => ({ expr: x[1], v: Number(x[2]) }));
    if (picks.length) {
      const ptrs = parsePointers(), t = el("table", "pa-table");
      let agree = 0;
      t.appendChild(cells("th", ["Choice", "Your group's pick", "The answer", ""]));
      for (const p of picks) {
        const mine = ptrs.find(x => x.id === p.id), lab = mine && mine.pick ? mine.pick.label : null, ok = lab === p.label;
        if (ok) agree++;
        t.appendChild(cells("td", [p.id, lab ? "(" + lab + ")" : "not chosen", "(" + p.label + ")", verdict(ok, lab ? "differs" : "not chosen")]));
      }
      box.appendChild(el("h3", null, "The choices"));
      box.appendChild(el("div", "pa-sum " + (agree === picks.length ? "ok" : "bad"), agree + " of " + picks.length + " choices agree with the answer"));
      box.appendChild(t);
    }
    if (values.length) {
      const sub = await submittedValues(k);
      if (file !== f) return;
      const map = sub ? sub.map : liveValues(), t = el("table", "pa-table");
      t.appendChild(cells("th", ["Value", sub ? "As submitted" : "Your run", "The answer", ""]));
      let shown = 0;
      for (const v of values) {
        const mine = map.get(codeOf(v.expr)), ok = mine == null ? null : agrees(mine, v.v);
        if (mine != null) shown++;
        const code = el("code", null, v.expr);
        t.appendChild(cells("td", [code, mine == null ? "–" : mine, String(Math.round(v.v * 1e4) / 1e4), verdict(ok, "differs")]));
      }
      box.appendChild(el("h3", null, "The values"));
      box.appendChild(el("div", "pa-sub", sub ? "Your group's values as submitted " + stampText(sub.stamp) + "." : shown ? "Your values from this session's run." : kb("Not submitted and not yet run here: run the file (F5) to set your values beside the answer's.")));
      box.appendChild(t);
    }
    box.appendChild(el("h3", null, "The answer"));
    box.appendChild(mdBox(md, "pa-md"));
  }

  // Lines of the posted file against the copy's: same, changed (a posted line and its new form),
  // removed or added, by the longest common run of lines.
  function lineDiff(a, b) {
    const n = a.length, m = b.length, L = Array.from({ length: n + 1 }, () => new Int32Array(m + 1));
    for (let i = n - 1; i >= 0; i--) for (let j = m - 1; j >= 0; j--) L[i][j] = a[i] === b[j] ? L[i + 1][j + 1] + 1 : Math.max(L[i + 1][j], L[i][j + 1]);
    const out = [];
    let i = 0, j = 0;
    while (i < n || j < m) {
      if (i < n && j < m && a[i] === b[j]) { out.push({ op: "same", a: a[i], i, j }); i++; j++; }
      else if (i < n && j < m && L[i + 1][j] === L[i][j + 1] && L[i + 1][j + 1] === L[i][j]) { out.push({ op: "chg", a: a[i], b: b[j], i, j }); i++; j++; }
      else if (j < m && (i >= n || L[i][j + 1] >= L[i + 1][j])) { out.push({ op: "add", b: b[j], j }); j++; }
      else { out.push({ op: "del", a: a[i], i }); i++; }
    }
    return out;
  }

  async function drawPosted(box, k, f) {
    const it = workItems().get(k.item), qi = qInfo(k.item, k.q), label = (it ? it.label : k.item) + " " + qi.short;
    box.appendChild(el("div", "pa-head", "The posted solution · " + label + (qi.title ? ": " + qi.title : "")));
    const r = await fetchText("s:" + k.item + "/" + k.q, "/api/posted/file", { item: k.item, q: k.q });
    if (file !== f) return;
    if (!r.ok) { box.appendChild(el("p", "empty", r.reason || "The posted solution could not be read.")); return; }
    const at = r.at ? fmtDate(r.at.slice(0, 10)) + ", " + (+r.at.slice(11, 13) % 12 || 12) + ":" + r.at.slice(14, 16) + (+r.at.slice(11, 13) < 12 ? " am" : " pm") : "";
    box.appendChild(el("div", "pa-sub", "As posted" + (at ? " at the deadline, " + at : "") + "; read only. The script beside it is your working copy (" + dirOf(f.rel) + "/): change a number and run it to rehearse the paper item's question."));
    const d = lineDiff(r.text.replace(/\n$/, "").split("\n"), cm.getValue().replace(/\n$/, "").split("\n"));
    const changed = d.filter(x => x.op !== "same");
    const lines = [...new Set(changed.map(x => (x.j != null ? x.j : x.i) + 1))];
    box.appendChild(el("div", "pa-sum " + (changed.length ? "chg" : "ok"), changed.length
      ? "Your copy differs from it on " + lines.length + (lines.length === 1 ? " line" : " lines") + " (line " + lines.join(", ") + " of your copy)."
      : "Your copy is as posted."));
    const list = el("div", "pa-code");
    for (const x of d) {
      if (x.op === "add") { const row = el("div", "pl add"); row.append(el("span", "n", "+"), highlighted("span", x.b, "c")); row.title = "Added in your copy"; list.appendChild(row); continue; }
      const row = el("div", "pl" + (x.op === "same" ? "" : " " + x.op));
      row.append(el("span", "n", String(x.i + 1)), highlighted("span", x.a, "c"));
      if (x.op === "del") row.title = "Not in your copy";
      list.appendChild(row);
      if (x.op === "chg") { const y = el("div", "pl yours"); y.append(el("span", "n", "yours"), highlighted("span", x.b, "c")); list.appendChild(y); }
    }
    box.appendChild(list);
  }

  // ---------- opening an answer or a posted solution ----------
  async function openAnswer(m, how) {
    await go("meeting", "inclass", how, m);
    if (file && answerKind(file)) { showPanel("answer", how); track("posted-answer", { activity: m.activity && m.activity.id, how }); }
  }
  async function openPosted(item, q, how) {
    const r = (await api("/api/posted/copy", { item, q })).data || {};
    if (!r.ok) { toast(r.reason || "The posted solution could not be opened."); return false; }
    track("posted-copy", { item, q, made: !!r.made, how });
    await loadCourse();
    if (!(await openFile(r.rel, how))) return false;
    syncViewToFile();
    if (r.made) toast("A working copy of the posted solution, in " + dirOf(r.rel) + "/: change a number and run it. The posted file stays as posted; the Answer tab shows it.");
    return true;
  }
  P.openAnswer = openAnswer; P.openPosted = openPosted;

  // ---------- the top bar ----------
  // A class day, once its activity's answer is out: Answer opens the activity at its Answer tab.
  T453.registerPlaceItem({ id: "posted-answer", order: 35, places: ["class"], render(p, bar) {
    const m = p.m, r = m && actRelease(m), ans = answerOf(m);
    if (!r || !r.released || !ans || !ans.released) return;
    bar.item("Answer", false, () => openAnswer(m, "bar"), "The in-class activity's answer, released " + fmtDate(ans.on) + ": beside your group's script, in its Answer tab", null, "answer");
  } });
  // An assignment past its deadline: Posted solution ▾, each question's as a working copy.
  T453.registerPlaceItem({ id: "posted-solutions", order: 20, places: ["work"], render(p, bar) {
    const it = p.it, s = it ? posted().solutions[it.id] : null;
    if (!s || !s.open) return;
    const open = s.questions.find(q => bar.scriptOn(copyRel(it.id, q)));
    const rows = () => [{ head: it.label + "'s posted solutions: each opens as a working copy, yours to change and run" },
      ...s.questions.map(q => { const qi = qInfo(it.id, q);
        return { label: qi.short + (qi.title ? ". " + qi.title : ""), sub: s.copies[q] ? "your copy" : "a new copy", on: q === open, act: () => openPosted(it.id, q, "bar") }; })];
    bar.menu(open ? "Posted " + qInfo(it.id, open).short : "Posted solution", !!open, rows,
             it.label + "'s posted solutions, after the deadline: each opens as a working copy in " + itemPath(it.id, "posted") + "/, never the posted file itself", "posted" + (open ? " code" : ""), "posted");
  } });

  // ---------- To do ----------
  T453.registerTodo(({ today }) => {
    const out = [], st = posted();
    for (const m of meetings()) {
      const ans = answerOf(m), r = ans && actRelease(m);
      if (ans && ans.released && ans.on === today && r && r.released)
        out.push({ date: today, label: "In class " + mShort(m) + ": answer released", when: "since today", fresh: true, inclass: m.date, note: "answer released today", act: () => openAnswer(m, "todo") });
    }
    for (const [id, s] of Object.entries(st.solutions || {})) {
      if (!s.open || !s.assessed || today > s.assessed) continue;
      const it = workItems().get(id);
      out.push({ date: s.assessed, label: (it ? it.label : id) + ": rehearse the posted solution", when: "before class", work: id, note: "rehearse the posted solution",
                 act: async () => { await go("work", "overview", "todo", null, id); const b = document.querySelector("#place .pit.posted"); if (b) b.click(); } });
    }
    return out;
  });

  // ---------- Other work: packages that stay with the folder ----------
  // The script in front, if it is in Other work, takes the folder's environment at once; its Julia
  // starts again, so its cells are out of date and Run cell runs those above it first.
  function syncFileEnv() {
    const e = cstate.otherenv;
    if (!file || !isOtherRel(file.rel) || !e || !e.own || !cstate.other) return;
    Object.assign(file, { envkind: "folder", environment: cstate.other.root, envfolder: cstate.other.root });
    markStale(0);
    renderValues();
    updateCtx();
  }
  async function keepPackages(how) {
    const r = (await api("/api/otherenv/keep", {})).data || {};
    if (!r.ok) { toast(r.reason || "The folder's environment could not be made."); return false; }
    track("otherenv-keep", { made: !!r.made, how });
    await loadCourse();
    syncFileEnv();
    renderPlace();
    if (view.top === "other" && view.item === "overview") go("other", "overview");
    logEntry("ok", cstate.other.name + " now keeps its own packages: its scripts run in its own environment (" + cstate.other.root + "/Project.toml), a copy of the course's, from their next run. Packages ▾ adds one; the course's environment stays as it is.");
    return true;
  }
  function addPackagePop(anchor) {
    closePop();
    const o = cstate.other, pop = el("div", "pop form pa-add");
    pop.appendChild(el("h4", null, "Add a package to " + o.name));
    pop.appendChild(el("p", null, "It goes in the folder's own environment (" + o.root + "/Project.toml) and stays there: its scripts here can load it; the course's environment is not changed. A large package can take a few minutes to download and compile."));
    const name = el("input"); name.type = "text"; name.placeholder = "A package's name, such as Primes";
    pop.append(el("label", null, "Package"), name);
    const err = el("div", "err"); err.hidden = true;
    const wait = el("p", "pa-wait"); wait.hidden = true;
    pop.append(err, wait);
    const btns = el("div", "btns"), cancel = el("button", null, "Cancel"), add = el("button", "go", "Add");
    cancel.addEventListener("click", closePop);
    const run = async () => {
      const n = name.value.trim();
      if (!n) return;
      add.disabled = true; err.hidden = true; wait.hidden = false;
      wait.textContent = "Adding " + n + " to " + o.name + "'s environment…";
      const r = (await api("/api/otherenv/add", { name: n })).data || {};
      P.lastAdd = r;
      track("otherenv-add", { name: n, ok: !!r.ok });
      if (!r.ok) { add.disabled = false; wait.hidden = true; err.textContent = r.reason || "Pkg could not add it."; err.hidden = false; return; }
      closePop();
      await loadCourse();
      syncFileEnv();
      renderPlace();
      logEntry("ok", r.name + " is kept with " + o.name + ": “using " + r.name + "” works in its scripts from their next run (each restarts its Julia). The course's environment is as it was.");
      toast(r.name + " added to " + o.name + "'s own environment.");
    };
    add.addEventListener("click", run);
    name.addEventListener("keydown", (e) => { if (e.key === "Enter") run(); });
    btns.append(cancel, add);
    pop.appendChild(btns);
    const r = anchor.getBoundingClientRect();
    place(pop, r.left, r.bottom + 4);
    name.focus();
  }
  T453.registerPlaceItem({ id: "otherenv", order: 90, places: ["other"], render(p, bar) {
    if (!p.o) return;
    const rows = (b) => {
      const e = cstate.otherenv || { own: false, packages: [], added: [] };
      if (!e.own) return [{ head: "Packages for " + p.o.name },
        { label: "Keep packages with this folder", sub: "its own environment", act: () => keepPackages("packages") },
        { label: "Until then: the course's environment", off: true }];
      return [{ head: p.o.name + "'s own environment: a copy of the course's" },
        ...(e.added.length ? e.added.map(n => ({ label: n, code: true, sub: "added here", off: true })) : [{ label: "No packages added yet", off: true }]),
        "-",
        { label: "Add a package…", sub: "kept with " + p.o.name, act: () => addPackagePop(placeAnchor(b)) },
        { label: "Open Julia here", sub: "] add keeps a package here too", act: () => openJuliaHere(OTHERW, "packages") }];
    };
    const e = cstate.otherenv;
    bar.menu("Packages", false, rows, e && e.own ? p.o.name + " keeps its own packages, in its own environment" : "Keep packages with this folder: give it an environment of its own", "packages", "packages");
  } });
})();
