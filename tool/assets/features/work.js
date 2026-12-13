"use strict";
// The work items' pages (docs/work-pages.md): the homework Check, Submit's push, the study guide's
// attempts and answers, the client project, Update, and their To do rows. The server half is
// src/features/Work.jl; the cores are src/Homework.jl, src/Git.jl, src/StudyGuide.jl and
// src/Project.jl. The dashboard's globals (cstate, view, ctx, file, tabs, go, api, el, ...) are read
// as README's "Adding a feature" allows.
(function () {
  const W = window.T453W = { checks: {}, sg: {}, sgMsg: {}, proj: {}, updating: false, polled: false, answer: null };
  const wgit = () => (cstate && cstate.workgit) || {};
  const button = (text, fn, cls, title) => {
    const b = el("button", cls || "plain", text);
    if (title) b.title = title;
    b.addEventListener("click", (e) => { e.stopPropagation(); fn(e, b); });
    return b;
  };
  const pageInner = (box) => {
    let inner = box.querySelector(".inner");
    if (!inner) { const pg = el("div", "page"); inner = el("div", "inner wide"); pg.appendChild(inner); box.appendChild(pg); }
    return inner;
  };
  const gitFold = (text) => {
    if (!text || !String(text).trim()) return null;
    const d = el("details", "wgitlog"), s = el("summary", null, "What git did");
    d.append(s, el("pre", null, String(text).trim()));
    return d;
  };

  // ---------- Submit with push: what GitHub made of it, in plain words (index.html's submit()) ----------
  function sentWords(g) {
    if (!g) return null;
    if (g.kind === "misplaced") { setTimeout(() => offerMove(g), 0); return { ok: false, text: g.error }; }
    if (g.ok) return { ok: true, text: g.committed ? "Sent to GitHub in commit " + String(g.commit || "").slice(0, 7) + "." : "GitHub already holds it as it is here." };
    if (g.kind === "not_a_repo") return { ok: true, text: "Kept on this computer only: the course folder is not a git repository here, so nothing went to GitHub." };
    return { ok: false, text: "Not sent to GitHub. " + (g.error || "") };
  }
  T453.sent = sentWords;

  // ---------- a misplaced file at submit: found by name elsewhere, offered (Git.submit's :misplaced) ----------
  // Exactly one file of that name under the work folder; "Move and submit" moves it to where the
  // submission named it (git mv when tracked) and sends again. None or several is refused as before.
  function offerMove(g) {
    closePop();
    const pop = el("div", "pop form"), btns = el("div", "btns"), cancel = el("button", null, "Cancel"), go = el("button", "go", "Move and submit");
    pop.appendChild(el("p", null, g.error));
    cancel.addEventListener("click", closePop);
    go.addEventListener("click", async () => {
      closePop();
      const r = await api("/api/work/move-submit", { asked: g.asked || [], message: g.message || "" });
      const w = sentWords(r.data) || { ok: false, text: "Nothing was sent." };
      track("move-submit", { want: g.want, ok: !!w.ok });
      if (typeof loadCourse === "function") await loadCourse();
      notice((w.ok ? "Moved " + g.found + " to " + g.want + ". " : "") + w.text, [], !!w.ok);
    });
    btns.append(cancel, go);
    pop.appendChild(btns);
    place(pop, Math.max(8, innerWidth / 2 - 215), 120);
  }

  // ---------- the two closing questions, at the Submit of review, homework, study guide and an out-of-class activity ----------
  // Text as typed (verbatim); a blank box is recorded as []. Resolves {wants_covered, not_understood},
  // or null when cancelled. The review shows only the first (its item 3 is the second).
  T453.closing = (opts) => new Promise((resolve) => {
    closePop();
    const pop = el("div", "pop form closing"), btns = el("div", "btns");
    const a = el("textarea"), b = el("textarea");
    a.rows = 3; b.rows = 3;
    pop.append(el("label", null, "Anything to go over in class? A topic, a question, something that did not click. Blank means nothing."), a,
               el("label", null, "Anything not understood? Blank means nothing."), b);
    const cancel = el("button", null, "Cancel"), go = el("button", "go", "Submit");
    cancel.addEventListener("click", () => { closePop(); resolve(null); });
    go.addEventListener("click", () => { closePop(); resolve({ wants_covered: a.value, not_understood: b.value }); });
    btns.append(cancel, go);
    pop.appendChild(btns);
    const r = opts && opts.anchor ? opts.anchor.getBoundingClientRect() : null;
    place(pop, r ? r.right - 430 : Math.max(8, innerWidth / 2 - 215), r ? r.bottom + 4 : 120);
    a.focus();
  });
  // The time a file was first opened here, as the log's `started` (local clock, ISO).
  T453.isoLocal = (ms) => { const d = new Date(ms || Date.now()), p = (n) => String(n).padStart(2, "0");
    return d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate()) + "T" + p(d.getHours()) + ":" + p(d.getMinutes()) + ":" + p(d.getSeconds()); };

  // ---------- Update: work/, materials/ and handouts/ (on start, and from the status bar) ----------
  // A quiet line in the status bar: up to date, or what could not update and why (its tooltip);
  // a click updates again. ISE 453 ▾ has Update from GitHub too.
  const sbg = el("button", "sbi wgit");
  sbg.id = "sb-git";
  sbg.hidden = true;
  $("sb-console").before(sbg);
  sbg.addEventListener("click", () => runUpdate("status-bar"));
  const KIND_SHORT = { offline: "GitHub could not be reached", signin: "the GitHub sign-in", local_changes: "changes here are in the way",
                       diverged: "both sides moved", detached: "not on a branch", no_remote: "no GitHub address", no_git: "git is not installed" };
  function paintGit() {
    const u = wgit().update;
    sbg.hidden = false;
    sbg.className = "sbi wgit";
    if (W.updating) { sbg.textContent = "Updating from GitHub…"; sbg.title = "Bringing in work/, materials/ and handouts/ from GitHub"; return; }
    if (!u || !u.work) { sbg.textContent = "GitHub: checking…"; sbg.title = "The start-up Update is still asking GitHub"; return; }
    const lines = [["work/", u.work], ["materials/", u.materials], ["handouts/", u.handouts]]
      .map(([n, r]) => n + ": " + (!r ? "not asked" : r.ok ? (r.note || "up to date") : r.error)).join("\n");
    const tip = "Update at " + u.at + "\n" + lines + "\nClick to update again.";
    if (u.work.kind === "not_a_repo") { sbg.textContent = "Not linked to GitHub"; sbg.classList.add("dim"); sbg.title = tip; return; }
    if (!u.work.ok) { sbg.textContent = "Not updated: " + (KIND_SHORT[u.work.kind] || "git stopped"); sbg.classList.add("warn"); sbg.title = tip; return; }
    const off = [["materials", u.materials], ["handouts", u.handouts]].filter(([, r]) => r && !r.ok).map(([n]) => n);
    const news = u.work.commits || 0;
    sbg.textContent = (news ? news + " new from GitHub, " : "Up to date, ") + u.at + (off.length ? " · " + off.join(" and ") + " could not update" : "");
    sbg.classList.add("dim");
    sbg.title = tip;
  }
  async function runUpdate(how) {
    if (W.updating) return null;
    W.updating = true; paintGit();
    let d = null;
    try {
      const r = await api("/api/work/update");
      d = r && r.data ? r.data : null;
      if (d && cstate) { cstate.workgit = Object.assign({}, cstate.workgit || {}, { update: d }); }
      track("update", { how, work: d && d.work ? d.work.kind : null, commits: d && d.work ? d.work.commits : 0 });
      // What came in (a reply, an answer) is in To do once the update is over.
      if (d && d.work && d.work.commits > 0) { await W.refreshState(true); await loadCourse(); renderBar(); updateTodoCount(); }
    } finally { W.updating = false; paintGit(); }
    return d;
  }
  // The start-up Update runs on the server as the page opens; its outcome is asked for until it is in.
  async function pollUpdate() {
    for (let i = 0; i < 60; i++) {
      await new Promise(r => setTimeout(r, 1500));
      const r = await api("/api/work/update-state");
      const u = r.data && r.data.update;
      if (u) {
        if (cstate) cstate.workgit = Object.assign({}, cstate.workgit || {}, { update: u });
        paintGit();
        if (u.work && u.work.commits > 0) { await W.refreshState(true); await loadCourse(); renderBar(); }
        return;
      }
    }
  }
  // The course load gives the work state as kept; when it is stale, it is worked out here, after
  // the page has what it needs to start (Work.jl, work_state). An action awaits it before To do.
  let stateAsk = null;
  // fresh: a change was just made, so an ask already under way (begun before it) is not enough.
  W.refreshState = async (fresh) => {
    if (stateAsk && !fresh) return stateAsk;
    if (stateAsk) await stateAsk;
    if (stateAsk) return stateAsk;
    stateAsk = (async () => {
      try {
        const r = await api("/api/work/state");
        if (r.status === 200 && r.data && cstate) { cstate.workgit = r.data; paintGit(); updateTodoCount(); }
      } catch (e) {} finally { stateAsk = null; }
    })();
    return stateAsk;
  };
  T453.onCourse((cs) => {
    paintGit();
    if (!W.polled && cs.workgit && !cs.workgit.update) { W.polled = true; pollUpdate(); }
    if (cs.workgit && cs.workgit.stale) W.refreshState();
    syncCheckTab();
  });
  T453.registerCommand({ menu: "space", label: "Update from GitHub", sub: "work, materials and handouts", act: () => runUpdate("menu") });

  // ---------- the homework Check (W5; docs/homework-check.md) ----------
  // The deterministic checks before Submit: on the top bar for a homework ("Check", or "Check Q1"
  // with a question's script in front); the results beside the script in the Check tab, or on the
  // homework's own Check page. Never graded, never "all good", nothing kept or sent.
  const homeworkQs = (item) => { const d = workDef(item); return d && d.questions ? d.questions : null; };
  function scriptQ(item) {
    if ($("view-tool").hidden || !ctx || !ctx.witem || ctx.witem.id !== item) return null;
    return (homeworkQs(item) || []).find(q => q.id === ctx.q) || null;
  }
  async function saveItemTabs(item) {
    const pre = itemPath(item) + "/";
    for (const t of tabs) {
      if (!t.rel.startsWith(pre)) continue;
      if (t === activeTab) { await saveNow(); continue; }
      if (t.doc && !t.doc.isClean(t.cleanGen)) {
        const gen = t.doc.changeGeneration(), r = await api("/api/save", { rel: t.rel, text: t.doc.getValue() });
        if (r.status === 200 && r.data.ok) t.cleanGen = gen;
      }
    }
  }
  async function runCheck(item, q, how) {
    if (W.checks[item] && W.checks[item].running) return;
    const c = W.checks[item] = { running: true, q: q || "", res: null, t0: Date.now() };
    repaintCheck(item);
    renderPlace();
    try {
      await saveItemTabs(item);
      const r = await api("/api/check", { item, q: q || "" });
      c.res = r.data || { ok: false, reason: "The server did not answer." };
    } catch (e) { c.res = { ok: false, reason: String(e && e.message || e) }; }
    c.running = false;
    const bad = c.res && c.res.findings ? c.res.findings.filter(f => f.ok === false).length : null;
    track("check", { item, q: q || "", how, findings: bad, secs: c.res ? c.res.secs : null });
    repaintCheck(item);
    renderPlace();
  }
  function repaintCheck(item) {
    const tab = T453.panels.get("check");
    if (tab && !tab.pane.hidden) drawCheckPane(tab.pane);
    if (view.top === "check" && view.item === item) drawCheckPage(item, T453.views.get("check").box);
  }
  const MARK = (ok) => ok === true ? "✓" : ok === false ? "✗" : "·";
  // Ask the assistant for a judgment check (Mode or Numbers; src/features/HomeworkJudge.jl): the request
  // reaches it through panel_wait, as the panel's opening reason or, when the panel is open, as a note.
  async function askAssistant(item, qid, check) {
    const c = W.checks[item], P = T453.panel, qd = (homeworkQs(item) || []).find(x => x.id === qid);
    if (!c || !P) return;
    const text = "Check request: run the " + check + " check on " + workLabel(item) + " " + (qd ? qd.short : qid) +
      " (item " + item + ", question " + qid + "). Call homework_check with that item and question, then report_check once.";
    const r = P.state && P.state.open ? await P.note(text, "check") : await P.open({ reason: text });
    if (r && r.ok === false) { toast(r.reason || "The request was not sent."); return; }
    if (W.checks[item] !== c) return;
    const d = new Date();
    (c.asked = c.asked || {})[qid] = String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0");
    repaintCheck(item);
  }
  // The assistant's finding arrives as a "record" entry for the Check; it is read from the server and drawn.
  let judgedOn = false;
  function watchJudged() {
    if (judgedOn || !T453.panel || !T453.panel.on) return;
    judgedOn = true;
    T453.panel.on("record", async (e) => {
      const d = e && e.data;
      if (!d || d.feature !== "check") return;
      const c = W.checks[d.item];
      if (!c) return;
      const r = await api("/api/check/judged", { item: d.item, q: d.question });
      if (!r.data || !r.data.ok || W.checks[d.item] !== c) return;
      c.judged = c.judged || {};
      for (const f of r.data.findings) c.judged[f.question] = f;
      repaintCheck(d.item);
    });
  }
  watchJudged();
  function drawFindings(box, item, q) {
    const c = W.checks[item], qs = homeworkQs(item) || [];
    if (!c) { box.appendChild(el("p", "empty", "Not checked yet.")); return; }
    if (c.running) {
      const w = el("div", "wck-wait", "Checking" + (c.q ? " " + ((qs.find(x => x.id === c.q) || {}).short || c.q) : "") +
        ": running " + (c.q ? "the script" : "each script") + " in the course environment, up to 120 s each, since a script with plots can take most of a minute to start.");
      box.appendChild(w);
      return;
    }
    const res = c.res || {};
    if (!res.ok) { box.appendChild(el("div", "wck-err", res.reason || "The check could not run.")); return; }
    const all = res.findings || [], shown = all.filter(f => !q || !f.question || f.question === q);
    box.appendChild(el("div", "wck-head", "Mechanical checks, " + res.at + (res.q ? " (" + ((qs.find(x => x.id === res.q) || {}).short || res.q) + ")" : "")));
    box.appendChild(el("div", "wck-sub", "Files, photos, the match, check names and verdicts, and whether each script runs. Nothing here grades the work, and nothing is kept or sent."));
    const bad = shown.filter(f => f.ok === false).length;
    box.appendChild(el("div", "wck-count" + (bad ? " bad" : ""), bad ? bad + (bad === 1 ? " finding to look at" : " findings to look at") : "No mechanical findings."));
    const row = (f) => {
      const judge = f.ok == null && /needs the assistant in the AI panel/.test(f.says);
      // The assistant's finding for a judgment check, when it has reported one (HomeworkJudge.jl).
      const j = judge && c.judged && c.judged[f.question];
      if (j) {
        const r = el("div", "wck-row " + (j.ok === true ? "ok" : j.ok === false ? "bad" : "none"));
        r.append(el("span", "m", MARK(j.ok)), el("span", "c", j.check));
        const s = el("span", "s", j.says + (j.stale ? " (the script changed since; check again)" : ""));
        s.appendChild(el("span", "wck-tag", "by the assistant"));
        r.appendChild(s);
        return r;
      }
      const r = el("div", "wck-row " + (f.ok === true ? "ok" : f.ok === false ? "bad" : "none") + (judge ? " judge" : ""));
      r.append(el("span", "m", MARK(f.ok)), el("span", "c", f.check));
      const asked = judge && c.asked && c.asked[f.question];
      const s = el("span", "s", asked ? "Asked the assistant at " + asked + "; its answer shows here." :
                                judge ? f.says.replace(/^not run \(needs the assistant in the AI panel\):\s*/, "Not run: ") : f.says);
      if (judge && !asked) {
        const jd = (res.judge || {})[f.question], qd = qs.find(x => x.id === f.question);
        if (!q) s.appendChild(el("span", "wck-tag wck-long", "Ask from the question's script, in its Check tab."));
        else if (jd && jd.can) {
          const short = qd ? qd.short : f.question;
          s.appendChild(button("Ask the assistant", () => askAssistant(item, f.question, f.check),
            "wck-ask", "Ask the assistant in the AI panel to read " + short + "'s " + (f.check === "Mode" ? "script, notes, photos" : "script, notes") +
            " and the Check's output for this check. Nothing goes to the course."));
        } else if (jd) s.appendChild(el("span", "wck-tag wck-long", jd.why));
      }
      r.appendChild(s);
      return r;
    };
    const top = shown.filter(f => !f.question);
    if (top.length) { const g = el("div", "wck-group"); g.appendChild(el("div", "wck-q", "The homework")); top.forEach(f => g.appendChild(row(f))); box.appendChild(g); }
    const order = qs.map(x => x.id).concat([...new Set(shown.map(f => f.question))].filter(x => x && !qs.some(y => y.id === x)));
    for (const id of order) {
      const fs = shown.filter(f => f.question === id);
      if (!fs.length) continue;
      const qd = qs.find(x => x.id === id), g = el("div", "wck-group");
      g.dataset.q = id;
      g.appendChild(el("div", "wck-q", qd ? qd.short + ". " + qd.title : id));
      fs.forEach(f => g.appendChild(row(f)));
      box.appendChild(g);
    }
  }
  function drawCheckPane(pane) {
    pane.innerHTML = "";
    const item = ctx && ctx.witem ? ctx.witem.id : null, q = item ? scriptQ(item) : null;
    if (!q) { pane.appendChild(el("p", "empty", "The Check is for a homework question's script.")); return; }
    const c = W.checks[item];
    const head = el("div", "wck-bar");
    const b = button("Check " + q.short, () => runCheck(item, q.id, "panel"), "wck-run", "Run the mechanical checks on " + q.short + " (its script is saved first)");
    b.disabled = !!(c && c.running);
    head.append(b, el("span", "wck-note", "Before Submit, as often as wanted: nothing is kept or sent, and Submit never waits on it."));
    pane.appendChild(head);
    if (c && (c.running || !c.q || c.q === q.id)) drawFindings(pane, item, q.id);
    else pane.appendChild(el("p", "empty", "Not checked yet."));
  }
  T453.registerPanel({ id: "check", label: "Check", icon: "list", title: "Check: the homework's mechanical checks, before it is submitted", render: drawCheckPane });
  T453.panels.get("check").tab.hidden = true;
  function syncCheckTab() {
    const p = T453.panels.get("check");
    if (!p) return;
    watchJudged();
    const on = !!(ctx && ctx.witem && scriptQ(ctx.witem.id));
    p.tab.hidden = !on;
    if (!on && p.tab.classList.contains("on")) showPanel("problem");
  }
  function drawCheckPage(item, box) {
    const main = layoutPage(pageInner(box)), it = workItems().get(item), qs = homeworkQs(item) || [];
    main.append(el("div", "kicker", it && it.due ? "due " + fmtDate(it.due.date) + ", 7:00 am" : ""), el("h1", null, (it ? it.label : item) + ": mechanical checks"));
    main.appendChild(el("p", "lead", "The checks a homework gets before it is submitted, run on the files as saved: each script's files and photos, a by-hand question's match, the check names and verdicts, and whether each script runs to the end in the course environment. Nothing here grades the work, nothing is kept, and nothing is sent. The two checks that need judgment, Mode and Numbers, are asked of the assistant in the AI panel, from a question's script."));
    const c = W.checks[item], bar = el("div", "wck-bar");
    const all = button("Check all of " + (it ? it.label : item), () => runCheck(item, "", "page"), "act");
    all.disabled = !!(c && c.running);
    bar.appendChild(all);
    for (const q of qs) { const b = button("Check " + q.short, () => runCheck(item, q.id, "page")); b.disabled = !!(c && c.running); bar.appendChild(b); }
    bar.appendChild(button("‹ " + (it ? it.label : item) + "'s page", () => go("work", "overview", "check-page", null, item)));
    main.appendChild(bar);
    const res = el("div", "card wck-card");
    drawFindings(res, item, "");
    main.appendChild(res);
  }
  T453.registerView({ top: "check", render: (item, box) => drawCheckPage(item, box),
    title: (item) => workLabel(item) + " · Check",
    place: (item) => ({ kind: "work", it: workItems().get(item) || null, def: workDef(item) }) });

  // ---------- the study guide's attempts and answers (W7; 754's /studyguide) ----------
  // One attempt per question, typed or a photo of the work on paper, recorded word for word in
  // study-guide/<id>.md; Send commits and pushes it; the answer comes back once the attempt is on
  // GitHub (released as a PDF) and opens here only when its status says it is here.
  const sgKey = (id, q) => id + ":" + q;
  async function loadGuide(id, fetch) {
    const r = await api("/api/sg/guide", { id, fetch: !!fetch });
    if (r.data && r.data.ok) W.sg[id] = r.data;
    return r.data;
  }
  const onGuide = (id) => view.top === "studyguide" && view.item === id;
  // Drawn at once from what is kept, then again once GitHub has been asked (W.sgLoading meanwhile).
  async function renderGuide(id, box) {
    W.sgLoading = id;
    drawGuide(id, box);
    try { await loadGuide(id, true); } finally { W.sgLoading = null; }
    if (onGuide(id)) drawGuide(id, box);
  }
  function redrawGuide(id) { if (onGuide(id)) drawGuide(id, T453.views.get("studyguide").box); }
  async function guideAction(id, q, fn) {
    W.sgMsg[sgKey(id, q)] = { cls: "wait", text: "Working…" };
    redrawGuide(id);
    let m;
    try { m = await fn(); } catch (e) { m = { cls: "bad", text: String(e && e.message || e) }; }
    W.sgMsg[sgKey(id, q)] = m || null;
    await loadGuide(id, false);
    await W.refreshState(true);
    await loadCourse();
    updateTodoCount();
    redrawGuide(id);
    renderSide();
  }
  const sendMsg = (s) => {
    if (!s) return null;
    const w = sentWords(s);
    return { cls: w.ok ? "ok" : "bad", text: (s.ok ? "Sent. " : "") + w.text, git: s.git };
  };
  function saveAttempt(id, q, text, send) {
    return guideAction(id, q, async () => {
      const closing = send ? await T453.closing() : undefined;
      if (send && !closing) return null;
      const r = await api("/api/sg/attempt", { id, q, text, send, closing, started: T453.isoLocal() });
      const rec = r.data && r.data.record;
      if (!rec || !rec.ok) return { cls: "bad", text: "Not saved. " + ((rec && rec.error) || "The server did not answer.") };
      delete W.sgDraft[sgKey(id, q)];
      track("sg-attempt", { id, q, send, chars: text.length });
      return send ? sendMsg(r.data.submit) : { cls: "ok", text: "Saved on this computer. Send puts it on GitHub, and the answer comes back after that." };
    });
  }
  function sendAttempt(id, q) {
    return guideAction(id, q, async () => {
      const closing = await T453.closing();
      if (!closing) return null;
      const r = await api("/api/sg/send", { id, q, closing, started: T453.isoLocal() });
      track("sg-send", { id, q, ok: !!(r.data && r.data.ok) });
      return sendMsg(r.data);
    });
  }
  function addGuidePhoto(id, q) {
    const inp = el("input");
    inp.type = "file"; inp.accept = "image/*,.pdf,.heic,.heif";
    inp.addEventListener("change", () => {
      const f = inp.files && inp.files[0];
      if (!f) return;
      const rd = new FileReader();
      rd.onload = () => W.guidePhoto(id, q, f.name, String(rd.result).split(",")[1] || "");
      rd.readAsDataURL(f);
    });
    inp.click();
  }
  // Also what the use-case script calls with a drawn stand-in, since a file picker cannot be driven.
  W.guidePhoto = (id, q, name, data) => guideAction(id, q, async () => {
    const r = await api("/api/sg/photo", { id, q, name, data });
    const ph = r.data && r.data.photo, rec = r.data && r.data.record;
    track("sg-photo", { id, q, ok: !!(ph && ph.ok) });
    if (!ph || !ph.ok) return { cls: "bad", text: "Not kept. " + ((ph && ph.error) || "") };
    if (rec && !rec.ok) return { cls: "bad", text: "The photo " + ph.name + " is kept, but it is not the attempt yet. " + rec.error };
    return { cls: "ok", text: "The photo " + ph.name + " is kept" + (rec ? " and recorded as the attempt" : ", and goes with the attempt when it is sent") + ". Send puts it on GitHub." };
  });
  function checkForAnswer(id, q) {
    return guideAction(id, q, async () => {
      const u = await runUpdate("guide");
      await loadGuide(id, false);
      const s = ((W.sg[id] || {}).statuses || []).find(x => x.q === q);
      if (u && u.work && !u.work.ok) return { cls: "bad", text: u.work.error };
      return s && s.status === "ANSWER_HERE" ? { cls: "ok", text: "The answer is here." } : { cls: "wait", text: "Not back yet: answers are released about every 15 minutes." };
    });
  }
  const simple = (path, verb) => (id, q) => guideAction(id, q, async () => {
    const r = await api(path, { id, q });
    return r.data && r.data.ok ? { cls: "ok", text: verb } : { cls: "bad", text: (r.data && r.data.error) || "Nothing changed." };
  });
  const fixHeading = simple("/api/sg/fix", "The heading now reads “## Question N”, as the course reads it.");
  const restoreAnswer = simple("/api/sg/restore", "The answer is back in its folder.");
  async function showAnswer(id, q, holder) {
    holder.innerHTML = "";
    holder.appendChild(el("p", "empty", "Opening the answer…"));
    const r = await fetch("/api/sg/answer", { method: "POST", headers: { "X-Token": TOKEN, "Content-Type": "application/json" }, body: JSON.stringify({ id, q }) });
    holder.innerHTML = "";
    const type = r.headers.get("Content-Type") || "";
    if (!r.ok || !type.includes("pdf")) {
      let d = {}; try { d = await r.json(); } catch (e) {}
      holder.appendChild(el("div", "wq-msg bad", d.words || "The answer is not here."));
      return;
    }
    const blob = await r.blob(), url = URL.createObjectURL(blob);
    const fr = el("iframe", "wq-answer");
    fr.title = "The answer to question " + q;
    fr.src = url;
    const a = el("a", null, "Open it in a tab of its own ↗");
    a.href = url; a.target = "_blank"; a.rel = "noopener";
    holder.append(fr, a);
    W.answer = { id, q, type, bytes: blob.size, url };
    track("sg-answer", { id, q });
  }
  W.sgDraft = {};
  const SG_CLS = { ANSWER_HERE: "ok", AWAITING_RELEASE: "now", ANSWER_NOT_PULLED: "now", COMMITTED_NOT_PUSHED: "warn", SAVED_NOT_COMMITTED: "warn",
                   WRONG_HEADING: "bad", PHOTO_NOT_LINKED: "warn", EMPTY_ATTEMPT: "warn", NO_ATTEMPT: "todo", NO_WORK_FOLDER: "bad", ANSWER_DELETED: "warn" };
  function drawGuide(id, box) {
    const main = layoutPage(pageInner(box)), it = workItems().get(id), d = W.sg[id];
    const dates = [];
    if (it && it.assigned) dates.push("assigned " + fmtDate(it.assigned.date));
    if (it && it.assessed) dates.push("assessed in class " + fmtDate(it.assessed.date));
    main.append(el("div", "kicker", dates.join(" · ")), el("h1", null, (it ? it.label : id) + ": attempts and answers"));
    main.appendChild(el("p", "lead", "One attempt per question, typed here or a photo of the work on paper, kept word for word. Send puts it on GitHub, and the question's answer comes back once it is there: the course releases answers about every 15 minutes."));
    const bar = el("div", "wck-bar");
    bar.append(button("Check for answers", () => guideAction(id, 0, async () => { const u = await runUpdate("guide"); return u && u.work && !u.work.ok ? { cls: "bad", text: u.work.error } : { cls: "ok", text: "Updated from GitHub." }; }), "plain", "Update from GitHub: answers released since the last update come in"),
               button("‹ " + (it ? it.label : id) + "'s page", () => go("work", "overview", "guide-page", null, id), "plain", "The guide's page: its problems, each worked in a script, and My study sheet"));
    main.appendChild(bar);
    const top = W.sgMsg[sgKey(id, 0)];
    if (top) main.appendChild(el("div", "wq-msg " + top.cls, top.text));
    if (!d) { main.appendChild(el("p", "empty", "Reading the guide…")); return; }
    if (!d.repo) main.appendChild(el("div", "sample", "The course folder is not a git repository here, so attempts cannot be sent and answers cannot come back. In the course it is the student's work repository, cloned at setup."));
    if (!d.questions.length) main.appendChild(el("p", "empty", "This guide's questions are listed here once it is released."));
    for (const q of d.questions) {
      const s = (d.statuses || []).find(x => x.q === q.q) || { status: "NO_ATTEMPT", words: "", action: "record", attempt: "" };
      const c = el("div", "card wq");
      c.dataset.q = String(q.q);
      c.dataset.status = s.status;
      const h = el("div", "wq-head");
      h.append(el("span", "wq-n", "Question " + q.q), el("span", null, q.short + ". " + q.title),
               el("span", "kindb" + (q.multistep ? " hand" : ""), q.multistep ? "script first, then by hand" : "one step: paper is enough"));
      c.appendChild(h);
      // Its own lectures (W7, nb.lectlinks): its script's #! lecture: line and the lectures its text names.
      const lc = el("div", "covers wq-lec");
      lc.appendChild(el("span", "lab", "Draws on"));
      if (!q.lectures.length) lc.appendChild(el("span", "dim", "no lecture named"));
      for (const lid of q.lectures) {
        const l = lecById(lid);
        if (l && l.released) lc.appendChild(button("Lecture " + lid + ": " + l.short, () => openLecture(lid, "", "guide"), "plain", "Lecture " + lid + " as the course site posts it"));
        else lc.appendChild(el("span", "dim", "Lecture " + lid + (l ? " (not yet posted)" : "")));
      }
      c.appendChild(lc);
      if (q.problem) {
        const det = el("details", "wq-prob"), sum = el("summary", null, "The problem");
        det.append(sum, mdBox(q.problem));
        c.appendChild(det);
      }
      c.appendChild(el("div", "wq-st " + (SG_CLS[s.status] || ""), s.words + (s.note ? " " + s.note : "")));
      const act = el("div", "wq-act"), k = sgKey(id, q.q);
      const quote = (t) => { const b = el("div", "wq-att"); b.append(el("span", "lab", "The attempt"), el("span", null, t)); return b; };
      const area = (val) => {
        const ta = el("textarea", "wq-text");
        ta.rows = 3; ta.spellcheck = true;
        ta.placeholder = "What was tried, and where it stopped, in a sentence or two. One attempt per question.";
        ta.value = W.sgDraft[k] != null ? W.sgDraft[k] : (val || "");
        ta.addEventListener("input", () => { W.sgDraft[k] = ta.value; });
        return ta;
      };
      if (s.status === "NO_ATTEMPT" || s.status === "EMPTY_ATTEMPT" || s.status === "SAVED_NOT_COMMITTED") {
        const ta = area(s.status === "SAVED_NOT_COMMITTED" ? s.attempt : "");
        const row = el("div", "wq-btns");
        row.append(button("Save", () => saveAttempt(id, q.q, ta.value, false), "plain", "Keep the attempt on this computer; it can be changed until it is sent"),
                   button(s.status === "SAVED_NOT_COMMITTED" && ta.value === s.attempt ? "Send" : "Save and send", () => ta.value === s.attempt && s.status === "SAVED_NOT_COMMITTED" ? sendAttempt(id, q.q) : saveAttempt(id, q.q, ta.value, true), "act wq-send", "Commit the attempt and push it to GitHub; once it is there, the answer comes back"),
                   button("Add a photo", () => addGuidePhoto(id, q.q), "plain", "A photo (or PDF) of the work on paper, as the attempt or with it"));
        if (q.multistep || q.script) row.appendChild(button("Work it in a script", () => openQuestion(id, q.id), "plain", "Script first, then by hand: the problem's script, with By hand beside it"));
        act.append(ta, row);
      } else if (s.status === "PHOTO_NOT_LINKED") {
        act.appendChild(button("Record the photo as the attempt", () => guideAction(id, q.q, async () => {
          const r = await api("/api/sg/attempt", { id, q: q.q, photo: s.photo, send: false });
          const rec = r.data && r.data.record;
          return rec && rec.ok ? { cls: "ok", text: "Recorded. Send puts it on GitHub." } : { cls: "bad", text: (rec && rec.error) || "Not recorded." };
        }), "act"));
      } else if (s.status === "COMMITTED_NOT_PUSHED") {
        act.append(quote(s.attempt), button("Send", () => sendAttempt(id, q.q), "act wq-send", "Push the committed attempt to GitHub"));
      } else if (s.status === "AWAITING_RELEASE") {
        act.append(quote(s.attempt), button("Check for the answer", () => checkForAnswer(id, q.q), "plain wq-upd", "Update from GitHub: the answer comes in once it is released"));
      } else if (s.status === "ANSWER_NOT_PULLED") {
        act.append(quote(s.attempt), button("Bring in the answer", () => checkForAnswer(id, q.q), "act wq-upd", "Update from GitHub: the answer is there"));
      } else if (s.status === "ANSWER_HERE") {
        const holder = el("div", "wq-ans");
        if (s.attempt) act.appendChild(quote(s.attempt));
        act.append(button("Open the answer", (e, b) => { b.remove(); showAnswer(id, q.q, holder); }, "act wq-open", "The released answer, beside the attempt"), holder);
      } else if (s.status === "ANSWER_DELETED") {
        act.appendChild(button("Restore the answer", () => restoreAnswer(id, q.q), "act"));
      } else if (s.status === "WRONG_HEADING") {
        act.appendChild(button("Fix the heading", () => fixHeading(id, q.q), "act"));
      }
      c.appendChild(act);
      const m = W.sgMsg[k];
      if (m) {
        const mb = el("div", "wq-msg " + m.cls, m.text);
        const f = gitFold(m.git);
        if (f) mb.appendChild(f);
        c.appendChild(mb);
      }
      main.appendChild(c);
    }
  }
  T453.registerView({ top: "studyguide", render: (item, box) => renderGuide(String(item), box),
    title: (item) => workLabel(item) + " · attempts and answers",
    place: (item) => ({ kind: "work", it: workItems().get(item) || null, def: workDef(item) }) });

  // ---------- the client project (W8; 754's /project) ----------
  // Brief, Client files, Environment and Ask the client, on one page reached from the project's
  // items in the top bar. A request is written in the student's own words, shown back word for
  // word, and sent only once confirmed; the client carries at most two at a time.
  const projOf = (item) => String(item || "").split(":");
  const seenKey = (proj) => "ise453-proj-seen-" + proj;
  const seenReplies = (proj) => { try { return JSON.parse(store.get(seenKey(proj), "[]")); } catch (e) { return []; } };
  const onProject = (proj) => view.top === "project" && projOf(view.item)[0] === proj;
  async function loadProject(proj, update) {
    const r = await api("/api/project", { proj, update: update !== false });
    if (r.data && r.data.ok) W.proj[proj] = Object.assign(W.proj[proj] || {}, { data: r.data });
    return r.data;
  }
  async function renderProject(item, box) {
    const [proj, sec] = projOf(item);
    drawProject(proj, sec, box);
    await loadProject(proj, true);
    if (onProject(proj)) { drawProject(proj, sec, box); updateTodoCount(); }
  }
  function redrawProject(proj) { if (onProject(proj)) drawProject(proj, projOf(view.item)[1], T453.views.get("project").box); }
  const STATE_WORDS = { draft: "written, not sent", unsent: "committed here, not yet on GitHub", waiting: "waiting for the client", answered: "answered" };
  function drawProject(proj, sec, box) {
    const P = W.proj[proj] = W.proj[proj] || {}, d = P.data, it = workItems().get(proj);
    const main = layoutPage(pageInner(box));
    const dates = [];
    if (it && it.assigned) dates.push("assigned " + fmtDate(it.assigned.date));
    if (it && it.due) dates.push("due " + fmtDate(it.due.date) + ", 7:00 am");
    main.append(el("div", "kicker", dates.join(" · ")), el("h1", null, it ? it.label + (it.scope ? " (" + it.scope + ")" : "") : proj));
    const bar = el("div", "wck-bar");
    bar.append(button("Check for replies", async () => { P.msg = { cls: "wait", text: "Asking GitHub…" }; redrawProject(proj); const r = await loadProject(proj, true);
                        P.msg = r && r.update && !r.update.ok ? { cls: "bad", text: r.update.error } : { cls: "ok", text: "Updated from GitHub." }; await W.refreshState(true); await loadCourse(); updateTodoCount(); redrawProject(proj); }, "plain", "Update from GitHub: what the client has sent comes in"),
               button("‹ " + (it ? it.label : proj) + "'s page", () => go("work", "overview", "project-page", null, proj), "plain", "Its scripts and dates"));
    main.appendChild(bar);
    if (P.msg) main.appendChild(el("div", "wq-msg " + P.msg.cls, P.msg.text));
    if (!d) { main.appendChild(el("p", "empty", "Reading the project…")); return; }
    if (!d.repo) main.appendChild(el("div", "sample", "The course folder is not a git repository here, so requests cannot reach the client. In the course it is the student's work repository, cloned at setup."));
    const card = (secId, label, ico) => { const c = el("div", "card wp"); c.id = "wp-" + secId; c.appendChild(cardLabel(ico, label)); main.appendChild(c); return c; };
    const R = d.requests || { sent: [], replies: [], holdings: [] };
    // Brief
    const cb = card("brief", "Brief", "doc");
    if (d.brief && d.brief.text) cb.appendChild(mdBox(d.brief.text, "wp-brief"));
    else cb.appendChild(el("p", "empty", "The brief is released with the project."));
    // Client files
    const cf = card("files", "Client files", "folder");
    if (!(R.holdings || []).length) cf.appendChild(el("p", "empty", "Nothing from the client yet. What the client sends arrives in project/from-client/ on an update, once a request is answered."));
    for (const h of R.holdings || []) {
      const g = el("div", "wp-hold");
      g.appendChild(el("div", "wp-hname", h.item + "/" + (h.arrived ? "  ·  arrived " + h.arrived.slice(0, 10) : "")));
      for (const f of h.files) {
        const fb = button(f.split("/").pop(), async (e, b) => {
          const r = await api("/api/view", { rel: f });
          const pre = el("pre", "wp-file", r.data && r.data.text != null ? r.data.text : "Not a text file.");
          b.after(pre); b.disabled = true;
        }, "plain wp-fbtn", f);
        g.appendChild(fb);
      }
      cf.appendChild(g);
    }
    // Environment
    const ce = card("env", "Environment", "cube");
    const env = d.env || {};
    ce.appendChild(el("p", "wp-p", "Scripts in " + env.folder + "/ run in the project's own environment: a copy of the course's, made the first time one of them runs or Julia opens there, where a package added stays with the project."));
    ce.appendChild(el("p", "wp-p", env.own ? (env.added && env.added.length ? "Made. Added beyond the course's packages: " + env.added.join(", ") + "." : "Made, with nothing added beyond the course's packages yet.") : "Not made yet."));
    const ej = button("Open Julia here ↗", async () => { const r = await openJuliaHere(env.folder, "project-page"); P.envMsg = r && r.ok ? (r.dry ? "In the use-case scripts no window is opened. It would run: " + r.command + ". " : "Opened Julia in a window of its own, in " + env.folder + ". ") + r.note : (r && r.reason) || "Julia's window could not be opened."; redrawProject(proj); }, "plain wp-julia", "Julia's own REPL in " + env.folder + "/, in the project's environment: ] add keeps a package there");
    ce.appendChild(ej);
    if (P.envMsg) ce.appendChild(el("div", "wq-msg ok", P.envMsg));
    // Ask the client
    const ca = card("ask", "Ask the client", "group");
    ca.appendChild(el("p", "wp-p", "A request goes to the client in the student's own words, exactly as written; the dashboard writes it as a file and pushes it, as 754's courier did. The client carries at most two requests at a time."));
    ca.appendChild(el("div", "wp-rule" + (R.can_ask === false ? " full" : ""), R.words || ""));
    const unsent = (R.sent || []).filter(s => s.state === "unsent");
    if (unsent.length) ca.appendChild(button("Send again", async () => { const r = await api("/api/project/resend", { proj }); P.askMsg = sendMsg(r.data); await loadProject(proj, false); redrawProject(proj); }, "plain", unsent.length + " request(s) committed here but not yet on GitHub"));
    if (R.can_ask === false) {
      ca.appendChild(el("p", "wp-p dim", "Ask the next once something comes back for one of the two: Check for replies brings it in."));
    } else if (P.review != null) {
      // Shown back, word for word, before anything is written or sent.
      const box2 = el("div", "wp-review");
      box2.append(el("div", "lab", "This goes to the client exactly as written:"), el("blockquote", "wp-quote", P.review));
      const row = el("div", "wq-btns");
      row.append(button("Send it to the client", async (e, b) => {
        b.disabled = true;
        P.askMsg = { cls: "wait", text: "Sending…" }; redrawProject(proj);
        const r = await api("/api/project/ask", { proj, text: P.review });
        const a = r.data || {};
        track("ask-client", { proj, ok: !!a.ok, kind: a.kind, chars: P.review.length });
        if (a.ok || a.committed) { P.review = null; P.draft = ""; }
        else P.review = null;      // back to the box, the words kept in it
        P.askMsg = a.ok ? { cls: "ok", text: "Sent. " + (a.note || ""), git: a.git } : { cls: "bad", text: a.error || "Not sent.", git: a.git };
        await loadProject(proj, false);
        await W.refreshState(true); await loadCourse(); updateTodoCount();
        redrawProject(proj);
      }, "act wp-send"), button("Change it", () => { P.review = null; redrawProject(proj); }, "plain"));
      box2.appendChild(row);
      ca.appendChild(box2);
    } else {
      const ta = el("textarea", "wq-text wp-text");
      ta.rows = 3; ta.placeholder = "In plain words: what is needed from the client, and what it is for.";
      ta.value = P.draft || "";
      ta.addEventListener("input", () => { P.draft = ta.value; });
      const rv = button("Review the request", () => { if (!ta.value.trim()) { P.askMsg = { cls: "bad", text: "Write the request first." }; redrawProject(proj); return; } P.review = ta.value; P.askMsg = null; redrawProject(proj); }, "act wp-reviewbtn", "Shows the request back, word for word, before it is sent");
      ca.append(ta, rv);
    }
    if (P.askMsg) { const mb = el("div", "wq-msg " + P.askMsg.cls, P.askMsg.text); const f = gitFold(P.askMsg.git); if (f) mb.appendChild(f); ca.appendChild(mb); }
    // Requests and replies
    const cr = card("requests", "Requests and replies", "list");
    if (!(R.sent || []).length && !(R.replies || []).length) cr.appendChild(el("p", "empty", "No request yet."));
    for (const s of [...(R.sent || [])].reverse()) {
      const r = el("div", "wp-req " + s.state);
      r.dataset.name = s.name;
      r.append(el("blockquote", "wp-quote", s.text), el("div", "wp-meta", "Asked " + (s.made_at || "").replace("T", " ").slice(0, 16) + " UTC · " + (STATE_WORDS[s.state] || s.state)));
      for (const rf of s.replies || []) {
        const rep = (R.replies || []).find(x => x.file === rf);
        if (rep) r.appendChild(replyBox(rep));
      }
      cr.appendChild(r);
    }
    const loose = (R.replies || []).filter(x => !(x.answers || []).length);
    for (const rep of loose) cr.appendChild(replyBox(rep));
    // What is shown is seen: To do's "a reply from the client" goes.
    store.set(seenKey(proj), JSON.stringify((R.replies || []).map(x => x.name)));
    if (sec) { const t = $("wp-" + (sec === "ask" ? "ask" : sec)); if (t) setTimeout(() => t.scrollIntoView({ block: "start" }), 0); }
  }
  function replyBox(rep) {
    const b = el("div", "wp-reply");
    b.append(el("div", "wp-meta", "From the client, " + (rep.arrived || "").replace("T", " ").slice(0, 16) + " UTC · " + rep.name), el("pre", "wp-rtext", rep.text || "(not a text file)"));
    return b;
  }
  // The AI panel's place at a project's page, and the request as typed in its box (B3, src/features/ProjectAdvice.jl):
  // the project's own id, so the reach and the panel's guidance follow it; the words under review count as the draft.
  if (T453.link) {
    T453.link.places.project = (item) => ({ kind: "project", id: projOf(item)[0], title: workLabel(projOf(item)[0]) });
    T453.link.draft = (proj) => { const P = W.proj[proj]; const text = P ? (P.review != null ? P.review : P.draft || "") : ""; return text ? { proj, text, reviewing: !!(P && P.review != null) } : null; };
  }
  T453.registerView({ top: "project", render: (item, box) => renderProject(item, box),
    title: (item) => workLabel(projOf(item)[0]) + ({ brief: " · Brief", files: " · Client files", env: " · Environment", ask: " · Ask the client" }[projOf(item)[1]] || ""),
    place: (item) => ({ kind: "work", it: workItems().get(projOf(item)[0]) || null, def: workDef(projOf(item)[0]) }) });

  // ---------- the top bar's items for an assignment ----------
  // At a question's script, Check stands with the run commands, before Submit (round 4, card 4);
  // on a homework's page, Check is in the bar, for the whole assignment.
  T453.registerPlaceItem({ id: "work-check", order: 90, places: ["class", "work", "unfiled", "other"], render(p, bar) {
    const act = $("check");
    if (act) act.hidden = true;
    if (p.kind !== "work" || !p.it || !homeworkQs(p.it.id)) return;
    const q = scriptQ(p.it.id), c = W.checks[p.it.id];
    const run = c && c.running ? "…" : "";
    if (q && act) {
      act.hidden = false;
      act.querySelector(".lbl").textContent = "Check" + run;
      act.title = "Check " + q.short + ": the mechanical checks before it is submitted: its files, whether it runs, the check names and verdicts. Nothing is graded, kept or sent.";
      act.onclick = (e) => { e.stopPropagation(); showPanel("check", "bar"); runCheck(p.it.id, q.id, "bar"); };
    } else if (!q) bar.item("Check" + run, view.top === "check", () => go("check", p.it.id, "bar", null, p.it.id),
                  "The mechanical checks of " + p.it.label + " before it is submitted. Nothing is graded, kept or sent.", null, "wcheck");
  } });
  T453.registerPlaceItem({ id: "work-guide", order: 80, places: ["work"], render(p, bar) {
    if (!p.it || !p.def || !p.def.problems) return;
    bar.item("Attempts", view.top === "studyguide", () => go("studyguide", p.it.id, "bar", null, p.it.id),
             p.it.label + ": each question's attempt, its status, and its answer once released", null, "wsg");
  } });
  T453.registerPlaceItem({ id: "work-project", order: 80, places: ["work"], render(p, bar) {
    if (!p.it || p.it.kind !== "project") return;
    const sec = view.top === "project" ? projOf(view.item)[1] || "brief" : null;
    for (const [s, label, title] of [["brief", "Brief", "The project's brief: what the client wants"], ["files", "Client files", "What the client has sent, in project/from-client/"],
                                     ["env", "Environment", "The project's own Julia environment, where an added package stays"], ["ask", "Ask the client", "A request to the client, in the student's own words"]])
      bar.item(label, sec === s, () => go("project", p.it.id + ":" + s, "bar", null, p.it.id), title, null, "wproj-" + s);
  } });
  // Not drawn: keeps the Check tab beside a homework question's script only.
  T453.registerPlaceItem({ id: "work-check-tab", order: 1000, places: ["class", "work", "unfiled", "other"], render() { syncCheckTab(); } });

  // ---------- To do ----------
  T453.registerTodo(({ today }) => {
    const out = [], wg = wgit();
    // A homework's questions not yet submitted, on its due date.
    for (const it of workItems().values()) {
      const qs = it.kind === "homework" ? homeworkQs(it.id) : null;
      if (!qs || !it.due || it.due.date < today || (it.assigned && it.assigned.date > today)) continue;
      const left = qs.filter(q => { const st = qState(it.id, q); return q.kind === "agent" ? st.refs < (q.stages || 1) : !st.submitted; });
      if (left.length) out.push({ date: it.due.date, label: it.label + ": " + left.map(q => q.short).join(", ") + " not submitted", when: "due " + fmtDate(it.due.date), work: it.id,
                                  note: it.due.date === today ? left.map(q => q.short).join(", ") + " not submitted" : "",
                                  act: () => go("work", "overview", "todo", null, it.id) });
    }
    // A study guide's attempts saved or committed here but not on GitHub: no answer comes back yet.
    for (const [id, list] of Object.entries(wg.guides || {})) {
      const ns = list.filter(s => s.status === "SAVED_NOT_COMMITTED" || s.status === "COMMITTED_NOT_PUSHED").length;
      if (ns) out.push({ date: today, label: workLabel(id) + ": " + (ns === 1 ? "an attempt" : ns + " attempts") + " not sent", when: "now", fresh: true, work: id, note: (ns === 1 ? "an attempt" : ns + " attempts") + " not sent", act: () => go("studyguide", id, "todo", null, id) });
      const back = list.filter(s => s.status === "ANSWER_NOT_PULLED").length;
      if (back) out.push({ date: today, label: workLabel(id) + ": " + (back === 1 ? "an answer" : back + " answers") + " on GitHub", when: "now", fresh: true, work: id, note: (back === 1 ? "an answer" : back + " answers") + " on GitHub", act: () => go("studyguide", id, "todo", null, id) });
    }
    // A reply from the client not yet read on the project's page.
    for (const [proj, pr] of Object.entries(wg.projects || {})) {
      const seen = seenReplies(proj), fresh = (pr.replies || []).filter(r => !seen.includes(r.name)).length;
      if (fresh) out.push({ date: today, label: workLabel(proj) + ": " + (fresh === 1 ? "a reply" : fresh + " replies") + " from the client", when: "now", fresh: true, work: proj, note: (fresh === 1 ? "a reply" : fresh + " replies") + " from the client", act: () => go("project", proj + ":requests", "todo", null, proj) });
    }
    return out;
  });
})();
