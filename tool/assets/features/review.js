"use strict";
// The pre-class review (use case W12; round 15), the page half of src/features/Review.jl: ISE
// 754's /review as a form on the class day's Review page. Two or three of the lecture's code
// blocks, each predicted (a check named from the nine, then the expectation) before Run unlocks,
// then judged in one word; one what-if (the Nudge check); the talk in the shared AI panel (the
// follow-ups, the planted error, the big-idea backstop), which opens item 2 with its record or
// with Done; the two questions in the student's own words, with 754's one re-ask; the six, their
// answers shown only once all six are saved; the read-back, the change question, Submit. The server keeps the order and writes every answer to
// work/reviews/<stem>.md as it is given; this page only shows the state it returns. Open until
// 7:00 am on the class day; closed, it shows the file as it stands. docs/review.md.
(() => {
  let cur = null;          // /api/review's answer for the review on the page
  let lec = null;          // its lecture id
  let host = null;         // the box T453 gave the page
  let busy = false;
  const runs = {};         // this visit's run outputs, by "<lecture>:<item>"
  const picks = {};        // the six's choices before they are saved, by "<lecture>:<Q>"
  const drafts = {};       // text typed and not yet saved, kept across redraws
  const RV = window.T453Review = { state: () => cur, panel: null, reload: () => load() };   // reload: the record event's path, for W12's race check

  const DASH = " " + String.fromCharCode(8212) + " ";               // 754's heading separator
  const ui = (s) => String(s || "").split(DASH).join(": ");        // a heading label, for the page
  const reviews = () => (cstate && cstate.reviews) || {};
  const rinfo = (m) => (m && m.lecture && reviews()[m.lecture.id]) || null;

  // ---------- the seams: the class day's Review page, the bar's item, To do ----------
  T453.registerItem({ item: "review", render(m, box) {
    host = box;
    if (!m || !m.lecture) { box.appendChild(el("div", "inner rv")).appendChild(el("p", "empty", "This class day has no lecture, so no review.")); return; }
    if (lec !== m.lecture.id) { cur = null; lec = m.lecture.id; }
    box.appendChild(el("div", "inner rv")).appendChild(el("p", "empty rv-wait", "Opening the review…"));
    return load();
  } });
  // The bar shows Review while it is open (S3's rule, kept: until 7:00 am on its class day), ✓ once sent.
  T453.registerPlaceItem({ id: "review", order: 40, places: ["class"], render(p, bar) {
    const m = p.m, ri = rinfo(m);
    if (m && m.lecture && reviewOpen(m))
      bar.item("Review", view.top === "meeting" && curMeeting === m && view.item === "review", () => go("meeting", "review", "bar", m),
               "The review for lecture " + m.lecture.id + ", due " + fmtDate(m.date) + ", 7:00 am" + (ri && ri.submitted ? " (submitted)" : ""),
               ri && ri.submitted ? el("span", "s", "✓") : null);
  } });
  // To do: a review while it is open and not submitted; it replaces the dashboard's own rows.
  T453.registerTodo(({ today, later }) => meetings().filter(m => m.lecture && m.date >= today && m.date <= later)
    .filter(m => { const ri = rinfo(m); return ri && ri.status === "open" && !ri.submitted; })
    .map(m => ({ date: m.date, label: "Review " + m.lecture.id, when: fmtDate(m.date) + " 7:00 am", act: () => go("meeting", "review", "todo", m) })), "review");

  // ---------- the link (docs/link-ui.md): the review's place, and closed from its due time ----------
  // link.js names a class day's Review as the review; this adds the lecture's title. While a
  // closed review is on the page, the link is closed (every course tool answers so); leaving it
  // opens the link again. A review left open on the page past its due time is read again, closed.
  const onReview = () => !!view && view.top === "meeting" && view.item === "review" && !!lec;
  if (T453.link) {
    const prev = T453.link.places.meeting;
    T453.link.places.meeting = (it) => it === "review" && lec ? { kind: "review", id: lec, title: "Review " + (cur && cur.ok ? cur.title : lec) }
                                                              : prev ? prev(it) : null;
  }
  let closedHere = false, reread = "";
  function linkClosed() {
    const L = T453.link, here = onReview() && !!cur && !!cur.ok;
    if (here && cur.status === "open" && cur.due && !busy && reread !== lec + "@" + cur.due) {
      const c = clockNow();
      if (c.date + "T" + c.time >= cur.due.slice(0, 16)) { reread = lec + "@" + cur.due; load(); return; }   // once: the server's clock decides
    }
    if (!L) return;
    // Closed past the due time, and from the end of the run's talk (the record, or Done) to the
    // run's end: items 2 to 5 measure the student (754). The server's tools hold the same rule.
    const want = here && (cur.status === "closed" || !!cur.link_closed);
    if (want !== closedHere) { closedHere = want; L.setClosed(want); }
  }
  setInterval(linkClosed, 600);

  // ---------- the talk: the shared AI panel, between the what-if and item 2 ----------
  // The page opens the panel at the review's place when the talk becomes the step (once a run per
  // visit; Open the AI panel again at will); the panel's guidance and tools are the server's
  // (Review.jl). Item 2 opens when the assistant's record reaches the file (the panel's record
  // event, or the page's own look every two seconds) or when the student presses Done.
  const onTalk = () => onReview() && !!cur && !!cur.ok && !!cur.state && cur.state.next === "talk";
  const panelPlace = () => ({ kind: "review", id: lec, title: "Review " + (cur && cur.ok ? cur.title : lec) });
  let opened = "", lastLook = 0;
  function openPanel(force, after) {
    const P = T453.panel;
    if (!P || !P.open) return false;
    const key = lec + "#" + (cur.runs || 1) + (after ? "+after" : "");
    if (!force && opened === key) return false;
    opened = key;
    track("review", { lecture: lec, step: after ? "panel-open-after" : "panel-open" });
    T453.call(() => P.open({ place: panelPlace(), reason: (after ? "After the questions: the review of lecture " : "Talk it over: the review of lecture ") + lec }));
    return true;
  }
  function closePanel() { const P = T453.panel; if (P && P.close) T453.call(() => P.close("Done: the student ended the review's talk on the page.")); }
  if (T453.panel && T453.panel.on) T453.call(() => T453.panel.on("record", () => { if (onReview()) load(); }));
  setInterval(async () => {
    if (!onTalk() || busy || Date.now() - lastLook < 2000) return;
    lastLook = Date.now();
    const r = await api("/api/review", { id: lec });
    const d = r.data;
    if (!onTalk() || busy || !d || !d.ok || !d.state) return;
    if (d.state.next !== "talk" || d.plant_made !== cur.plant_made) { cur = d; draw(); linkClosed(); }
  }, 700);

  // Each load and step takes the next number; a load's answer is applied only if nothing began
  // after it (a step's answer is always applied), so a slow read cannot undo a step. A load asked
  // for during a step waits and runs once after the step's answer; a step is refused only while
  // another step is in flight.
  let gen = 0, acting = false, pending = false;
  async function load() {
    if (acting) { pending = true; return; }
    const mine = ++gen;
    busy = true;
    let r;
    try { r = await api("/api/review", { id: lec }); } finally { if (mine === gen) busy = false; }
    if (mine !== gen) return;
    cur = r.data || { ok: false, reason: "The review could not be read." };
    draw();
    linkClosed();
  }
  // A step: sent to the server, which answers with the review as it now stands.
  async function act(path, body, btn, where) {
    if (acting) return null;
    acting = true;
    ++gen;
    busy = true;
    if (btn) { btn.disabled = true; btn.dataset.label = btn.textContent; btn.textContent = btn.dataset.busy || "Saving…"; }
    track("review", { lecture: lec, step: path.split("/").pop() });
    let r;
    try { r = await api(path, Object.assign({ id: lec }, body)); } finally { acting = false; busy = false; }
    const d = r.data || {};
    if (d.review) cur = d.review;
    if (pending) { pending = false; setTimeout(load, 0); }
    if (!d.ok) {
      if (btn) { btn.disabled = false; btn.textContent = btn.dataset.label; }
      const e = (where || host).querySelector(".rv-err") || (where || host).appendChild(el("div", "rv-err"));
      e.textContent = d.reason || "It could not be saved.";
      return null;
    }
    draw();
    return d;
  }

  // ---------- the page ----------
  function draw() {
    if (!host) return;
    const keep = host.scrollTop;
    host.innerHTML = "";
    const inner = host.appendChild(el("div", "inner rv"));
    const m = meetings().find(x => x.lecture && x.lecture.id === lec) || curMeeting;
    if (!cur || !cur.ok) { inner.appendChild(el("p", "empty", (cur && cur.reason) || "No review.")); return; }
    const k = inner.appendChild(el("div", "kicker"));
    k.append(el("span", null, "Before class · due " + fmtDate(cur.date) + ", 7:00 am"),
             el("span", "rv-chip " + cur.status, { open: "open", closed: "closed", before: "not open yet" }[cur.status] || cur.status));
    if (cur.submitted) k.appendChild(el("span", "rv-chip sent", cur.sent ? "submitted ✓" : "submitted, not yet sent"));
    inner.appendChild(el("h1", null, "Review: " + cur.title));
    if (cur.status === "before") {
      inner.appendChild(el("p", "lead", cur.release ? "The review opens " + fmtDate(cur.release.slice(0, 10)) + "." : "The review opens once lecture " + cur.id + " is posted."));
      return;
    }
    if (cur.status === "closed") return drawClosed(inner);
    if (!cur.brief) {
      inner.appendChild(el("p", "lead", "No review for lecture " + cur.id + " yet: its brief is not in the course materials. In the course, each lecture's review is published with it."));
      return;
    }
    if (cur.problems && cur.problems.length) {
      const w = inner.appendChild(el("div", "rv-warn"));
      w.appendChild(el("b", null, "This review's brief needs a fix by the course staff: "));
      w.appendChild(document.createTextNode(cur.problems.join("; ") + "."));
    }
    const s = cur.state, next = s ? s.next : "item:1";
    if (next === "done") return drawDone(inner);
    inner.appendChild(el("p", "lead", "This review works through " + cur.items.length + " of the lecture's code blocks: name a check and say what to expect before each one runs (Run unlocks once the prediction is saved), then give a verdict in one word. Then one what-if, a short talk in the AI panel, two questions in your own words and six multiple-choice questions. Each answer saves as it is given, in " + cur.file + "; Submit sends the file."));
    if (cur.notcovered) inner.appendChild(el("p", "rv-note", "Not covered here: " + cur.notcovered + "."));
    const order = stepOrder();
    const at = order.indexOf(next.replace(/^(run|verdict):/, "item:").replace(/^whatif-(run|verdict)$/, "whatif").replace(/-again$/, ""));
    const phase = (id) => { const i = order.indexOf(id); return i < at ? "done" : i === at ? "now" : "later"; };
    cur.items.forEach((it, i) => inner.appendChild(drawItem(it, i + 1, phase("item:" + (i + 1)))));
    if (cur.whatif) inner.appendChild(drawWhatif(cur.whatif, phase("whatif")));
    inner.appendChild(drawTalk(phase("talk")));
    inner.appendChild(drawOwnWords(phase("comfortable"), phase("difficult")));
    if (cur.has_six) inner.appendChild(drawSix(phase("six"), phase("reveal")));
    else if (phase("reveal") !== "later") inner.appendChild(drawNoSix(phase("reveal")));
    inner.appendChild(drawReadBack(phase("revised")));
    inner.appendChild(drawChange(phase("change")));
    if (next === "submit") inner.appendChild(drawAfter());     // step 6b: optional, from the saved change question to Submit
    inner.appendChild(drawSubmit(phase("submit")));
    if (RV.panel) T453.call(RV.panel, inner, cur);      // a feature's own addition beside the form
    host.scrollTop = keep;
    if (next === "talk") openPanel(false);              // the talk's step: the AI panel, at the review's place
    if (next === "six") sixOnScreen();                  // the six drawn: their timing starts (for the staff)
  }
  const stepOrder = () => [...cur.items.map((_, i) => "item:" + (i + 1)), ...(cur.whatif ? ["whatif"] : []), "talk", "comfortable", "difficult",
                           ...(cur.has_six ? ["six"] : []), "reveal", "revised", "change", "submit"];

  function section(title, phase, cls) {
    const sec = el("section", "rv-step " + phase + (cls ? " " + cls : ""));
    sec.appendChild(el("h2", "rv-h", title));
    if (phase === "later") sec.appendChild(el("p", "rv-later", "Opens once the step above is done."));
    return sec;
  }
  function said(sec, label, text, cls) {
    const p = sec.appendChild(el("div", "rv-said" + (cls ? " " + cls : "")));
    p.append(el("span", "lab", label), el("span", "v", text == null || text === "" ? "(no answer)" : text));
    return p;
  }
  function textbox(key, ph, rows) {
    const t = el("textarea", "rv-in");
    t.rows = rows || 2; t.placeholder = ph || ""; t.value = drafts[lec + ":" + key] || ""; t.dataset.k = key;
    t.addEventListener("input", () => { drafts[lec + ":" + key] = t.value; });
    return t;
  }
  const clear = (key) => { delete drafts[lec + ":" + key]; };
  function button(text, cls, fn, busyText) {
    const b = el("button", cls || "rv-btn", text);
    if (busyText) b.dataset.busy = busyText;
    b.addEventListener("click", () => fn(b));
    return b;
  }
  function source(sec, it) {
    if (!it.block) return;
    const src = sec.appendChild(el("div", "rv-src"));
    src.appendChild(el("span", null, it.title + (it.example ? " · " + it.example : "")));
    const lb = el("button", "plain rv-lec", "In lecture " + cur.id);
    lb.title = "Lecture " + cur.id + " as the course site posts it; the review keeps every answer saved so far";
    lb.addEventListener("click", () => openLecture(cur.id, "", "review"));
    src.appendChild(lb);
  }

  // One example: its code, the brief's question, the check and the prediction, Run, the verdict.
  function drawItem(it, k, phase) {
    const sec = section(ui(it.label), phase, "rv-item");
    sec.dataset.item = String(k);
    const st = cur.state ? cur.state.items[k - 1] : null;
    source(sec, it);
    if (it.code) sec.appendChild(highlighted("pre", it.code, "rv-code"));
    if (phase === "later") return sec;          // its code in view; its question once its turn comes
    sec.appendChild(el("p", "rv-ask", it.ask));
    if (!st || !st.predicted) {
      const f = sec.appendChild(el("div", "rv-form"));
      const sel = el("select", "rv-check");
      sel.appendChild(new Option("The check, from the nine…", ""));
      for (const c of cur.checks) sel.appendChild(new Option(c, c));
      sel.value = drafts[lec + ":check" + k] || "";
      sel.addEventListener("change", () => { drafts[lec + ":check" + k] = sel.value; });
      const t = textbox("pred" + k, "What to expect, before it runs: a value, a range, a city…");
      f.append(el("label", null, "Check"), sel, el("label", null, "Prediction"), t,
               button("Save prediction", "rv-btn main rv-save", (b) => act("/api/review/predict", { item: k, check: sel.value, text: t.value }, b, f).then(d => d && clear("pred" + k))));
    } else {
      said(sec, "Check", st.check);
      said(sec, "Predicted", st.predicted);
    }
    // Run: locked until the prediction is saved.
    const row = sec.appendChild(el("div", "rv-runrow"));
    const run = button(it.code ? "▶ Run" : "Show the lecture's result", "rv-btn rv-run", (b) => runItem(k, b, out), "Running…");
    run.disabled = !st || !st.predicted;
    run.title = run.disabled ? "Run unlocks once the prediction is saved" : "Run " + (it.title || "it") + " in the review's own Julia session";
    row.appendChild(run);
    if (run.disabled) row.appendChild(el("span", "rv-hint", "Unlocks once the prediction is saved."));
    const out = sec.appendChild(el("div", "rv-out"));
    const kept = runs[lec + ":" + k];
    if (kept) showRun(out, kept);
    else if (st && st.actual) out.appendChild(el("pre", "rv-printed", st.actual));
    if (st && st.actual && !st.verdict) sec.appendChild(verdictRow(k));
    else if (st && st.verdict) said(sec, "Verdict", st.verdict);
    return sec;
  }
  async function runItem(k, btn, out) {
    out.innerHTML = "";
    out.appendChild(el("div", "rv-live", "Running" + (Object.keys(runs).length ? "" : ", with what it needs from earlier in the lecture; the first run starts the review's Julia session") + "…"));
    const d = await act("/api/review/run", { item: k }, btn, out);
    if (!d) { out.querySelector(".rv-live") && out.querySelector(".rv-live").remove(); return; }
    runs[lec + ":" + k] = d.run || { out: d.result || "" };
    draw();
  }
  function showRun(out, r) {
    out.innerHTML = "";
    out.appendChild(el("div", "rv-oh", "Your run"));
    if (r.out && r.out.trim()) out.appendChild(el("pre", "rv-printed", r.out.replace(/\s+$/, "")));
    for (const o of r.outputs || []) {
      const it = el("div", "rv-fig");
      if (o.kind === "plot") it.appendChild(figureImg(o)); else it.innerHTML = DOMPurify.sanitize(o.html || "");
      out.appendChild(it);
    }
    if (r.value != null && r.value !== "") out.appendChild(el("pre", "rv-value", r.value));
    if (r.error) { const e = el("div", "rv-err"); fillError(e, r.error); out.appendChild(e); }
    if (r.envnote) out.appendChild(el("div", "rv-err", r.envnote));
  }
  function verdictRow(item) {
    const v = el("div", "rv-verdict");
    v.appendChild(el("span", "lab", "Verdict, in one word:"));
    for (const w of ["accept", "reject", "escalate"])
      v.appendChild(button(w.charAt(0).toUpperCase() + w.slice(1), "rv-btn rv-word", (b) => act("/api/review/verdict", { item, word: w }, b, v)));
    return v;
  }

  // The what-if: one input of a block changed, which values move predicted, then run.
  function drawWhatif(w, phase) {
    const sec = section(ui(w.label), phase, "rv-whatif");
    if (phase === "later") return sec;
    const st = cur.state && cur.state.whatif;
    source(sec, w);
    sec.appendChild(el("p", "rv-ask", w.ask));
    const lines = (w.code || "").split("\n"), li = (w.line || 0) - 1;
    const code = sec.appendChild(el("div", "rv-code rv-wcode"));
    let input = null;
    lines.forEach((l, i) => {
      if (i !== li) { code.appendChild(highlighted("div", l || " ", "rv-cl")); return; }
      if (st && st.predicted) {
        const m = /^`(.*)` to `(.*)`$/.exec(st.changed || "");
        code.appendChild(highlighted("div", m ? m[2] : l, "rv-cl rv-changed"));
      } else {
        input = el("input", "rv-line");
        input.type = "text"; input.spellcheck = false;
        input.value = drafts[lec + ":wline"] != null ? drafts[lec + ":wline"] : l;
        input.title = "Change this input, then say which values will move";
        input.addEventListener("input", () => { drafts[lec + ":wline"] = input.value; });
        code.appendChild(input);
      }
    });
    if (!st || !st.predicted) {
      const f = sec.appendChild(el("div", "rv-form"));
      const t = textbox("wpred", "Which values will move, and which way?");
      f.append(el("label", null, "Prediction"), t,
               button("Save the change and the prediction", "rv-btn main rv-save", (b) => act("/api/review/whatif", { line: input ? input.value : "", text: t.value }, b, f).then(d => d && (clear("wpred"), clear("wline")))));
    } else {
      said(sec, "Changed", (st.changed || "").replace(/`/g, ""));
      said(sec, "Predicted", st.predicted);
    }
    const row = sec.appendChild(el("div", "rv-runrow"));
    const out = el("div", "rv-out");
    const run = button("▶ Run the what-if", "rv-btn rv-run", async (b) => {
      out.innerHTML = ""; out.appendChild(el("div", "rv-live", "Running the block as the lecture has it, then with the change…"));
      const d = await act("/api/review/whatif-run", {}, b, out);
      if (d) { runs[lec + ":whatif"] = d; draw(); }
    }, "Running…");
    run.disabled = !st || !st.predicted;
    row.appendChild(run);
    if (run.disabled) row.appendChild(el("span", "rv-hint", "Unlocks once the change and the prediction are saved."));
    sec.appendChild(out);
    const kept = runs[lec + ":whatif"];
    if (kept) showMoved(out, kept);
    else if (st && st.actual) out.appendChild(el("pre", "rv-printed", st.actual));
    if (st && st.actual && !st.verdict) sec.appendChild(verdictRow("whatif"));
    else if (st && st.verdict) said(sec, "Verdict", st.verdict);
    return sec;
  }
  function showMoved(out, d) {
    out.innerHTML = "";
    out.appendChild(el("div", "rv-oh", "Your run, before and after the change"));
    if (d.after && d.after.error) { const e = el("div", "rv-err"); fillError(e, d.after.error); out.appendChild(e); return; }
    if (d.before && d.before.error) { const e = el("div", "rv-err"); fillError(e, d.before.error); out.appendChild(e); return; }
    const tb = out.appendChild(el("table", "rv-moved"));
    const tr = tb.appendChild(el("tr"));
    for (const h of ["", "As the lecture has it", "With the change"]) tr.appendChild(el("th", null, h));
    for (const x of d.moved || []) {
      const r = tb.appendChild(el("tr", "mv"));
      r.append(el("td", "n", x.name + " moved"), el("td", null, x.was), el("td", null, x.now));
    }
    for (const n of d.same || []) { const r = tb.appendChild(el("tr")); r.append(el("td", "n", n), el("td", "same", "unchanged"), el("td", "same", "unchanged")); }
    if (!(d.moved || []).length && !(d.same || []).length) {
      const r = tb.appendChild(el("tr"));
      r.append(el("td", "n", "printed"), el("td", null, (d.before && d.before.out) || ""), el("td", null, (d.after && d.after.out) || ""));
    }
  }

  // The talk: the assistant in the AI panel follows up on the predictions and verdicts above, shows
  // one worked version to check and, if needed, asks about the big idea; its record (or Done)
  // opens item 2. What the record says is shown once it is in the file.
  function drawTalk(phase) {
    const sec = section("Talk it over", phase, "rv-talk");
    if (phase === "later") return sec;
    const tk = (cur.state && cur.state.talk) || {};
    if (phase === "now") {
      sec.appendChild(el("p", "rv-lead", "A short talk in the AI panel with the course's assistant: a few questions on the predictions and verdicts above, one worked version to check, and perhaps one on the lecture's big idea. Questions about the lecture are welcome at any point. The two questions that follow open when the assistant sends its record, or on Done."));
      const row = sec.appendChild(el("div", "rv-runrow"));
      if (T453.panel && T453.panel.open) row.appendChild(button("Open the AI panel", "rv-btn rv-panel", () => openPanel(true)));
      else row.appendChild(el("span", "rv-hint", "The AI panel is not in this build of the dashboard; Done goes on to the next questions."));
      const done = button("Done", "rv-btn rv-done", (b) => act("/api/review/talk-done", {}, b, sec).then(d => { if (d) { closePanel(); linkClosed(); } }), "Saving…");
      done.title = "Ends the talk: the two questions open, and the panel stays closed for the rest of the review";
      row.appendChild(done);
      if (cur.plant_made) sec.appendChild(el("p", "rv-note", "The worked version is in the panel."));
      return sec;
    }
    const yn = (v, y, n) => v === true ? y : v === false ? n : "not recorded";
    if (tk.state === "recorded") {
      said(sec, "Talk", "recorded by the assistant" + (tk.turns ? ", " + tk.turns + " messages" : "") +
                        ((tk.questions || []).length ? "; questions asked along the way: " + tk.questions.length : ""));
      if (tk.plant) said(sec, "Worked version", (tk.plant.example || "").split(DASH)[0] + ": " + yn(tk.plant.caught, "the error found on the first look", "the error found with help, or not found"));
      if (tk.big_idea) said(sec, "Big idea", yn(tk.big_idea.reached, "reached", "not reached") + (tk.big_idea.provenance ? " (" + tk.big_idea.provenance.replace("_", " ") + ")" : ""));
    } else if (tk.state === "done") {
      said(sec, "Talk", "ended with Done, before the assistant's record");
    } else {
      said(sec, "Talk", "not held in this run");
    }
    return sec;
  }

  // Items 2 and 3, asked exactly in 754's words, with nothing else around them.
  function drawOwnWords(p2, p3) {
    const sec = section("Two questions in your own words", p2 === "later" ? "later" : p3 === "done" ? "done" : "now", "rv-own");
    if (p2 === "later") return sec;
    sec.appendChild(el("p", "rv-lead", cur.prompts.lead));
    const one = (which, q, phase) => {
      const box = sec.appendChild(el("div", "rv-q " + phase));
      box.dataset.q = which;
      box.appendChild(el("p", "rv-prompt", q));
      if (phase === "later") return;
      const st = cur.state && cur.state[which];
      if (st && st.said != null) said(box, "Said", st.said);
      const again = st && st.said != null && (st.reask || st.again != null);
      if (again) {
        box.appendChild(el("p", "rv-prompt", cur.prompts.reask + " " + q));
        if (st.again != null) said(box, "Said again", st.again);
      }
      if (!st || st.said == null || (st.reask && st.again == null)) {
        const f = box.appendChild(el("div", "rv-form"));
        const t = textbox(which + (again ? "2" : ""), "In your own words", 3);
        f.append(t, button("Save", "rv-btn main rv-save", (b) => act("/api/review/" + which, { text: t.value }, b, f).then(d => d && clear(which + (again ? "2" : "")))));
      }
    };
    one("comfortable", cur.prompts.item2, p2);
    one("difficult", cur.prompts.item3, p2 === "done" ? p3 : "later");
    return sec;
  }

  // The six's timing, for the course staff (docs/review.md, "The six-question key: detection
  // only"): the page tells the server when the six are first drawn on a visible page and each pick
  // as it is made; the server stamps them with its own clock and keeps them for the run's log line.
  // Nothing of it is shown here. The reports go one after another, and Save waits for them.
  let timed = Promise.resolve();
  const seenSix = {};
  const pageVisible = () => document.visibilityState === "visible";
  function timing(path, body) {
    timed = timed.then(() => api(path, Object.assign({ id: lec }, body))).catch(() => null);
    return timed;
  }
  function sixOnScreen() {
    if (!onReview() || !cur || !cur.ok || !cur.state || cur.state.next !== "six" || !pageVisible()) return;
    const key = lec + "#" + (cur.runs || 1);
    if (seenSix[key]) return;
    seenSix[key] = true;
    timing("/api/review/six-seen", {});
  }
  document.addEventListener("visibilitychange", sixOnScreen);

  // The six: all at once, one letter each; the answers come only after all six are saved.
  function drawSix(p6, pr) {
    const sec = section("Six questions", p6, "rv-six");
    if (p6 === "later") return sec;
    const saved = cur.state && cur.state.answers;
    sec.appendChild(el("p", "rv-note", saved ? "Saved. The answers show below once asked for; the six cannot be changed now."
                                              : "Pick one answer for each; the answers are shown only after all six are saved."));
    for (const q of cur.six) {
      const box = sec.appendChild(el("div", "rv-mc"));
      box.dataset.q = q.id;
      box.appendChild(el("div", "rv-qid", q.id));
      if (q.code) box.appendChild(rich("div", "rv-qcode", q.code));
      box.appendChild(rich("div", "rv-stem", q.stem));
      for (const o of q.options) {
        const lab = el("label", "rv-opt"), r = el("input");
        r.type = "radio"; r.name = "rv-" + q.id; r.value = o.letter;
        r.checked = saved ? saved[q.id] === o.letter : picks[lec + ":" + q.id] === o.letter;
        r.disabled = !!saved;
        r.addEventListener("change", () => {
          picks[lec + ":" + q.id] = o.letter; const sb = sec.querySelector(".rv-save"); if (sb) sb.disabled = !allPicked();
          sixOnScreen();
          timing("/api/review/six-pick", { q: q.id, letter: o.letter, visible: pageVisible() });
        });
        lab.append(r, el("b", null, o.letter + ". "), rich("span", null, o.text));
        box.appendChild(lab);
      }
    }
    if (!saved) {
      const sb = button("Save my answers", "rv-btn main rv-save", async (b) => {
        const answers = {}; for (const q of cur.six) answers[q.id] = picks[lec + ":" + q.id] || "";
        b.disabled = true;
        await timed;                                   // the picks' reports first, in order
        b.disabled = false;
        act("/api/review/six", { answers }, b, sec);
      });
      sb.disabled = !allPicked();
      sec.appendChild(sb);
    } else if (pr === "now") sec.appendChild(button("Show the answers", "rv-btn main rv-reveal", (b) => act("/api/review/reveal", {}, b, sec), "Showing…"));
    if (cur.state && cur.state.shown) drawShown(sec);
    return sec;
  }
  const allPicked = () => cur.six.every(q => picks[lec + ":" + q.id]);
  function drawShown(sec) {
    const box = sec.appendChild(el("div", "rv-shown"));
    box.appendChild(el("div", "rv-oh", "The answers"));
    for (const l of cur.state.shown) {
      const m = /^(Q\d+): you (\S+|\(no answer\)); answer ([A-E]), "(.*)"(?:, (.*))?$/.exec(l);
      const row = box.appendChild(el("div", "rv-ans" + (m && m[2] === m[3] ? " right" : " wrong")));
      if (!m) { row.textContent = l; continue; }
      row.append(el("b", null, m[1]), el("span", "you", "yours " + m[2]), el("span", "key", "answer " + m[3] + ": "), rich("span", null, m[4]));
      if (m[5]) row.appendChild(el("span", "where", " (" + m[5] + ")"));
    }
    if ((cur.missed || []).length) {
      box.appendChild(el("div", "rv-oh", "What each question not answered right was checking"));
      for (const x of cur.missed) box.appendChild(el("div", "rv-miss", x));
      box.appendChild(el("p", "rv-note rv-after-line", "A missed question can be gone through with the assistant after the read-back."));
    }
  }
  function drawNoSix(phase) {
    const sec = section("Six questions", phase, "rv-six");
    sec.appendChild(el("p", "rv-note", "This lecture's brief has no six questions."));
    if (phase === "now") sec.appendChild(button("Go on", "rv-btn main rv-reveal", (b) => act("/api/review/reveal", {}, b, sec)));
    return sec;
  }

  // Item 5: the two answers read back word for word, then the question.
  function drawReadBack(phase) {
    const sec = section("Read back", phase, "rv-readback");
    if (phase === "later") return sec;
    const rb = cur.state.readback || {};
    sec.appendChild(el("p", "rv-prompt", cur.prompts.item5));
    said(sec, "Most comfortable with", rb.comfortable, "quote");
    said(sec, "Most difficult, or a question", rb.difficult, "quote");
    if (cur.state.revised != null) said(sec, "Said", cur.state.revised);
    else {
      const f = sec.appendChild(el("div", "rv-form"));
      const t = textbox("revised", "No change, or what to change", 2);
      f.append(t, button("Save", "rv-btn main rv-save", (b) => act("/api/review/revised", { text: t.value }, b, f).then(d => d && clear("revised"))));
    }
    return sec;
  }
  function drawChange(phase) {
    const sec = section("About this review", phase, "rv-change");
    if (phase === "later") return sec;
    sec.appendChild(el("p", "rv-prompt", cur.prompts.change));
    if (cur.state.change != null) said(sec, "Said", cur.state.change);
    else {
      const f = sec.appendChild(el("div", "rv-form"));
      const t = textbox("change", "Nothing, or what to change", 2);
      f.append(t, button("Save", "rv-btn main rv-save", (b) => act("/api/review/change", { text: t.value }, b, f).then(d => d && clear("change"))));
    }
    return sec;
  }
  // Step 6b, after the questions (optional): the assistant, in the panel, offers to go through the
  // most difficult item or a missed question using the lecture (754's offers). It opens when the
  // change question is saved and ends at Submit, which stays ready throughout. What the assistant
  // recorded (review_after_record) is listed once it is in the file.
  function drawAfter() {
    const sec = section("After the questions", "now", "rv-after");
    sec.appendChild(el("p", "rv-lead", "Optional: go through the most difficult item, or a missed question, with the assistant, using the lecture. Submit is ready at any time."));
    const row = sec.appendChild(el("div", "rv-runrow"));
    if (T453.panel && T453.panel.open) row.appendChild(button("Open the AI panel", "rv-btn rv-panel", () => openPanel(true, true)));
    const es = (cur.state && cur.state.after && cur.state.after.entries) || [];
    if (es.length) {
      sec.appendChild(el("div", "rv-oh", "Answered after the questions"));
      for (const e of es) said(sec, e.asked_for === "follow-up" ? "Follow-up" : "Went through", e.said);
    }
    return sec;
  }
  function drawSubmit(phase) {
    const sec = section("Submit", phase, "rv-submit");
    if (phase === "later") return sec;
    sec.appendChild(el("p", "rv-note", "Submit sends " + cur.file + " and one line of the activity log to GitHub. The review is then complete."));
    // The first of the two closing questions; the second is item 3, which the review asked already.
    sec.appendChild(el("label", "rv-prompt", "Anything to go over in class? A topic, a question, something that did not click. Blank means nothing."));
    const wants = sec.appendChild(textbox("wants_covered", "", 2));
    sec.appendChild(button("Submit the review", "rv-btn main rv-go", async (b) => {
      const d = await act("/api/review/submit", { closing: { wants_covered: wants.value } }, b, sec);
      if (d) { clear("wants_covered"); lastGit = d.git; await loadCourse(); renderBar(); updateTodoCount(); draw(); }
    }, "Sending…"));
    return sec;
  }
  let lastGit = null;

  // Submitted, while still open: the file as sent, and a second run if wanted.
  function drawDone(inner) {
    const g = lastGit;
    const p = inner.appendChild(el("div", "rv-sent" + (cur.sent ? "" : " not")));
    p.textContent = cur.sent ? "Submitted: " + cur.file + " is on GitHub." :
                    "Submitted and saved here, but not yet on GitHub" + (g && g.error ? ": " + g.error : ".");
    if (!cur.sent) p.appendChild(button("Send again", "rv-btn rv-send", async (b) => {
      b.disabled = true;
      const r = await api("/api/review/send", { id: lec });
      lastGit = r.data && r.data.git; if (r.data && r.data.review) cur = r.data.review; draw();
    }));
    const again = el("button", "plain rv-again", "Review again");
    again.title = "A second run, added under its own heading below the first; the first stays as it was";
    again.addEventListener("click", async () => { const r = await api("/api/review/again", { id: lec }); if (r.data && r.data.review) { cur = r.data.review; for (const k of Object.keys(runs)) if (k.startsWith(lec + ":")) delete runs[k]; await loadCourse(); renderBar(); draw(); } });
    inner.appendChild(again);
    inner.appendChild(mdBox(cur.text, "rv-file"));
  }
  // Closed: the file as it stands, read only.
  function drawClosed(inner) {
    inner.appendChild(el("p", "lead", "The review closed at 7:00 am on " + fmtDate(cur.date, true) + ". " +
      (cur.submitted ? "The file as submitted, " + cur.file + ":" : cur.text ? "It was not submitted. What was saved, " + cur.file + ":" : "Nothing was submitted.")));
    if (cur.text) inner.appendChild(mdBox(cur.text, "rv-file"));
  }
})();
