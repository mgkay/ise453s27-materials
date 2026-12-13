"use strict";
// The agent question's workbench (W5, W13; deep dive Secs. 9 and 18): its own page, reached from
// the assignment's top bar ("Q4 workbench", after its questions) and from ⋯ beside the agent
// question's script. The student's sections (name, relation, concept from the keyword skeleton,
// three checks) on the left are saved as typed into work/<item>/<item>-<q>.md; Claude's draft on
// the right is read from <item>-<q>-claude.md and the script's cells marked "(Claude's draft)",
// which Claude Code writes through the course plugin, and is shown as it changes. Each check's
// prediction is saved before its result is shown (the server holds the gate). Submit stage k sends
// the files with Git.submit; the release of stage k's reference and the next stage is read from
// released/. src/features/Workbench.jl is the server half; docs/workbench.md the whole.
(function () {
  const WB = { host: "hw", key: "", item: null, q: null, st: null, box: null, timer: null, stamp: "", relstamp: "", saveT: null, saving: null, polls: 0, busy: false };
  window.WB = WB;
  // A workbench is (host, key): "hw" with item and q (the view item "hw1/q4"), or "ica" with the
  // activity's script (the view item "ica:<key>"); every call sends the ids its host takes.
  const ids = () => WB.host === "ica" ? { host: "ica", key: WB.key } : { item: WB.item, q: WB.q };
  const wbApi = (what, extra) => api("/api/workbench/" + what, Object.assign(ids(), extra || {}));
  const shiftHeads = (md) => WB.host === "ica" ? String(md).replace(/^(#{1,4})(?=\s)/gm, "##$1") : md;     // # to ###, ## to ####: under the page's own headings
  const shown = () => view.top === "workbench" && WB.box && !WB.box.hidden;
  const agentQs = (def) => ((def && def.questions) || []).filter(q => q.kind === "agent");
  const hm = (iso) => { if (!iso) return ""; const d = new Date(iso); return isNaN(d) ? iso : d.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" }); };
  async function openWorkbench(item, q, how) { await go("workbench", item + "/" + q, how || "workbench", null, item); }
  window.openWorkbench = openWorkbench;

  // ---------- the view ----------
  WB.box = T453.registerView({
    top: "workbench",
    // The top bar shows the assignment (its questions, this page's pill filled): see placeNow's seam.
    place(item) {
      if (String(item || "").startsWith("ica:")) { const lec = curMeeting && curMeeting.lecture ? curMeeting.lecture.id : null; return { kind: "class", lec, lr: lec ? lecById(lec) : null, m: curMeeting }; }
      const id = String(item || "").split("/")[0]; return id && workItems().get(id) ? { kind: "work", it: workItems().get(id), def: workDef(id) } : null; },
    title(item) { if (String(item).startsWith("ica:")) { const a = actOf(curMeeting); return (a ? a.title : "In-class activity") + " workbench"; }
      const [id, q] = String(item || "").split("/"); const d = (agentQs(workDef(id)).find(x => x.id === q)) || {}; return workLabel(id) + " " + (d.short || q) + " workbench"; },
    async render(item, box, how) {
      if (String(item || "").startsWith("ica:")) { WB.host = "ica"; WB.key = String(item).slice(4); WB.item = null; WB.q = null; }
      else { const [id, q] = String(item || "").split("/"); WB.host = "hw"; WB.key = ""; WB.item = id; WB.q = q; }
      WB.stamp = ""; WB.relstamp = ""; WB.polls = 0;
      box.innerHTML = "";
      box.appendChild(el("p", "empty", "Opening the workbench…"));
      await load(true);
      startPoll();
    },
  });

  // ---------- the link to Claude Code (assets/features/link.js, docs/link-ui.md) ----------
  // The place names the question's script, which the link reports as the one in front while the
  // workbench is shown, so the reach (an agent question's 5) and the course tools follow the
  // question here. Once every stage is submitted the question is closed: the course tools answer
  // "closed" until the student leaves the workbench.
  WB.closed = false;
  function linkClosed(flag) { const L = T453.link; if (!L || WB.closed === flag) return; WB.closed = flag; L.setClosed(flag); }
  if (T453.link) {
    T453.link.places.workbench = (item) => {
      if (String(item || "").startsWith("ica:")) {
        const s = WB.st && WB.host === "ica" && WB.key === String(item).slice(4) ? WB.st : null;
        return { kind: "workbench", id: String(item), title: (s ? s.title : "In-class activity") + " workbench", script: s && s.started ? s.files.script : "" };
      }
      const [id, q] = String(item || "").split("/"), s = WB.st && WB.item === id && WB.q === q ? WB.st : null;
      return { kind: "workbench", id: String(item || ""), title: workLabel(id) + ", " + (s ? s.short : q) + " workbench",
               script: s && s.started ? s.files.script : "" };
    };
    setInterval(() => { if (WB.closed && view.top !== "workbench") linkClosed(false); }, 600);
  }

  // WB.seq counts the page's own loads and submits; a poll that began before one is stale and is dropped
  // (a poll answered mid-Submit once redrew the page with the record's stage and not yet its release).
  WB.seq = 0;
  async function load(update) {
    WB.seq++;
    const r = await wbApi("state", { update: !!update });
    if (!r.data || !r.data.ok) { WB.box.innerHTML = ""; WB.box.appendChild(el("p", "empty", (r.data && r.data.reason) || "The workbench could not be opened.")); return null; }
    WB.st = r.data;
    draw();
    if (shown()) linkClosed(!!(r.data.stage && r.data.stage.done));
    return r.data;
  }

  // ---------- drawing ----------
  const field = (label, input, hint) => { const f = el("label", "wb-field"); f.append(el("span", "wb-lab", label), input); if (hint) f.appendChild(el("span", "wb-hint", hint)); return f; };
  const SKELETON = "**minimize:** \n**solve for:**\n(a) \n**subject to:**\n(a) name: \n**assumptions:**\n(a) ";
  function draw() {
    const s = WB.st, box = WB.box, was = box.querySelector(".page"), top = was ? was.scrollTop : 0;
    box.innerHTML = "";
    const pg = el("div", "page"), page = el("div", "inner wide wb");
    pg.appendChild(page);
    box.appendChild(pg);
    requestAnimationFrame(() => { pg.scrollTop = top; });
    // The head: the question, its stage and Submit, and which file is whose.
    const head = el("div", "wb-head");
    const ica = WB.host === "ica";
    head.append(el("div", "kicker", ica ? "In-class activity" : s.label + " · agent question · AI 5: the agent writes and runs the code; the model, the predictions and the checks are yours"),
                el("h1", null, ica ? s.title : s.short + ". " + s.title));
    if (!s.started && ica) { head.appendChild(el("p", null, s.why || "The activity is not released yet.")); page.appendChild(head); return; }
    if (!s.started) {
      const b = el("button", "wb-go", "Start " + s.short);
      b.addEventListener("click", async () => { const r = await api("/api/work-start", { item: WB.item, q: WB.q }); if (!r.data.ok) { toast(r.data.reason || "Could not start it."); return; } await loadCourse(); await load(false); });
      head.append(el("p", null, s.short + " is not started: Start releases its script and its first stage into " + itemPath(WB.item) + "/."), b);
      page.appendChild(head);
      return;
    }
    head.appendChild(stageBar());
    const files = el("div", "wb-files");
    files.append(el("span", "wb-own mine", "Yours"), el("code", null, s.files.mine), el("span", "wb-sep", "·"),
                 el("span", "wb-own claude", "Claude's"), el("code", null, s.files.claude), document.createTextNode(" and the script's cells marked “(Claude's draft)” "),
                 el("span", "wb-sep", "·"), el("span", "wb-own rec", "The record"), el("code", null, s.files.record));
    const open = el("button", "plain", "Open the script");
    open.title = s.files.script + ": run it, read it, or edit your own cells";
    open.addEventListener("click", () => ica ? go("meeting", "inclass", "script", curMeeting) : openQuestion(WB.item, WB.q));
    files.appendChild(open);
    head.appendChild(files);
    page.appendChild(head);
    page.appendChild(releasedBox());
    const cols = el("div", "wb-cols");
    const mine = el("section", "wb-mine"), cl = el("section", "wb-claude");
    cols.append(mine, cl);
    page.appendChild(cols);
    drawMine(mine);
    drawClaude(cl);
    const ck = el("section", "wb-checks");
    page.appendChild(ck);
    drawChecks(ck);
  }

  function stageBar() {
    const s = WB.st, g = s.stage, bar = el("div", "wb-stage");
    if (g.done) bar.append(el("b", null, "All " + g.n + " stages submitted. "), document.createTextNode("Each stage's reference is under it, below."));
    else {
      bar.append(el("b", null, "Stage " + g.next + " of " + g.n + ". "));
      if (g.waiting) {
        bar.appendChild(document.createTextNode("Submitted; waiting for the release of stage " + g.next + "'s reference" + (g.next < g.n ? " and stage " + (g.next + 1) : "") + ". The dashboard looks for it every few seconds. "));
        const b = el("button", "plain", "Look now");
        b.addEventListener("click", () => load(true));
        bar.appendChild(b);
      } else {
        const miss = g.next === 1 ? s.missing1 : [];
        bar.appendChild(document.createTextNode(g.next === 1 ? "The model, before any data: name it, its relation and its concept, then submit to receive the data. "
          : "Submit stage " + g.next + " when its own work is here: the script's code changed for this stage, and " + Math.min(g.next, s.checks) + " checks done since the data arrived, each predicted before it ran and given a verdict. "));
        const b = el("button", "wb-go", "Submit stage " + g.next);
        b.id = "wb-submit";
        b.disabled = miss.length > 0;
        b.title = miss.length ? "Before stage 1 is sent: " + miss.join(" ") : "Send " + s.files.script.split("/").pop() + ", your words and Claude's draft (Git), and receive stage " + g.next + "'s reference" + (g.next < g.n ? " with stage " + (g.next + 1) : "");
        b.addEventListener("click", submitStage);
        bar.appendChild(b);
        if (miss.length) { const ul = el("ul", "wb-miss"); for (const m of miss) ul.appendChild(el("li", null, m)); bar.appendChild(ul); }
      }
    }
    const sent = (s.record.stages || []).map(x => "stage " + x.k + " sent " + hm(x.at) + (x.pushed ? "" : x.kind === "not_a_repo" ? " (kept here: no repository)" : " (not on GitHub: " + x.kind + ")"));
    if (sent.length) bar.appendChild(el("div", "wb-sent", sent.join(" · ")));
    return bar;
  }

  function releasedBox() {
    const s = WB.st, d = el("details", "wb-released");
    d.open = !s.stage.done;
    const last = s.released.filter(x => !x.ref).pop();
    d.appendChild(el("summary", null, "Released: " + (s.released.map(x => x.ref ? "reference " + x.k : "stage " + x.k).join(", ") || "nothing yet") + (last ? " (read from released/)" : "")));
    for (const x of s.released) { const b = mdBox(shiftHeads(x.md), "released" + (x.ref ? " ref" : "")); b.dataset.name = x.name; d.appendChild(b); }
    WB.relstamp = s.released.map(x => x.name).join(",");
    return d;
  }

  // The student's sections: saved as typed (a moment after the typing stops).
  function drawMine(sec) {
    const s = WB.st, m = s.mine;
    const h = el("h2", null, "Yours");
    const sv = el("span", "wb-saved", s.has_mine ? "Saved" : ""); sv.id = "wb-saved";
    h.appendChild(sv);
    sec.appendChild(h);
    sec.appendChild(el("p", "wb-note", "Your own words, saved into " + s.files.mine.split("/").pop() + " as you type. Claude reads them and does not edit them."));
    const name = el("input"); name.id = "wb-name"; name.value = m.name; name.placeholder = "A name for the model";
    sec.appendChild(field("1. Name", name));
    // The relation to a lecture model: the models of the lectures the assignment covers.
    const base = el("select"); base.id = "wb-base";
    const it = workItems().get(WB.item), cov = s.host === "ica" ? s.bases : it ? parseScope(it.scope) : [];
    const opts = [["", "The lecture model it starts from…"]];
    for (const lec of cov) {
      const num = (v) => parseInt(String(v.label).replace(/\D+/g, ""), 10) || 0;
      for (const [a, v] of Object.entries((lectures.xref || {})[lec] || {}).filter(([, v]) => v.word === "Model").sort((x, y) => num(x[1]) - num(y[1])))
        opts.push(["Lecture " + lec + ", " + String(v.label).replace(/ /g, " ") + (v.name ? ": " + v.name : ""), null, lec, a]);
    }
    opts.push(["Another model or equation of a lecture (say which below)"], ["None: a new model"]);
    if (m.base && !opts.some(o => o[0] === m.base)) opts.splice(1, 0, [m.base]);
    for (const [v, t, lec, a] of opts) { const o = el("option", null, t || v); o.value = v; if (lec) { o.dataset.lec = lec; o.dataset.a = a; } base.appendChild(o); }
    base.value = m.base;
    const kind = el("select"); kind.id = "wb-kind";
    for (const k of ["", ...s.kinds]) { const o = el("option", null, k || "How it relates…"); o.value = k; kind.appendChild(o); }
    kind.value = m.kind;
    const read = el("button", "plain", "Read it ↗");
    read.title = "The base model in its lecture";
    read.addEventListener("click", () => { const o = base.selectedOptions[0]; if (o && o.dataset.lec) openLecture(o.dataset.lec, o.dataset.a, "workbench"); else toast("Pick a lecture model first."); });
    const rel = el("textarea"); rel.id = "wb-relation"; rel.rows = 2; rel.value = m.relation; rel.placeholder = "In a sentence: what it keeps of the base model, and what it changes";
    const rrow = el("div", "wb-row"); rrow.append(base, kind, read);
    const rf = el("div", "wb-field");
    rf.append(el("span", "wb-lab", "2. Its relation to a lecture model"), rrow, rel,
              el("span", "wb-hint", "uses (as it stands), special case, generalization, restriction, relaxation, variant, or new"));
    sec.appendChild(rf);
    // The concept, from the keyword skeleton.
    const con = el("textarea"); con.id = "wb-concept"; con.rows = 10; con.spellcheck = false;
    con.value = m.concept || SKELETON;
    const cf = field("3. The concept", con, "The model format's keywords: keep minimize or maximize (or neither), solve for, subject to (each constraint named: “(a) cycle time: …”), return for a model that decides nothing, and assumptions, lettered, always (none if none).");
    const status = el("div", "wb-cstat"); status.id = "wb-cstat";
    cf.appendChild(status);
    sec.appendChild(cf);
    drawConcept(status, s.concept);
    for (const x of [name, rel, con]) x.addEventListener("input", saveSoon);
    for (const x of [base, kind]) x.addEventListener("change", saveSoon);
  }
  function drawConcept(box, c) {
    box.innerHTML = "";
    if (!c) return;
    const named = c.constraints.filter(x => x.name).map(x => "(" + x.letter + ") " + x.name), as = c.assumptions.map(a => "(" + a.letter + ")");
    box.appendChild(el("div", "wb-ok", "Keywords: " + (c.keywords.join(", ") || "none yet") + (named.length ? " · constraints: " + named.join(", ") : "") + (as.length ? " · assumptions " + as.join(" ") : "")));
    for (const p of c.problems) box.appendChild(el("div", "wb-warn", p));
  }

  function fields() {
    const v = (id) => { const x = $(id); return x ? x.value : undefined; };
    const checks = Array.from({ length: WB.st ? WB.st.checks : 3 }, (_, i) => i + 1).map(k => ({ name: v("wb-c" + k + "-name"), tests: v("wb-c" + k + "-tests"), run: v("wb-c" + k + "-run"), verdict: v("wb-c" + k + "-verdict") }));
    const concept = v("wb-concept");
    return { name: v("wb-name"), base: v("wb-base"), kind: v("wb-kind"), relation: v("wb-relation"), concept: concept === SKELETON ? "" : concept, checks };
  }
  function saveSoon() { clearTimeout(WB.saveT); WB.saveT = setTimeout(saveNowWB, 600); }
  async function saveNowWB() {
    clearTimeout(WB.saveT); WB.saveT = null;
    if (!WB.item && !WB.key) return;
    const p = WB.saving = wbApi("save", { fields: fields() });
    const r = await p;
    if (WB.saving === p) WB.saving = null;
    if (r.data && r.data.ok) {
      WB.st.concept = r.data.concept; WB.st.missing1 = r.data.missing1;
      const cs = $("wb-cstat"); if (cs) drawConcept(cs, r.data.concept);
      const sb = $("wb-submit"); if (sb && WB.st.stage.next === 1) { sb.disabled = r.data.missing1.length > 0; sb.title = r.data.missing1.length ? "Before stage 1 is sent: " + r.data.missing1.join(" ") : "Send stage 1"; const ul = sb.parentNode.querySelector(".wb-miss"); if (ul && !r.data.missing1.length) ul.remove(); }
      const st = $("wb-saved"); if (st) st.textContent = "Saved " + now();
    }
    return r;
  }
  async function flush() { if (WB.saveT) await saveNowWB(); else if (WB.saving) await WB.saving; }
  WB.flush = flush;

  // Claude's draft: its file (the formulation, its questions) and the script's cells marked as
  // Claude's, with where each constraint name and assumption letter of the concept is carried.
  function drawClaude(sec) {
    const s = WB.st;
    sec.innerHTML = "";
    sec.appendChild(el("h2", null, "Claude's draft"));
    WB.stamp = claudeStamp(s);
    const has = s.claude || s.impl.cells.length;
    if (!has) {
      const p = el("div", "wb-empty");
      if (WB.host === "ica" && s.ai === "off") { p.appendChild(el("p", null, "AI is off for this activity: the implementation is yours, written in the script.")); sec.appendChild(p); return; }
      p.append(el("p", null, "Nothing from Claude yet."),
               rich("p", null, "Open Claude Code in the course folder and ask `/ise453:agent-question`. Claude reads your sections here, writes the formulation into " + s.files.claude.split("/").pop() + " and the implementation into the script's cell “Implementation (Claude's draft)”, keeping your constraint names and assumption letters; both show here as they change. It asks where your concept is ambiguous rather than deciding for you."));
      sec.appendChild(p);
      return;
    }
    if (s.claude) {
      const f = el("div", "wb-part");
      f.appendChild(el("div", "wb-ph", "Formulation, " + s.files.claude.split("/").pop() + " · " + hm(new Date(s.claude.mtime * 1000).toISOString())));
      f.appendChild(mdBox(s.claude.text, "wb-md"));
      sec.appendChild(f);
    }
    const byLine = new Map();
    for (const l of s.impl.links) for (const n of l.lines) byLine.set(n, (byLine.get(n) || []).concat([l.what]));
    for (const c of s.impl.cells) {
      const f = el("div", "wb-part wb-impl");
      f.appendChild(el("div", "wb-ph", "Implementation, " + s.files.script.split("/").pop() + " lines " + (c.first + 1) + " to " + c.last + ": " + c.title));
      const pre = el("div", "wb-code");
      c.code.split("\n").forEach((line, i) => {
        const n = c.first + 1 + i, row = el("div", "wb-line" + (byLine.has(n) ? " tagged" : ""));
        row.dataset.line = n;
        row.append(el("span", "wb-ln", String(n)), highlighted("code", line || " "));
        if (byLine.has(n)) row.appendChild(el("span", "wb-tag", byLine.get(n).join(", ")));
        pre.appendChild(row);
      });
      f.appendChild(pre);
      sec.appendChild(f);
    }
    if (s.impl.links.length) {
      const l = el("div", "wb-links"), miss = s.impl.links.filter(x => !x.lines.length);
      l.appendChild(el("div", "wb-ph", "Your names and letters in Claude's implementation"));
      for (const x of s.impl.links) l.appendChild(el("div", x.lines.length ? "wb-ok" : "wb-warn", x.what + ": " + (x.lines.length ? "line" + (x.lines.length > 1 ? "s " : " ") + x.lines.join(", ") : "not found")));
      if (!miss.length) l.appendChild(el("div", "wb-note", "Each is carried somewhere; whether each line says what your concept says is check 2's question, row and assumption to line."));
      sec.appendChild(l);
    }
  }
  const claudeStamp = (s) => (s.claude ? s.claude.mtime : 0) + ":" + s.impl.mtime + ":" + s.impl.cells.length;

  // The three checks: one full-width panel (note 32). Each: named, what it tests, what it runs;
  // the prediction saved first; then the run, its result, and the verdict.
  function drawChecks(sec) {
    const s = WB.st;
    sec.innerHTML = "";
    sec.appendChild(el("h2", null, ["", "One check", "Two checks", "Three checks"][s.checks]));
    sec.appendChild(el("p", "wb-note", "Each check: name it (one of the nine of Lecture 1.2), say what it tests and what to run after the script (a Julia expression), save your prediction, then run it. The result is shown only once the prediction is saved, and the prediction stays as saved. Three acts to choose from: the relation predicts the answer (a relaxation's minimum cannot exceed the base's); row and assumption to line; change one datum and predict the direction."));
    const grid = el("div", "wb-cgrid");
    sec.appendChild(grid);
    for (let k = 1; k <= s.checks; k++) grid.appendChild(checkCard(k));
  }
  function checkCard(k) {
    const s = WB.st, c = s.mine.checks[k - 1], r = (s.record.checks || {})[String(k)] || null;
    const predicted = !!(r && r.prediction), ran = !!(r && r.ran_at), settled = ran && !r.error;
    const card = el("div", "wb-check" + (settled ? " done" : "")); card.id = "wb-check-" + k;
    card.appendChild(el("div", "wb-ch", "Check " + k));
    const nm = el("select"); nm.id = "wb-c" + k + "-name";
    for (const n of ["", ...s.nine]) { const o = el("option", null, n || "Which check…"); o.value = n; nm.appendChild(o); }
    if (c.name && !s.nine.includes(c.name)) { const o = el("option", null, c.name); o.value = c.name; nm.appendChild(o); }
    nm.value = c.name;
    const tests = el("input"); tests.id = "wb-c" + k + "-tests"; tests.value = c.tests; tests.placeholder = "What it tests, in a sentence";
    const run = el("input", "wb-mono"); run.id = "wb-c" + k + "-run"; run.value = c.run; run.placeholder = "Run after the script, e.g. ct(5)"; run.spellcheck = false;
    for (const x of [nm, tests, run]) { x.disabled = settled; x.addEventListener(x.tagName === "SELECT" ? "change" : "input", saveSoon); }
    card.append(field("Check", nm), field("Tests", tests), field("Runs", run));
    // The prediction: saved through the gate, then fixed.
    const pf = el("div", "wb-field");
    pf.appendChild(el("span", "wb-lab", "Your prediction, before the run"));
    if (predicted) {
      pf.appendChild(el("div", "wb-pred", r.prediction));
      pf.appendChild(el("span", "wb-hint", "Saved " + hm(r.predicted_at) + (ran ? ", before the run at " + hm(r.ran_at) : "") + "; it stays as saved."));
    } else {
      const p = el("textarea"); p.id = "wb-c" + k + "-pred"; p.rows = 2; p.placeholder = "What will the run show? A value, a bound, or a direction.";
      const b = el("button", "plain", "Save prediction"); b.id = "wb-c" + k + "-save";
      b.addEventListener("click", () => predict(k));
      pf.append(p, b);
    }
    card.appendChild(pf);
    // The run and its result.
    const rb = el("button", "wb-go", ran && !settled ? "Run check " + k + " again" : "Run check " + k); rb.id = "wb-c" + k + "-runbtn";
    rb.disabled = !predicted || settled;
    rb.title = !predicted ? "Save the prediction first: the result is shown only after it" : settled ? "This check has run; its result stands" : "Run the script fresh, then " + (c.run || "the expression");
    rb.addEventListener("click", () => runCheck(k));
    const res = el("div", "wb-result"); res.id = "wb-c" + k + "-result";
    if (ran) res.append(el("span", "wb-lab", "Result, " + hm(r.ran_at)), r.error ? el("div", "wb-warn", r.error) : highlighted("code", String(r.result)));
    if (!settled) card.appendChild(rb);
    card.appendChild(res);
    const vd = el("select"); vd.id = "wb-c" + k + "-verdict";
    for (const v of ["", ...s.verdicts]) { const o = el("option", null, v || "Verdict…"); o.value = v; vd.appendChild(o); }
    vd.value = c.verdict; vd.disabled = !settled;
    vd.title = settled ? "accept, reject, or escalate to a better check" : "After the result";
    vd.addEventListener("change", saveSoon);
    card.appendChild(field("Verdict", vd));
    return card;
  }
  async function predict(k) {
    const p = $("wb-c" + k + "-pred");
    await flush();
    const r = await wbApi("predict", { k, text: p ? p.value : "" });
    if (!r.data.ok) { toast(r.data.reason || "Not saved."); return; }
    track("workbench-predict", Object.assign({ k }, ids()));
    await load(false);
  }
  async function runCheck(k) {
    if (WB.busy) return;
    await flush();
    WB.busy = true;
    const b = $("wb-c" + k + "-runbtn"); if (b) { b.disabled = true; b.textContent = "Running the script…"; }
    try {
      const r = await wbApi("run-check", { k });
      if (!r.data.ok) { toast(r.data.reason || "The check did not run."); }
      track("workbench-run", Object.assign({ k, error: r.data && r.data.error ? true : false }, ids()));
    } finally { WB.busy = false; }
    await load(false);
  }

  // Submit stage k: the workbench's files with the script (Git.submit), then the release. A group
  // activity asks for the group first (the claim form, index.html's claimPop).
  async function submitStage() {
    const s = WB.st, k = s.stage.next;
    if (WB.host === "ica" && s.group > 1) { claimPop((who) => sendStage(k, who), $("wb-submit"), s.group); return; }
    await sendStage(k, undefined);
  }
  // WB.sending holds the poll off while a Submit runs, so the page never draws a stage's record
  // before its release has been written.
  async function sendStage(k, claim) {
    WB.sending = true;
    try { await sendStageNow(k, claim); } finally { WB.sending = false; }
  }
  async function sendStageNow(k, claim) {
    const s = WB.st;
    WB.seq++;
    await flush();
    if (activeTab && file && file.rel === s.files.script) await saveNow();
    busy(true, "Submitting stage " + k + "…");
    let r;
    try { r = await wbApi("submit", claim === undefined ? { stage: k } : { stage: k, claim }); }
    finally { busy(false); }
    WB.last = r.data;
    if (!r.data.ok) { notice(r.data.reason || "Stage " + k + " was not sent."); await load(false); return; }
    track("workbench-submit", Object.assign({ stage: k, released: r.data.released, release: r.data.release, pushed: r.data.git ? r.data.git.pushed : null }, ids()));
    await loadCourse();
    renderBar();               // the day's In class takes its ✓ once the last stage is sent
    await load(false);
    const members = r.data.members || [], refused = r.data.refused || [];
    const who = claim === undefined ? "" : " for the group (you" + (members.length ? ", " + members.join(", ") : "") + ")";
    const bad = (refused.length ? " Left out, as not GitHub accounts: " + refused.map(x => "“" + x + "”").join(", ") + "." : "") + (r.data.results_note ? " " + r.data.results_note : "");
    if (WB.host === "ica" && r.data.git && !r.data.git.pushed && k < s.stage.n) {
      notice("Stage " + k + " is kept on this computer and goes to GitHub with the next Submit; stage " + (k + 1) + " is open." + bad, [], !refused.length);
      return;
    }
    const sent = r.data.git ? (r.data.git.pushed ? "sent to GitHub" : "committed here") : "kept here (this folder is no repository)";
    const got = r.data.released.length ? " Released: " + r.data.released.map(f => f.replace(s.prefix + "-", "").replace(".md", "").replace("-", " ")).join(", ") + "." : " Its release has not arrived yet; the workbench looks for it.";
    notice("Stage " + k + " " + sent + who + " at " + now() + "." + bad + got, [], !refused.length);
  }

  // While the page is shown: Claude's draft as it changes, and a release while one is awaited.
  function startPoll() {
    clearInterval(WB.timer);
    WB.timer = setInterval(async () => {
      if (!shown()) { clearInterval(WB.timer); WB.timer = null; return; }
      if (WB.busy || WB.sending) return;
      WB.polls++;
      const waiting = WB.st && WB.st.stage && WB.st.stage.waiting;
      const seq = WB.seq;
      const r = await wbApi("state", { update: !!waiting && WB.polls % 4 === 0 });
      if (!shown() || seq !== WB.seq || !r.data || !r.data.ok) return;
      const s = r.data, old = WB.st;
      const relNow = s.released.map(x => x.name).join(",");
      if (relNow !== WB.relstamp || s.stage.next !== old.stage.next || s.stage.waiting !== old.stage.waiting) {
        WB.st = s;
        if (relNow !== WB.relstamp) await loadCourse();
        const active = document.activeElement;
        if (active && WB.box.contains(active) && /INPUT|TEXTAREA|SELECT/.test(active.tagName)) { await flush(); }
        draw();
        return;
      }
      if (claudeStamp(s) !== WB.stamp) {
        WB.st.claude = s.claude; WB.st.impl = s.impl;
        const sec = WB.box.querySelector(".wb-claude");
        if (sec) drawClaude(sec);
      }
    }, 1500);
  }

  // ---------- the ways in ----------
  // An agent question's workbench opens from the question's own menu, ▾ in its pill (round 4, card 4;
  // a pill of its own, Q4 workbench, before); the pill is filled while the workbench is shown.
  T453.registerPlaceItem({ id: "workbench", order: 15, places: ["work"], render(p, bar) {
    for (const q of agentQs(p.def)) {
      const on = view.top === "workbench" && view.item === p.it.id + "/" + q.id;
      const pill = [...bar.box.querySelectorAll(".pit")].find(b => b.dataset.name === q.short);
      if (!pill) { bar.item(q.short + " workbench", on, () => openWorkbench(p.it.id, q.id, "bar"), q.short + "'s workbench: your model, Claude's draft beside it, and the three checks", null, "workbench"); continue; }
      if (on) pill.classList.add("on");
      const c = el("span", "s w qmenu", "▾");
      c.title = q.short + "'s menu: its script, its workbench";
      c.addEventListener("click", (e) => {
        e.stopPropagation();
        const r = pill.getBoundingClientRect();
        menu([{ label: q.short + "'s script", sub: "the question", on: view.item === q.id && !$("view-tool").hidden, act: () => openQuestion(p.it.id, q.id) },
              { label: q.short + " workbench", sub: "your model, Claude's draft beside it, the three checks", on, act: () => openWorkbench(p.it.id, q.id, "bar") }], r.left, r.bottom + 4, "place");
      });
      pill.appendChild(c);
      pill.title += "; ▾ for its workbench";
    }
  } });
  // ⋯ beside the agent question's script.
  const scriptQ = (rel) => { const ir = itemRel(rel), m = ir === null ? null : ir.match(/^([a-z0-9]+)\/\1-([a-z0-9]+)\.jl$/); return m && agentQs(workDef(m[1])).some(q => q.id === m[2]) ? { item: m[1], q: m[2] } : null; };
  T453.registerCommand({ menu: "more", label: "Open the workbench", sub: "the model, Claude's draft, the checks", when: (i) => !!scriptQ(i.rel), act: (i) => { const x = scriptQ(i.rel); openWorkbench(x.item, x.q, "more"); } });
  // A line's right-click in the agent question's script.
  T453.registerCommand({ menu: "script", label: "Open the workbench", when: (i) => !!scriptQ(i.rel), act: (i) => { const x = scriptQ(i.rel); openWorkbench(x.item, x.q, "script-menu"); } });
})();
