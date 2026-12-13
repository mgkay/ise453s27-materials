"use strict";
// The link to the student's Claude Code, the page's half (round 15, Q6; link/README.md).
//
// - The page reports where the student is to the dashboard's server (POST /api/link/focus): the
//   script in front (when a script is shown), the place (a class day, a lecture, an assignment,
//   an activity, the review), whether the activity is closed, and the lines selected. It reports
//   on every change (checked each 600 ms, posted only when something changed) and whenever the
//   course state reloads (a release changes the reach without a change of place). The server
//   answers the reach in force, which the AI line shows (index.html, aiLine) and Claude Code's
//   course tools obey.
// - Open Claude Code: the AI panel's start, shown while no assistant is connected (round 3, card
//   6); the script's ⋯ menu, its right-click menu and ISE 453 ▾ open the panel. The server opens a
//   terminal running `claude` in the course folder; the page never names the folder.
//
// For other features: T453.link.sync() reports now and returns the server's answer;
// T453.link.setClosed(true) when the student closes an activity (every course tool then answers
// "closed"); T453.link.places[top] = () => ({ kind, id, title, script }) names the place of a view
// of its own (a view whose top is "review" is the review already), and with script (its path in
// the course folder) the script it works on, reported as the one in front while the view is shown.
(function () {
  const L = T453.link = { closed: false, key: "", state: null, places: {}, lastOpen: null, draft: null };
  T453.linkReach = null;

  function placeReport() {
    const tool = !$("view-tool").hidden, top = view.top, item = view.item, m = curMeeting;
    if (L.places[top]) { const p = T453.call(L.places[top], item); if (p) return p; }
    if (top === "meeting") {
      const lec = m && m.lecture ? m.lecture.id : "";
      if (item === "review") return { kind: "review", id: lec || (m ? m.date : ""), title: "Review " + lec };
      if (item === "inclass" && tool) { const a = actOf(m); return { kind: "activity", id: a ? (a.id || a.file || "") : "", title: a ? a.title : "In-class activity" }; }
      return { kind: "class", id: m ? m.date : "", title: m ? fmtDate(m.date) + " · " + mShort(m) : "Class day" };
    }
    if (top === "lecture") { const lr = lecById(curLec); return { kind: "lecture", id: curLec || "", title: "Lecture " + curLec + (lr ? ": " + lr.short : "") }; }
    if (top === "work") {
      if (curWork === UNFILED) return { kind: "work", id: "unfiled", title: "Other scripts" };
      return { kind: "work", id: curWork || "", title: workLabel(curWork) + (tool && ctx && ctx.qdef ? ", " + ctx.qdef.short : "") };
    }
    if (top === "other") return { kind: "other", id: "", title: "Other work" + (cstate.other ? ", " + cstate.other.name : "") };
    if (top === "review") return { kind: "review", id: String(item || ""), title: "Review " + String(item || "") };
    return { kind: top || "", id: String(item || ""), title: document.title.replace(/ · ISE 453$/, "") };
  }
  function report() {
    const tool = !$("view-tool").hidden && !!file;
    let sel = null;
    if (tool && cm) {
      const a = cm.getCursor("from"), b = cm.getCursor("to");
      sel = { from: a.line + 1, to: Math.max(a.line, b.ch === 0 && b.line > a.line ? b.line - 1 : b.line) + 1 };
    }
    const place = placeReport();         // a feature's view may name the script it works on (the workbench)
    // The client project's request as typed and not yet sent (B3): only from the project's own place.
    const draft = place.kind === "project" && L.draft ? L.draft(place.id) : null;
    return { rel: tool ? file.rel : String(place.script || ""), place, closed: L.closed, sel, draft };
  }
  // One report at a time, in order, so the server's focus and the AI line follow the last one.
  let chain = Promise.resolve(null);
  async function post(force) {
    if (!cstate || !view) return L.state;
    const r = report();
    const rel = r.place.kind === "work" ? (cstate.released || {})[curWork] : null;   // a release changes the reach
    const key = JSON.stringify([r, rel]);
    if (!force && key === L.key) return L.state;
    L.key = key;
    const res = await api("/api/link/focus", r);
    if (res.data && res.data.ok) {
      L.state = res.data;
      T453.linkReach = { rel: r.rel, reach: res.data.reach, place: r.place };
      if (file && ctx) renderAiLine();
    }
    return L.state;
  }
  L.sync = (force) => (chain = chain.then(() => post(force)).catch(() => L.state));
  L.setClosed = (flag) => { L.closed = !!flag; return L.sync(); };
  setInterval(() => { L.sync(); }, 600);
  T453.onCourse(() => { L.sync(true); });

  // ---------- Open Claude Code ----------
  // One press lands the student in the AI panel's loop (docs/panel.md): the panel opens, then
  // Claude Code starts with the course plugin's panel skill as its first prompt.
  async function openClaude(how) {
    track("open-claude", { how });
    if (saveTimer) await saveNow();          // Claude reads the script as it is on screen
    await L.sync();                          // Claude's first where_am_i finds the place as it is now
    const panel = !!T453.panel;
    if (panel && !(T453.panel.state && T453.panel.state.open)) await T453.panel.open();
    const r = await api("/api/link/open-claude", { panel });
    const d = r.data || {};
    L.lastOpen = d;
    toast(d.message || "Claude Code could not be opened.");
    return d;
  }
  L.open = openClaude;
  // One way in to the AI (round 3, card 6, his ruling of 12/08): the status bar keeps the AI line
  // and AI panel, and Claude Code starts from the panel's own start, shown only while no assistant
  // is connected; the menus open the panel. A second Claude Code, started while one listened,
  // answered the same entries on 12/08; the server refuses that too (/api/link/open-claude).
  const toPanel = (how) => {
    if (!T453.panel) return openClaude(how);
    track("ai-panel", { how });
    return T453.panel.state && T453.panel.state.open ? T453.panel.show() : T453.panel.open();
  };
  const SUB = "write to the assistant; Claude Code starts from there when none is listening";
  T453.registerCommand({ menu: "more", label: "AI panel", sub: SUB, act: () => toPanel("more-menu") });
  T453.registerCommand({ menu: "script", label: "AI panel", sub: "the assistant can read the lines selected here", act: () => toPanel("script-menu") });
  T453.registerCommand({ menu: "space", label: "AI panel", sub: SUB, act: () => toPanel("space"), when: (info) => !info.other });
})();
