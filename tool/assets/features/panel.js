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
  // The head (round 4, card 5): AI panel, then how the assistant stands as a dot and one word;
  // the place is on the talk's place lines, not here.
  const title = el("span", "aip-title", "AI panel");
  const status = el("span", "aip-status"); status.id = "aip-status";
  const hideB = el("button", "aip-x", "–"); hideB.id = "aip-hide"; hideB.title = "Hide the panel; the assistant keeps listening (AI panel in the status bar brings it back)";
  const closeB = el("button", "aip-x", "✕"); closeB.id = "aip-close"; closeB.title = "Close the panel: the assistant leaves it";
  head.append(title, status, el("span", "aip-sp"), hideB, closeB);
  // Where to look when a reply is slow: only after 20 seconds of working with no reply.
  const slow = el("div", "aip-slow"); slow.id = "aip-slow"; slow.hidden = true;
  slow.textContent = "No reply for 20 seconds: look at the assistant's terminal; it may be asking for an approval.";
  const start = el("div", "aip-start"); start.id = "aip-start"; start.hidden = true;
  const log = el("div", "aip-log"); log.id = "aip-log";
  const input = el("div", "aip-input");
  const ta = el("textarea"); ta.id = "aip-text"; ta.rows = 2;
  const HINT = "Write to the assistant (Enter sends; Shift+Enter, a new line; ↑, an earlier message)";
  ta.placeholder = HINT;
  const sendB = el("button", "aip-send", "Send"); sendB.id = "aip-send";
  input.append(ta, sendB);
  box.append(head, slow, start, log, input);
  $("shell").appendChild(box);

  // The status bar's way in, beside the AI line (Open Claude Code is the panel's own start, round 3, card 6).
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
  // Only what was said shows (round 4, card 5): the student's messages, the assistant's replies, its
  // proposed changes and runs, with the session and place lines. The dashboard's notes (the panel
  // opened, the assistant left, a decision) still reach the assistant and the features, unseen.
  const shownEntry = (e) => e.who === "student" || e.kind === "say" || e.kind === "proposal" || e.kind === "ran";
  // Sessions (his live test of 12/08): each assistant's start is a dashed line, "New session" and
  // its time; the sessions before it fold, all together, into one line, "Earlier · 2 sessions"
  // (round 4, card 5; one line each before), which opens on a click, so what is new stands apart.
  let blk = null, sec = null, earlier = null;
  const hhmm = (at) => {                               // an entry's time, "14:05:09", as "2:05 pm"
    const m = /^(\d{1,2}):(\d{2})/.exec(at || "");
    if (!m) return "";
    const h = +m[1];
    return (h % 12 || 12) + ":" + m[2] + (h < 12 ? " am" : " pm");
  };
  function foldBlk(b, on) {
    b.node.classList.toggle("fold", on);
    b.head.setAttribute("aria-expanded", on ? "false" : "true");
    b.cnt.textContent = on ? " · " + b.n + (b.n === 1 ? " message" : " messages") : "";
  }
  function newBlk(e) {
    const node = el("div", "aip-blk"), head = el("button", "aip-bhead"), lab = el("span", "aip-blab"), cnt = el("span", "aip-pcnt");
    head.type = "button"; head.title = "Fold or open this session's talk";
    head.append(lab, cnt);
    head.hidden = !e;                                   // the talk before any session line: no line of its own until one comes
    const body = el("div", "aip-bbody");
    node.append(head, body);
    log.appendChild(node);
    const b = { node, head, lab, cnt, body, n: 0, at: e ? e.at : "" };
    lab.textContent = e ? "New session · " + hhmm(e.at) : "";
    head.addEventListener("click", () => foldBlk(b, !node.classList.contains("fold")));
    return b;
  }
  function foldEarlier(on) {
    earlier.node.classList.toggle("fold", on);
    earlier.head.setAttribute("aria-expanded", on ? "false" : "true");
  }
  function session(e) {
    if (blk && blk.v) {                                 // the session before: under Earlier, its own line inside
      if (!earlier) {
        const node = el("div", "aip-blk aip-earlier"), head = el("button", "aip-bhead"), lab = el("span", "aip-blab"), body = el("div", "aip-bbody");
        head.type = "button"; head.title = "Open or fold the sessions before this one";
        head.appendChild(lab); node.append(head, body);
        log.insertBefore(node, blk.node);
        earlier = { node, head, lab, body, n: 0 };
        head.addEventListener("click", () => foldEarlier(!node.classList.contains("fold")));
      }
      blk.lab.textContent = blk.at ? "Session from " + hhmm(blk.at) : "Before the sessions";
      blk.head.hidden = false;
      foldBlk(blk, false);
      earlier.body.appendChild(blk.node);
      earlier.n++;
      earlier.lab.textContent = "Earlier · " + earlier.n + (earlier.n === 1 ? " session" : " sessions");
      foldEarlier(true);
    } else if (blk && blk.at) blk.head.hidden = true;   // a session with nothing shown: its line gives way to the new one
    blk = newBlk(e);
    sec = null;
  }
  // One conversation, marked by place (round 3, card 2): a line names the place wherever the
  // student wrote from a new one, and the talk at earlier places folds to that line (a click
  // opens it). The assistant's replies stay under the place of what they answer.
  function foldSec(s, on) {
    s.node.classList.toggle("fold", on);
    s.head.setAttribute("aria-expanded", on ? "false" : "true");
    s.cnt.textContent = on ? " · " + s.n + (s.n === 1 ? " message" : " messages") : "";
  }
  function bodyFor(e) {
    const w = e.where || "";
    // The assistant's words stay under what they answer; a run or a proposed change acts on the
    // script at its own place, so it starts that place's line as the student's entries do.
    const acts = e.kind === "ran" || e.kind === "proposal";
    if (sec && ((e.who === "assistant" && !acts) || !w || w === sec.where)) return sec;
    if (sec) foldSec(sec, true);
    const node = el("div", "aip-sec"), head = el("button", "aip-place"), cnt = el("span", "aip-pcnt");
    head.type = "button"; head.title = "Fold or open the talk at this place";
    head.append(el("span", "aip-plab", w || "The dashboard"), cnt);
    const body = el("div", "aip-sbody");
    node.append(head, body);
    if (!blk) blk = newBlk(null);
    blk.body.appendChild(node);
    const s = { node, head, cnt, body, where: w, n: 0 };
    head.addEventListener("click", () => foldSec(s, !node.classList.contains("fold")));
    foldSec(s, false);
    return (sec = s);
  }
  function add(e) {
    if (e.kind === "session") { session(e); toEnd(); fire(e.kind, e); return; }
    if (!shownEntry(e)) {                                // kept in the log, unseen, for whoever reads it
      const n = entryNode(e); n.hidden = true;
      if (!blk) blk = newBlk(null);
      (sec ? sec.body : blk.body).appendChild(n);
      fire(e.kind, e);
      return;
    }
    const s = bodyFor(e);
    if (e.who === "student" || e.kind === "say") { s.n++; blk.n++; }
    blk.v = (blk.v || 0) + 1;                            // entries shown: a session with none does not go under Earlier
    if (s.node.classList.contains("fold")) foldSec(s, false);
    if (blk.node.classList.contains("fold")) foldBlk(blk, false);
    s.body.appendChild(entryNode(e));
    if (stick || e.who === "student") toEnd();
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
    // Level 4: the student says what the change will do before it is applied (card 5, 12/12).
    const pred = d.predict ? el("input", "aip-predict") : null;
    if (pred) {
      pred.type = "text"; pred.placeholder = "What will this change do when the script runs?";
      pred.setAttribute("aria-label", "Your prediction of what this change will do");
      const ready = () => { const v = pred.value.trim(); return v.length >= 4 && !/^(\?|-|tbd|todo|idk|none|n\/a|na|nothing|skip)$/i.test(v); };
      acc.disabled = true; acc.title = "Write your prediction first";
      pred.addEventListener("input", () => { acc.disabled = !ready(); acc.title = acc.disabled ? "Write your prediction first" : "Apply the change to the script and save it"; });
      d._pred = () => pred.value.trim();
    }
    acc.addEventListener("click", () => accept(d, n));
    rej.addEventListener("click", () => decide(d, n, "rejected"));
    btns.append(acc, rej);
    const st = el("span", "aip-pstate");
    n.append(h, why, diff, msg);
    if (pred) n.append(pred);
    n.append(btns, st);
    P.cards.set(d.id, n);
    showPropState(d.id, d.state || "pending");
    return n;
  }
  function showPropState(id, state) {
    const n = P.cards.get(id);
    if (!n) return;
    n.dataset.state = state;
    n.querySelector(".aip-pbtns").hidden = state !== "pending";
    const pi = n.querySelector(".aip-predict");
    if (pi) pi.hidden = state !== "pending";
    n.querySelector(".aip-pstate").textContent = state === "accepted" ? "✓ Accepted: applied and saved" : state === "rejected" ? "Rejected" : "";
  }
  function propMsg(n, text, buttons) {
    const m = n.querySelector(".aip-pmsg");
    m.innerHTML = ""; m.hidden = !text;
    if (text) m.appendChild(el("span", null, text));
    for (const [label, fn] of buttons || []) { const b = el("button", null, label); b.addEventListener("click", fn); m.appendChild(b); }
  }
  async function decide(d, n, decision) {
    const r = await api("/api/panel/decide", { id: d.id, decision, prediction: decision === "accepted" && d._pred ? d._pred() : "" });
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
      if (s.cursor < P.cursor) { P.cursor = 0; log.innerHTML = ""; sec = blk = earlier = null; P.cards.clear(); return; }   // a fresh panel (the server restarted): all again next time
      for (const e of s.entries) if (e.n > P.cursor) { P.cursor = e.n; add(e); }
      for (const [id, st] of Object.entries(s.proposals || {})) showPropState(Number(id), st);
      const was = P.state;
      P.state = s;
      if (s.open && box.hidden && !P.hidden) showBox(true);
      if (!s.open && !box.hidden) showBox(false);
      render(s);
      if (stick) toEnd();                                // the latest in view, as the talk and the head change height
      if (!was || was.status !== s.status) fire("status", s);
    } finally { busy = false; }
  }
  // One word for how the assistant stands (round 4, card 5); the server's sentence is its tooltip.
  function statusWord(s) {
    const w = s.words || "";
    if (s.status === "off") {
      const what = /No script open/.test(w) ? "No script open" : /closed/i.test(w) ? "Closed" : "AI off here";
      return /the assistant is waiting/.test(w) ? "Waiting: " + what : what;
    }
    return { none: "No assistant", waiting: "Listening", working: "Working", ended: "Left" }[s.status] || w;
  }
  let workSince = 0;
  function render(s) {
    const pl = s.place || {};
    status.dataset.s = s.status;
    status.textContent = statusWord(s);
    status.title = s.words + (pl.title ? " (" + pl.title + ")" : "");
    if (s.status !== "working") workSince = 0;
    else if (!workSince) workSince = Date.now();
    slow.hidden = !(workSince && Date.now() - workSince >= 20000);
    const none = s.status === "none" || s.status === "ended";
    if (none && start.hidden) renderStart(s);
    start.hidden = !none;
    const off = s.status === "off";
    ta.disabled = sendB.disabled = off;
    ta.placeholder = off ? s.words + "." : HINT;
    sb.dataset.s = s.status;
    sb.title = "The AI panel: " + s.words + ".";
  }
  function showBox(on) {
    box.hidden = !on;
    document.body.classList.toggle("aipon", on);
    if (on) { P.unread = 0; badge.hidden = true; stick = true; toEnd(); }
    if (window.fitBar) try { fitBar(); } catch (e) {}
    if (cm) setTimeout(() => cm.refresh(), 0);              // the script's pane changed width
  }
  // The log opens at its end, the latest in view, as a chat does (his live test of 12/08: it opened
  // at the top), and stays there as entries come unless the student has scrolled up to read.
  let stick = true;
  function toEnd() {
    log.scrollTop = log.scrollHeight;
    requestAnimationFrame(() => { if (stick) log.scrollTop = log.scrollHeight; });
  }
  log.addEventListener("scroll", () => { stick = log.scrollHeight - log.scrollTop - log.clientHeight < 40; });
  setInterval(poll, 1000);
  T453.onCourse(() => { poll(); });

  // ---------- the student's side ----------
  // The student's own earlier messages, recalled as Claude Code's prompt recalls them (asked for in
  // the live test of 2026-12-08): ↑ on the box's first line brings back the one before, ↓ on its
  // last line the one after and then the draft that was being written. The last 50 are kept in
  // this browser, so a reload keeps them.
  const HIST_KEY = "ise453-panel-history", HIST_MAX = 50;
  let hist = [];
  try { const v = JSON.parse(localStorage.getItem(HIST_KEY) || "[]"); if (Array.isArray(v)) hist = v.filter(x => typeof x === "string"); } catch (e) {}
  let hi = hist.length, draft = "";
  function remember(text) {
    if (hist[hist.length - 1] !== text) hist.push(text);
    if (hist.length > HIST_MAX) hist = hist.slice(-HIST_MAX);
    try { localStorage.setItem(HIST_KEY, JSON.stringify(hist)); } catch (e) {}
    hi = hist.length; draft = "";
  }
  function recall(to) {
    if (hi === hist.length) draft = ta.value;
    hi = to;
    ta.value = hi === hist.length ? draft : hist[hi];
    ta.setSelectionRange(ta.value.length, ta.value.length);
  }
  // True when the key moved through the messages (else the caret moves within the box as usual).
  function historyKey(e) {
    if (e.isComposing || e.shiftKey || e.altKey || e.ctrlKey || e.metaKey || ta.selectionStart !== ta.selectionEnd) return false;
    const at = ta.selectionStart;
    if (e.key === "ArrowUp" && hi > 0 && !ta.value.slice(0, at).includes("\n")) { recall(hi - 1); return true; }
    if (e.key === "ArrowDown" && hi < hist.length && !ta.value.slice(at).includes("\n")) { recall(hi + 1); return true; }
    return false;
  }
  async function sendText() {
    const text = ta.value.trim();
    if (!text) return;
    const r = await P.send(text);
    if (r && r.ok) { ta.value = ""; remember(text); track("panel-send", { n: r.n }); }
    else toast((r && r.reason) || "Not sent.");
  }
  sendB.addEventListener("click", sendText);
  ta.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && !e.shiftKey && !e.isComposing) { e.preventDefault(); sendText(); }
    else if ((e.key === "ArrowUp" || e.key === "ArrowDown") && historyKey(e)) e.preventDefault();
    // Esc: from a recalled message back to the draft; else the box cleared (asked for 12/08).
    else if (e.key === "Escape" && !e.isComposing && ta.value) {
      e.preventDefault();
      if (hi < hist.length) recall(hist.length);
      else { ta.value = ""; draft = ""; }
    }
  });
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
