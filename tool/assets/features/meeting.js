"use strict";
// The Meeting section (S4, his note of 12/07; docs/meeting.md). The site view is organized by
// lecture, which suits finding things, but several class meetings are no lecture (the exams, a
// study guide's day, the review for the final), and on those days the dashboard had nothing. The
// sidebar's top section is now the meeting: a stepper over every class meeting, lecture or not, a
// list of them all from the date, the meeting's subject, its items, and To do, moved here from the
// top bar's right corner. The Lectures list keeps each meeting that is no lecture as a thin dated
// row in its place; the class day's page of such a meeting says what it is, its scope, what to
// prepare, and links its study guide. Done marks, a recap's "new", and the opening at the next
// meeting once one has ended (index.html, todayMeeting) come with it.
//
// index.html calls MTG.section from renderSide, MTG.placed and MTG.row from its Lectures list,
// MTG.dayPage from renderMeeting, and MTG.recapNew from the bar's Recap.
(() => {
  // ---------- what the student has read (done marks): kept in the browser with the rest ----------
  const SEEN = "ise453-seen";
  const seenAll = () => { try { return JSON.parse(store.get(SEEN, "{}")) || {}; } catch (e) { return {}; } };
  const seen = (k) => !!seenAll()[k];
  function markSeen(k) {
    const s = seenAll();
    if (s[k]) return;
    s[k] = clockNow().date;
    store.set(SEEN, JSON.stringify(s));
    track("seen", { what: k });
  }
  // What the view shows counts as read: a lecture's page, a posted recap.
  function noteRead() {
    if (view.top === "lecture" && curLec && view.item !== "script" && !String(view.item).startsWith("s:")) markSeen("lec:" + curLec);
    if (view.top === "meeting" && view.item === "recap" && curMeeting && curMeeting.lecture && recapPosted(curMeeting)) markSeen("recap:" + curMeeting.date);
  }
  const lectureRead = (id) => seen("lec:" + id);
  const recapNew = (m) => !!m && !!m.lecture && recapPosted(m) && !seen("recap:" + m.date);
  // A review is done once its file is written (contract 4: work/reviews/<stem>.md; Meeting.jl).
  // Where the review feature is loaded (W12, Review.jl's cstate.reviews), the file is written from
  // the first saved prediction on, so done waits for its Submit.
  function reviewDone(m) {
    if (!m || !m.lecture) return false;
    const rv = cstate && cstate.reviews && cstate.reviews[m.lecture.id];
    if (rv) return !!rv.submitted;
    const lr = lecById(m.lecture.id), done = (cstate && cstate.reviewsdone) || [];
    return done.includes(m.lecture.id) || (!!lr && done.includes(lr.stem));
  }

  // ---------- what a meeting is: its subject, from course.json's kind, event, lecture, assessed ----------
  const isExam = (m) => !!m && m.kind === "exam";
  const dash = /\s*[–-]\s*/g;
  // Its scope: an assessed item's (the schedule's "1.3, 2.1–2.3"), else the event's "(1.1–2.7)".
  function scopeOf(m) {
    const a = (m.assessed || []).find(x => x.scope);
    if (a) return a.scope;
    const e = String(m.event || "").match(/\((\d+\.\d+(?:\s*[–-]\s*\d+\.\d+)?(?:\s*,\s*\d+\.\d+(?:\s*[–-]\s*\d+\.\d+)?)*)\)/);
    return e ? e[1] : "";
  }
  const scopeText = (sc) => (/[–,-]/.test(sc) ? "Lectures " : "Lecture ") + sc.replace(dash, " to ");
  function subject(m) {
    if (!m) return { kind: "none", text: "", short: "", scope: "" };
    const ev = String(m.event || ""), sc = scopeOf(m);
    if (m.lecture) {
      const lr = lecById(m.lecture.id), t = lr ? lr.short : m.lecture.title;
      return { kind: "lecture", text: "Lecture " + m.lecture.id + ": " + t, short: m.lecture.id + ": " + t, scope: sc };
    }
    if (isExam(m)) {
      const n = (ev.match(/Exam\s+(\d+)/i) || [])[1], fin = /final/i.test(ev);
      const name = fin ? "Final exam" : n ? "Exam " + n : "Exam";
      const rest = fin ? ev.replace(/^.*?Final Exam(?:ination)?\s*,?\s*/i, "") : "";
      return { kind: "exam", text: name + (/in-class/i.test(ev) ? ", in class" : "") + (rest ? ", " + rest : "") + (sc ? ": " + scopeText(sc) : ""), short: name, scope: sc };
    }
    const g = [...(m.assessed || []), ...(m.due || [])].find(x => x.kind === "study-guide");
    if (g && /study guide/i.test(ev)) return { kind: "guide", text: g.label + ": " + (ev.replace(/study guide/i, "").trim().toLowerCase() || "review"), short: g.label, scope: sc };
    if (/^review for/i.test(ev)) return { kind: "review", text: ev.replace(/Final Examination/i, "final exam"), short: /final/i.test(ev) ? "Review for the final" : "Review", scope: sc };
    return { kind: "other", text: ev || "Class meeting", short: ev || "Class meeting", scope: sc };
  }
  // A study guide is assessed that day (a "study guide day" in the list).
  const guideDay = (m) => [...(m.assessed || []), ...(m.due || [])].some(x => x.id && x.kind === "study-guide");
  // The exam a meeting prepares for: itself, else the next one.
  const examFor = (m) => isExam(m) ? m : meetings().slice(meetings().indexOf(m)).find(isExam) || null;
  // Its study guide: the meeting's own, else the exam's: the last guide assessed before that exam
  // and after the one before it (Exam 1's is Study guide 1, assessed Sep 24).
  function guideFor(m) {
    const own = [...(m.assessed || []), ...(m.due || [])].find(x => x.id && x.kind === "study-guide");
    if (own) return workItems().get(own.id) || own;
    const ex = examFor(m);
    if (!ex) return null;
    const ms = meetings(), prev = ms.slice(0, ms.indexOf(ex)).filter(isExam).pop();
    const gs = [...workItems().values()].filter(it => it.kind === "study-guide")
      .map(it => [it, (it.assessed || it.due || {}).date || ""]).filter(([, d]) => d && d <= ex.date && (!prev || d > prev.date))
      .sort((a, b) => a[1].localeCompare(b[1]));
    return gs.length ? gs[gs.length - 1][0] : null;
  }
  // A study guide opens in its own view once the work-items feature registers it, else its page.
  const openGuide = (id, how) => T453.views.has("studyguide") ? go("studyguide", id, how) : go("work", "overview", how, null, id);
  const dayMark = (m) => { const tm = todayMeeting(); return tm && m && m.date === tm.date ? el("span", "s today", cstate.today && tm.date === cstate.today.date ? "today" : "next") : null; };
  const short = (iso) => new Date(iso + "T12:00:00").toLocaleDateString("en-US", { month: "short", day: "numeric" });

  // ---------- To do, in the Meeting section ----------
  // The coming meetings: the day's (until it has ended) and the one after it. A review is listed
  // for those only; the rest of To do is as it was (todoItems and every T453.registerTodo provider).
  function coming() {
    const tm = todayMeeting(), ms = meetings(), i = ms.indexOf(tm);
    return i < 0 ? [] : ms.slice(i, i + 2).map(m => m.date);
  }
  // On an exam day the exam and its study guide come first.
  function todoRows(sm) {
    const t = todoItems(), come = coming();
    let rows = t.groups.flatMap(([, l]) => l).filter(x => !/^Review \d+\.\d+$/.test(x.label) || come.includes(x.date));
    if (isExam(sm)) {
      const s = subject(sm), g = guideFor(sm), top = [{ date: sm.date, label: s.short + (/in-class/i.test(sm.event || "") ? ", in class" : ""), when: fmtDate(sm.date, true), short: short(sm.date),
                                                        act: () => go("meeting", "overview", "todo", sm) }];
      if (g) top.push({ date: sm.date, label: g.label, when: "its study guide, for " + s.short, short: "for " + s.short, act: () => openGuide(g.id, "todo") });
      rows = [...top, ...rows.filter(x => !(x.date === sm.date && x.label === sm.event) && !(g && x.label.startsWith(g.label + " ")))];
    }
    return { today: t.today, rows };
  }
  function whenShort(x, today) {
    if (x.short) return x.short;
    if (x.date < today) return "overdue";
    if (x.date === today) return x.when === "now" ? "now" : "today";
    return x.date === addDays(today, 1) ? "tomorrow" : short(x.date);
  }
  // Rows an open assignment or the class shown carries are not repeated here (round 4, card 2).
  function todoBlock(box, sm, skip) {
    const { today, rows: all } = todoRows(sm), cls = new Set([...document.querySelectorAll("#sn-list .sn-i.inclass[data-date]")].map(b => b.dataset.date));
    const rows = all.filter(x => !(x.work && skip && skip.has(x.work)) && !(x.inclass && cls.has(x.inclass)));
    const hd = el("div", "sn-tdh");
    hd.id = "todo";          // where the top bar's To do was; old steps click it, harmlessly
    hd.append(icon("list"), el("span", null, "To do"));
    if (rows.length) hd.appendChild(el("b", null, String(rows.length)));
    hd.title = "What is due at or before the coming meetings: each opens in one click" + (isExam(sm) ? "; on an exam day, the exam and its study guide first" : "");
    const list = el("div", "sn-todo");
    list.id = "sn-todo";
    for (const x of rows) {
      const b = el("button", "sn-i sn-td" + (x.date < today && !x.short ? " over" : ""));
      b.appendChild(el("span", "t", x.label));
      if (x.fresh) b.appendChild(el("span", "newtag", "new"));
      b.appendChild(el("span", "w", whenShort(x, today)));
      b.title = x.label + ": " + x.when;
      b.addEventListener("click", (e) => { e.stopPropagation(); closePop(); setSideOver(false); track("click", { what: "todo", label: x.label }); x.act(); });
      list.appendChild(b);
    }
    if (!rows.length) list.appendChild(el("div", "sn-none", "Nothing due in the next 30 days."));
    box.append(hd, list);
  }
  // A posted recap: To do carries it on its first day, until it is read (W4).
  T453.registerTodo(({ today }) => meetings().filter(m => recapNew(m) && addDays(m.date, 1) === today)
    .map(m => ({ date: today, label: "Recap " + m.lecture.id + " posted", when: "posted today", fresh: true, act: () => go("meeting", "recap", "todo", m) })));

  // ---------- the meetings list: every meeting, from the stepper's date ----------
  function meetingList(anchor, cur) {
    closePop();
    const pop = el("div", "pop mtglist"), rows = el("div", "ml-rows"), tm = todayMeeting();
    pop.appendChild(el("div", "ml-head", "Every class meeting"));
    for (const m of meetings()) {
      const s = subject(m), b = el("button", "ml-row " + s.kind + (cur && m.date === cur.date ? " on" : "") + (tm && m.date === tm.date ? " now" : ""));
      b.dataset.date = m.date;
      b.append(el("span", "ml-d", fmtDate(m.date)), el("span", "ml-s", s.short));
      if (isExam(m)) b.appendChild(el("span", "ml-k exam", "exam"));
      else if (guideDay(m)) b.appendChild(el("span", "ml-k guide", "study guide"));
      const mk = dayMark(m);
      if (mk) b.appendChild(mk);
      b.title = fmtDate(m.date, true) + ": " + s.text;
      b.addEventListener("click", (e) => { e.stopPropagation(); closePop(); track("click", { what: "meeting-list", date: m.date }); go("meeting", "overview", "meetings", m); });
      rows.appendChild(b);
    }
    pop.appendChild(rows);
    const sched = scheduleUrl();
    if (sched) { const f = el("div", "ml-foot"); f.appendChild(link("Schedule ↗", sched, "site-schedule")); pop.appendChild(f); }
    const r = anchor.getBoundingClientRect();
    place(pop, r.left, r.bottom + 4);
    // Opened at today's meeting (the one to come), in view.
    const at = rows.querySelector(".now") || rows.querySelector(".on");
    if (at) rows.scrollTop = Math.max(0, at.offsetTop - rows.clientHeight / 3);
    track("menu-open", { where: "meetings" });
  }

  // ---------- the section ----------
  function section({ box, btn, head, nowHead }) {
    noteRead();
    // The meeting shown: today's when the tool starts, then the class day or lecture opened.
    const tm = todayMeeting(), td = tm && cstate.today && tm.date === cstate.today.date, ms = meetings();
    if (view.top === "lecture" && curLec) { const lm = meetingOfLec(curLec); sideShown = { date: lm ? lm.date : null, lec: curLec }; }
    else if (view.top === "meeting" && curMeeting) sideShown = { date: curMeeting.date, lec: curMeeting.lecture ? curMeeting.lecture.id : null };
    else if (!sideShown) sideShown = { date: tm ? tm.date : null, lec: tm && tm.lecture ? tm.lecture.id : null };
    const sm = sideShown.date ? ms.find(x => x.date === sideShown.date) || null : null, onToday = !!tm && !!sm && sm.date === tm.date;
    // The heading: the sidebar's Now (round 3, card 3), which this section opens; Meeting before.
    const th = nowHead || head("today", "Meeting");
    if (!nowHead) th.prepend(icon("cal"));
    if (tm && !onToday) {
      const tb = el("button", "sn-today", (td ? "Today" : "Next class") + " ›");
      tb.title = (td ? "Today's class: " : "The next class: ") + fmtDate(tm.date) + ", " + subject(tm).text;
      tb.addEventListener("click", (e) => { e.stopPropagation(); sideShown = null; go("meeting", "overview", "side", tm); });
      th.appendChild(tb);
    }
    // ‹ Thu, Sep 3 ›: every class meeting, lecture or not; the date lists them all.
    const base = sm || tm, i = ms.indexOf(base);
    const step = el("div", "sn-step");
    const prev = el("button", "sn-prev", "‹"), next = el("button", "sn-next", "›"), date = el("button", "sn-date");
    prev.disabled = i <= 0; next.disabled = i < 0 || i >= ms.length - 1;
    if (!prev.disabled) prev.title = "The meeting before: " + fmtDate(ms[i - 1].date) + ", " + subject(ms[i - 1]).text;
    if (!next.disabled) next.title = "The meeting after: " + fmtDate(ms[i + 1].date) + ", " + subject(ms[i + 1]).text;
    prev.addEventListener("click", (e) => { e.stopPropagation(); go("meeting", "overview", "stepper", ms[i - 1]); });
    next.addEventListener("click", (e) => { e.stopPropagation(); go("meeting", "overview", "stepper", ms[i + 1]); });
    date.appendChild(el("span", "t", sm ? fmtDate(sm.date) : "No class day"));
    const mk = sm && dayMark(sm);
    if (mk) date.appendChild(mk);
    date.title = "Every class meeting, to pick one; the course site's schedule at its foot";
    date.addEventListener("click", (e) => { e.stopPropagation(); meetingList(date, sm); });
    step.append(prev, date, next);
    box.appendChild(step);
    const csl = sm && onToday ? classScreenLink(sm) : null;        // the class screen: today's meeting only (docs/meeting.md)
    if (csl) box.appendChild(csl);
    // The subject: the lecture (it opens the lecture), else what the meeting is (its page).
    const lecId = sm ? (sm.lecture ? sm.lecture.id : null) : sideShown.lec;
    if (lecId && lecById(lecId)) {
      const lr = lecById(lecId), read = lectureRead(lecId);
      if (lr.released) {
        const b = btn("sn-top sn-subj lecture", "Lecture " + lecId + ": " + lr.short, view.top === "lecture" && curLec === lecId && !String(view.item).startsWith("s:") && view.item !== "script",
                      () => openLecture(lecId, "", "side"), "Lecture " + lecId + " as the course site posts it, its code blocks runnable here" + (read ? " (read)" : ""), read ? el("span", "s done", "✓") : null);
        b.dataset.done = read ? "1" : "";
        // Its scripts are no longer listed here (round 4, card 2): My scripts lists every script, and
        // the top bar an assignment's questions.
      } else if (sm) btn("sn-top sn-subj lecture dim", "Lecture " + lecId + ": " + lr.short, false, () => go("meeting", "overview", "side", sm),
                         "Lecture " + lecId + " is posted on the course site before its class; this opens its class day");
    } else if (sm) {
      const s = subject(sm);
      btn("sn-top sn-subj " + s.kind, s.text, view.top === "meeting" && curMeeting && curMeeting.date === sm.date && view.item === "overview",
          () => go("meeting", "overview", "side", sm), fmtDate(sm.date, true) + ": " + s.text + ". Its page: what it is, its scope, what to prepare");
    }
    // Its items, as the bar shows them (S3: only what opens now), each with its done mark.
    if (sm) {
      const here = (it) => view.top === "meeting" && curMeeting && curMeeting.date === sm.date && view.item === it;
      const r = actRelease(sm);
      if (r && r.released) {
        const notes = classNotes(sm.date);
        const b = btn("sn-sub inclass", "In class: " + r.a.title, here("inclass") || icaOn(sm),() => go("meeting", "inclass", "side", sm),
                      "In-class activity (" + actStatus(sm).text + ")" + notes.map(x => "; " + x.note).join(""), r.submitted ? el("span", "s done", "✓") : null);
        nextLine(b, [r.submitted ? "" : isToday(sm) ? "today" : "", ...notes], notes.some(x => x.fresh));
        b.dataset.date = sm.date;
        b.dataset.done = r.submitted ? "1" : "";
      }
      if (sm.lecture && reviewOpen(sm)) {
        const dn = reviewDone(sm), b = btn("sn-sub review", "Review", here("review"), () => go("meeting", "review", "side", sm),
                                             "The review for lecture " + sm.lecture.id + ", due " + fmtDate(sm.date) + ", 7:00 am" + (dn ? " (done)" : ""),
                                             el("span", "s" + (dn ? " done" : " w"), dn ? "✓" : "due " + (sm.date === clockNow().date ? "7:00 am" : short(sm.date))));
        b.dataset.done = dn ? "1" : "";
      }
      if (sm.lecture && recapPosted(sm)) {
        const fresh = recapNew(sm), b = btn("sn-sub recap", "Recap", here("recap"), () => go("meeting", "recap", "side", sm),
                                             "The recap of lecture " + sm.lecture.id + (fresh ? ", posted and not read yet" : ", read"), el("span", fresh ? "newtag" : "s done", fresh ? "new" : "✓"));
        b.dataset.done = fresh ? "" : "1";
      }
    }
    // An earlier class's activity still open (written, not submitted) stays a current activity.
    for (const m of ms.filter(x => tm && x.date < tm.date)) {
      const r = actRelease(m), a = r && r.a;
      if (!r || !r.released || r.submitted || (sm && m.date === sm.date)) continue;
      const notes = classNotes(m.date);
      const b = btn("sn-sub inclass", "In class " + mShort(m) + ": " + a.title, view.top === "meeting" && curMeeting && curMeeting.date === m.date && view.item === "inclass" || icaOn(m),
                    () => go("meeting", "inclass", "side", m), "Still open: not submitted");
      nextLine(b, [fmtDate(m.date) + ", still open", ...notes], notes.some(x => x.fresh));
      b.dataset.date = m.date;
    }
    // To do follows the open assignments (round 4, card 2): renderSide draws them, then MTG.todo.
    lastSm = sm;
  }
  let lastSm = null;
  // A row's next step, on a second line in gray, and a red dot when something is new (round 4,
  // cards 2 and 3): the row says it once instead of a tag here and a row in To do.
  // A part is words, or a To do row ({ note, label, act }) whose note is a link that does what the
  // row did (stepLink in assets/index.html).
  function nextLine(b, parts, fresh) {
    const ps = parts.filter(Boolean);
    if (ps.length) {
      const s = el("span", "s w");
      ps.forEach((x, i) => { if (i) s.appendChild(document.createTextNode(" · ")); s.appendChild(typeof x === "string" ? document.createTextNode(x) : stepLink(x)); });
      b.appendChild(s);
    }
    if (fresh) b.appendChild(el("span", "newtag", "new"));
  }
  // What To do holds for a class day's in-class activity (its answer released): its row carries it.
  const classNotes = (date) => todoRows(null).rows.filter(x => x.inclass === date && x.note);

  // ---------- the Lectures list: each meeting that is no lecture, in its place ----------
  // Placed after the last lecture listed before it (by class day); "" before them all.
  function placed(listed) {
    const out = new Map(), days = listed.map(l => [l.id, (meetingOfLec(l.id) || {}).date || l.date || ""]);
    for (const m of meetings().filter(x => !x.lecture)) {
      let key = "";
      for (const [id, d] of days) if (d && d < m.date) key = id;
      out.set(key, [...(out.get(key) || []), m]);
    }
    return out;
  }
  function row(btn, m) {
    const s = subject(m);
    const b = btn("sn-mtg " + s.kind + (guideDay(m) ? " sg" : ""), fmtDate(m.date) + " · " + s.short, view.top === "meeting" && curMeeting && curMeeting.date === m.date && view.item === "overview",
                  () => go("meeting", "overview", "side", m), fmtDate(m.date, true) + ": " + s.text, dayMark(m));
    b.dataset.date = m.date;
  }

  // ---------- the class day's page of a meeting that is no lecture ----------
  function dayPage(m, card) {
    const s = subject(m), g = guideFor(m), ex = examFor(m), ms = meetings();
    const withIcon = (c, ico) => { const l = c.querySelector(".label"); if (l && !l.querySelector("svg")) l.prepend(icon(ico)); return c; };
    // What the meeting is.
    const c1 = card("In class");
    c1.classList.add("mtg-what");
    c1.appendChild(el("div", "big", s.text));
    c1.appendChild(el("div", "note", isExam(m) ? "On paper. Nothing opens in the tool." : "No in-class activity opens in the tool this day."));
    // Its scope: the lectures, each opening as its page.
    const c2 = withIcon(card("Scope"), "book");
    c2.classList.add("mtg-scope");
    const ids = s.scope ? parseScope(s.scope) : [];
    if (s.scope) {
      c2.appendChild(el("div", "facts", scopeText(s.scope)));
      const cl = el("div", "covers");
      for (const id of ids) {
        const l = lecById(id);
        if (l && l.released) { const b = el("button", "plain", id + ": " + l.short); b.addEventListener("click", () => openLecture(id, "", "meeting-page")); cl.appendChild(b); }
        else cl.appendChild(el("span", "dim", id + (l ? ": " + l.short : "")));
      }
      if (ids.length) c2.appendChild(cl);
    } else {
      const f = el("div", "facts", "The schedule gives what it covers. ");
      const sched = scheduleUrl();
      if (sched) f.appendChild(link("Schedule ↗", sched, "site-schedule"));
      c2.appendChild(f);
    }
    // What to prepare: its study guide, and the work assessed since the exam before.
    const c3 = withIcon(card("What to prepare"), "work"), ul = el("ul", "items");
    c3.classList.add("mtg-prep");
    if (g) {
      const li = el("li"), b = el("button", "plain mtg-guide", g.label);
      b.title = g.label + ": its problems, one at a time" + (T453.views.has("studyguide") ? "" : " (its page)");
      b.addEventListener("click", () => openGuide(g.id, "meeting-page"));
      const def = workDef(g.id), parts = def ? (def.problems || def.questions || []) : [], nst = parts.filter(q => qState(g.id, q).started).length;
      const when = g.assessed ? (g.assessed.date === m.date ? "assessed in class today" : "assessed in class " + fmtDate(g.assessed.date)) : "";
      li.append(b, document.createTextNode("  " + [when, parts.length ? nst + " of " + parts.length + " problems started" : "", isExam(m) ? "My study sheet, on its page, prints the procedures to bring" : ""].filter(Boolean).join(" · ")));
      ul.appendChild(li);
    }
    if (ex) {
      const prev = ms.slice(0, ms.indexOf(ex)).filter(isExam).pop();
      const work = [...workItems().values()].filter(it => it.kind !== "study-guide" && it.assessed && it.assessed.date <= ex.date && (!prev || it.assessed.date > prev.date));
      if (work.length) {
        const li = el("li");
        li.appendChild(el("b", null, "Assessed since " + (prev ? subject(prev).short : "the term began") + ": "));
        work.forEach((it, k) => {
          if (k) li.appendChild(document.createTextNode(", "));
          const a = el("a", null, it.label); a.href = "#";
          a.addEventListener("click", (e) => { e.preventDefault(); go("work", "overview", "meeting", null, it.id); });
          li.appendChild(a);
        });
        ul.appendChild(li);
      }
    }
    if (ids.length) {
      const li = el("li");
      li.appendChild(document.createTextNode("Read again: " + scopeText(s.scope) + ", under Scope"));
      ul.appendChild(li);
    }
    if (!ul.children.length) ul.appendChild(el("li", "dim", "Nothing to prepare is listed for this day."));
    c3.appendChild(ul);
  }

  const todo = ({ box, skip }) => todoBlock(box, lastSm, skip);
  window.MTG = { section, todo, nextLine, placed, row, dayPage, recapNew, subject, guideFor, coming };
})();
