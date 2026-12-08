"use strict";
// The AI panel, the page's half (docs/panel.md; the server's half is src/features/Panel.jl).
//
// One panel for the whole dashboard, docked at the right of the window beside whatever is shown
// (a script, a class day, a lecture's page: never inside a lecture's content, which stays static).
// The student types in it; the student's own assistant (Claude Code, or any assistant that speaks
// MCP through the course plugin's relay) answers in it through panel_wait and panel_say. Its head
// says how the assistant stands: no assistant connected (with how to start one), listening,
// working, left, or AI off here. A change the assistant proposes (reach 4 and up) shows as a card
// with Accept and Reject; Accept applies it into the editor and saves it, asking first when the
// editor holds edits not yet saved.
//
// For other features (window.T453.panel):
//   open({ place, reason })   show the panel and open it on the server; `reason`, if given, is an
//                             entry the assistant reads first (the review: "the what-if is saved")
//   close(reason)             close it: the assistant's next panel_wait answers "closed"
//   on(kind, fn)              fn(entry) for each new entry of that kind: "say", "end", "record" (a
//                             feature's own, posted on the server with panel_post!), "proposal",
//                             "decision", "ran", "text", "open", "close"; and "status", fn(state)
//   note(text, kind)          an entry from the dashboard that the assistant reads (a nudge)
//   send(text)                an entry as the student typed it
//   hide(), show()            out of the way and back; the assistant keeps listening
//   state                     the server's last answer: open, status, words, place, reach, ...
(function () {
  const P = T453.panel = { cursor: 0, handlers: {}, state: null, hidden: false, unread: 0, cards: new Map() };

  // ---------- the panel ----------
  const box = el("aside", "aip"); box.id = "aipanel"; box.hidden = true; box.setAttribute("aria-label", "AI panel");
  const head = el("div", "aip-head");
  const title = el("span", "aip-title", "AI panel");
  const where = el("span", "aip-where");
  const hideB = el("button", "aip-x", "–"); hideB.id = "aip-hide"; hideB.title = "Hide the panel; the assistant keeps listening (AI panel in the status bar brings it back)";
  const closeB = el("button", "aip-x", "✕"); closeB.id = "aip-close"; closeB.title = "Close the panel: the assistant leaves it";
  head.append(title, where, el("span", "aip-sp"), hideB, closeB);
  const status = el("div", "aip-status"); status.id = "aip-status";
  const start = el("div", "aip-start"); start.id = "aip-start"; start.hidden = true;
  const log = el("div", "aip-log"); log.id = "aip-log";
  const input = el("div", "aip-input");
  const ta = el("textarea"); ta.id = "aip-text"; ta.rows = 2;
  ta.placeholder = "Write to the assistant (Enter sends; Shift+Enter, a new line)";
  const sendB = el("button", "aip-send", "Send"); sendB.id = "aip-send";
  input.append(ta, sendB);
  box.append(head, status, start, log, input);
  $("shell").appendChild(box);

  // The status bar's way in, beside Open Claude Code.
  const sb = el("button", "sbi", ""); sb.id = "sb-panel";
  sb.append(el("span", "aip-dot"), el("span", null, "AI panel"));
  const badge = el("span", "aip-badge"); badge.hidden = true; sb.appendChild(badge);
  sb.title = "The AI panel: write to the assistant and read its replies, beside the script or page";
  ($("c-claude") || $("c-ai")).after(sb);

  // ---------- the start block: no assistant yet ----------
  function renderStart(s) {
    start.innerHTML = "";
    if (s.claude) {
      const b = el("button", "aip-go", "Open Claude Code ↗"); b.id = "aip-claude";
      b.title = "Claude Code in a terminal of its own, in the course folder, already listening in this panel";
      b.addEventListener("click", () => T453.link.open("panel"));
      start.append(b, el("p", "aip-hint", "Starts Claude Code listening here. Approve the course's link in its terminal if asked."));
    } else {
      start.append(el("p", "aip-hint", "Claude Code is not installed, or the dashboard cannot find it: the course's setup page says how to install it."));
    }
    const p = el("p", "aip-hint", "Another assistant with the course's link (its setup is in the course's AGENTS.md): say to it");
    const line = el("code", "aip-line", s.line || ""); line.id = "aip-line";
    const cp = el("button", "aip-copy", "Copy");
    cp.addEventListener("click", () => { copyText(s.line || ""); toast("Copied: paste it to the assistant."); });
    const row = el("div", "aip-linerow"); row.append(line, cp);
    start.append(p, row);
  }

  // ---------- entries ----------
  function fire(kind, x) { for (const fn of P.handlers[kind] || []) T453.call(fn, x); }
  function linkOut(node) { for (const a of node.querySelectorAll("a[href]")) { a.target = "_blank"; a.rel = "noopener"; } return node; }
  function entryNode(e) {
    const k = e.kind, who = e.who;
    let n;
    if (who === "student") { n = el("div", "aip-e aip-me"); n.appendChild(el("div", "aip-b", e.text)); }
    else if (k === "say") { n = el("div", "aip-e aip-ai"); n.appendChild(linkOut(mdBox(e.text, "aip-b aip-md"))); }
    else if (k === "proposal") n = proposalNode(e);
    else n = el("div", "aip-e aip-note aip-" + k, e.text);
    n.dataset.n = e.n; n.dataset.kind = k; n.dataset.who = who;
    n.title = e.at || "";
    return n;
  }
  function add(e) {
    const near = log.scrollHeight - log.scrollTop - log.clientHeight < 60;
    log.appendChild(entryNode(e));
    if (near || e.who === "student") log.scrollTop = log.scrollHeight;
    if (e.who !== "student" && (box.hidden || P.hidden)) { P.unread++; badge.textContent = String(P.unread); badge.hidden = false; }
    fire(e.kind, e);
  }

  // ---------- a proposed change: Accept applies it, Reject leaves the script as it is ----------
  function proposalNode(e) {
    const d = e.data || {};
    const n = el("div", "aip-e aip-prop");
    const h = el("div", "aip-ph");
    h.append(el("b", null, "Change " + d.id), el("span", null, " · " + d.rel + ", line " + d.line));
    const why = el("div", "aip-why", d.why || e.text);
    const diff = el("div", "aip-diff");
    const lines = (s, cls, mark) => { if (s === "") return; for (const l of s.split("\n")) diff.appendChild(el("div", cls, mark + " " + l)); };
    lines(d.old || "", "del", "−"); lines(d.new || "", "ins", "+");
    if (!d.old) diff.prepend(el("div", "aip-at", "added at the end"));
    const msg = el("div", "aip-pmsg"); msg.hidden = true;
    const btns = el("div", "aip-pbtns");
    const acc = el("button", "aip-acc", "Accept"), rej = el("button", "aip-rej", "Reject");
    acc.title = "Apply the change to the script and save it"; rej.title = "Leave the script as it is";
    acc.addEventListener("click", () => accept(d, n));
    rej.addEventListener("click", () => decide(d, n, "rejected"));
    btns.append(acc, rej);
    const st = el("span", "aip-pstate");
    n.append(h, why, diff, msg, btns, st);
    P.cards.set(d.id, n);
    showPropState(d.id, d.state || "pending");
    return n;
  }
  function showPropState(id, state) {
    const n = P.cards.get(id);
    if (!n) return;
    n.dataset.state = state;
    n.querySelector(".aip-pbtns").hidden = state !== "pending";
    n.querySelector(".aip-pstate").textContent = state === "accepted" ? "✓ Accepted: applied and saved" : state === "rejected" ? "Rejected" : "";
  }
  function propMsg(n, text, buttons) {
    const m = n.querySelector(".aip-pmsg");
    m.innerHTML = ""; m.hidden = !text;
    if (text) m.appendChild(el("span", null, text));
    for (const [label, fn] of buttons || []) { const b = el("button", null, label); b.addEventListener("click", fn); m.appendChild(b); }
  }
  async function decide(d, n, decision) {
    const r = await api("/api/panel/decide", { id: d.id, decision });
    if (r.data && r.data.ok) { showPropState(d.id, decision); propMsg(n, ""); track("panel-" + decision, { id: d.id, rel: d.rel }); }
    else propMsg(n, (r.data && r.data.reason) || "Could not record the choice.");
    return r.data;
  }
  async function accept(d, n, onTop) {
    if (!file || file.rel !== d.rel) {
      if (!(await openFile(d.rel, "panel"))) return propMsg(n, "Could not open " + d.rel + ".");
      syncViewToFile();
    } else if ($("view-tool").hidden) syncViewToFile();
    if (!onTop && !cm.isClean(cleanGen)) {
      return propMsg(n, "The script has edits not saved yet. Apply the change on top of them?",
                     [["Apply on top", () => accept(d, n, true)], ["Not now", () => propMsg(n, "")]]);
    }
    const text = cm.getValue();
    let from, to, put = d.new;
    if (!d.old) { from = to = cm.posFromIndex(text.length); if (text && !text.endsWith("\n")) put = "\n" + put; }
    else {
      const i = text.indexOf(d.old);
      if (i < 0 || text.indexOf(d.old, i + 1) >= 0) return propMsg(n, "The change no longer fits the script as it is now (its old lines are not there once). Reject it, or ask for a new one.");
      from = cm.posFromIndex(i); to = cm.posFromIndex(i + d.old.length);
    }
    cm.replaceRange(put, from, to, "+panel");
    const end = cm.posFromIndex(cm.indexFromPos(from) + put.length);
    const mk = cm.markText(from, end, { className: "inserted" });
    setTimeout(() => mk.clear(), 4000);
    cm.scrollIntoView({ from, to: end }, 80);
    if (!(await saveNow())) return propMsg(n, "Applied in the editor, but not saved: " + $("savestate").textContent + ".");
    return decide(d, n, "accepted");
  }

  // ---------- the state: asked every second ----------
  let busy = false;
  async function poll() {
    if (busy || !cstate) return;
    busy = true;
    try {
      const r = await api("/api/panel/state", { after: P.cursor });
      const s = r.data;
      if (!s || !s.ok) return;
      if (s.cursor < P.cursor) { P.cursor = 0; log.innerHTML = ""; P.cards.clear(); return; }   // a fresh panel (the server restarted): all again next time
      for (const e of s.entries) if (e.n > P.cursor) { P.cursor = e.n; add(e); }
      for (const [id, st] of Object.entries(s.proposals || {})) showPropState(Number(id), st);
      const was = P.state;
      P.state = s;
      if (s.open && box.hidden && !P.hidden) showBox(true);
      if (!s.open && !box.hidden) showBox(false);
      render(s);
      if (!was || was.status !== s.status) fire("status", s);
    } finally { busy = false; }
  }
  function render(s) {
    const pl = s.place || {};
    where.textContent = pl.title ? "· " + pl.title : "";
    status.dataset.s = s.status;
    status.textContent = s.words + (s.status === "working" ? " (if nothing comes, look at its terminal: it may be asking for an approval)" : "");
    const none = s.status === "none" || s.status === "ended";
    if (none && start.hidden) renderStart(s);
    start.hidden = !none;
    const off = s.status === "off";
    ta.disabled = sendB.disabled = off;
    ta.placeholder = off ? s.words + "." : "Write to the assistant (Enter sends; Shift+Enter, a new line)";
    sb.dataset.s = s.status;
    sb.title = "The AI panel: " + s.words + ".";
  }
  function showBox(on) {
    box.hidden = !on;
    document.body.classList.toggle("aipon", on);
    if (on) { P.unread = 0; badge.hidden = true; log.scrollTop = log.scrollHeight; }
    if (window.fitBar) try { fitBar(); } catch (e) {}
    if (cm) setTimeout(() => cm.refresh(), 0);              // the script's pane changed width
  }
  setInterval(poll, 1000);
  T453.onCourse(() => { poll(); });

  // ---------- the student's side ----------
  async function sendText() {
    const text = ta.value.trim();
    if (!text) return;
    const r = await P.send(text);
    if (r && r.ok) { ta.value = ""; track("panel-send", { n: r.n }); }
    else toast((r && r.reason) || "Not sent.");
  }
  sendB.addEventListener("click", sendText);
  ta.addEventListener("keydown", (e) => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); sendText(); } });
  hideB.addEventListener("click", () => P.hide());
  closeB.addEventListener("click", () => P.close());
  sb.addEventListener("click", () => { if (box.hidden) P.open(); else P.hide(); });

  // ---------- for other features ----------
  P.open = async (o = {}) => {
    P.hidden = false;
    showBox(true);
    if (T453.link) await T453.link.sync();
    const r = await api("/api/panel/open", { place: o.place || null, reason: o.reason || "" });
    track("panel-open", { reason: o.reason || "" });
    await poll();
    ta.focus();
    return r.data;
  };
  P.close = async (reason) => {
    P.hidden = false;
    showBox(false);
    const r = await api("/api/panel/close", { reason: reason || "" });
    track("panel-close", {});
    await poll();
    return r.data;
  };
  P.hide = () => { P.hidden = true; showBox(false); };
  P.show = () => { P.hidden = false; showBox(true); };
  P.on = (kind, fn) => { (P.handlers[kind] = P.handlers[kind] || []).push(fn); };
  P.send = async (text) => { const r = await api("/api/panel/send", { text }); await poll(); return r.data; };
  P.note = async (text, kind) => { const r = await api("/api/panel/send", { text, who: "dashboard", kind: kind || "note" }); await poll(); return r.data; };
  P.poll = poll;
})();
