"use strict";
// First-use cards (B2 of the 754-skills plan; docs/firstuse.md): the first time a student opens an
// activity kind, a card above the page says what it is, adapted from 754's _course/first-use.md. One
// card at a time, in the flow of the page (it covers nothing), until "Got it" is pressed; that is
// remembered in this browser (localStorage "ise453-firstuse-<kind>") and never sent anywhere or kept
// in the student's repository. 754 decided first use by the student's own log; the dashboard's
// version is the laptop's, so a card shows again on another computer or after the browser's data goes.
(function () {
  const KEY = (kind) => "ise453-firstuse-" + kind;
  const seen = (kind) => { try { return localStorage.getItem(KEY(kind)) === "1"; } catch (e) { return false; } };
  const remember = (kind) => { try { localStorage.setItem(KEY(kind), "1"); } catch (e) {} };

  // What goes where at a Submit, said once for the script-based kinds (the AI panel's conversation goes with the script).
  const RECORD = "Submit sends the script to GitHub with the AI panel's conversation about it (its -ai.md file) and adds one line to activity-log.jsonl: " +
                 "what was done and the closing answers. Until Submit, nothing goes to GitHub.";
  const CARDS = {
    review: { title: "The review",
      text: ["The review is a short rehearsal before class: a check named, a prediction written, the block run and a verdict given, for two of the lecture's code blocks, " +
             "then a talk in the AI panel and six questions. The course runs lecture, review, homework, exam; each step rehearses what the next one assesses.",
             "Submit sends the review's file to GitHub, with the talk's record in it (the questions asked and what was said about each), and adds one line to activity-log.jsonl with the closing answers. Until Submit, nothing goes to GitHub."] },
    homework: { title: "Homework",
      text: ["Homework is assessed work on the lecture's models. Each question has its own script; Check runs the mechanical checks on it before it is submitted, and grades nothing.", RECORD] },
    studyguide: { title: "The study guide",
      text: ["The study guide is ungraded practice for the exam. Each question is attempted in the student's own words, or from a photo of work on paper, and sent; " +
             "the answer is released only for a real attempt.",
             "Sending adds one line to activity-log.jsonl: the questions attempted and the closing answers."] },
    project: { title: "The client project",
      text: ["The client is a business, not an engineer, and holds the data. A request is written in plain words, the student's own, shown back word for word and sent only when confirmed; " +
             "the client answers in the client's own time and carries at most two requests at a time.",
             "Each request adds one line to activity-log.jsonl: the requests sent and the items held."] },
    inclass: { title: "The in-class activity",
      text: ["An in-class activity is worked in class, in a group, with its script open here. In a group, one Submit is made for all of its members.",
             "Submit sends the script, its figures and results, and the AI panel's conversation about it to GitHub; no line is added to activity-log.jsonl for it. Until Submit, nothing goes to GitHub."] },
    workbench: { title: "The workbench",
      text: ["A workbench works an activity in stages: each stage has its fields, a prediction and a check, and its own Submit.",
             "A stage's Submit sends its work to GitHub, with the AI panel's conversation about it in an in-class activity; no line is added to activity-log.jsonl for it. Until a stage is submitted, nothing of it goes to GitHub."] },
    activity: { title: "An activity outside class",
      text: ["This activity is done outside class, with its script open here, and sent with Submit.", RECORD] },
  };
  T453.firstUseCards = CARDS;

  // The kind of activity the place in front is, or "": the dashboard's own words for where the student is.
  function kindHere() {
    if (!view) return "";
    if (view.top === "meeting" && view.item === "review") return "review";
    if (view.top === "meeting" && view.item === "inclass") { const a = actOf(curMeeting); return a && a.mode === "out-of-class" ? "activity" : "inclass"; }
    if (view.top === "workbench") return "workbench";
    if (view.top === "check") return "homework";
    if (view.top === "studyguide") return "studyguide";
    if (view.top === "project") return "project";
    if (view.top === "work" && curWork && curWork !== UNFILED) {
      const it = workItems().get(curWork), k = it ? it.kind : "";
      return k === "homework" ? "homework" : k === "study-guide" ? "studyguide" : k === "project" ? "project" : "";
    }
    return "";
  }

  const box = el("div", "fu");
  box.id = "firstuse";
  box.hidden = true;
  $("main").prepend(box);
  function show(kind) {
    const c = kind && !seen(kind) ? CARDS[kind] : null;
    if (!c) { box.hidden = true; delete box.dataset.kind; return; }
    if (box.dataset.kind === kind && !box.hidden) return;
    box.innerHTML = "";
    box.dataset.kind = kind;
    const ok = el("button", "fu-ok", "Got it");
    ok.title = "Remembered on this computer; it is not sent anywhere";
    ok.addEventListener("click", () => { remember(kind); box.hidden = true; delete box.dataset.kind; track("first-use", { kind, dismissed: true }); });
    box.append(el("div", "fu-title", c.title), ...c.text.map(t => el("p", "fu-text", t)), ok);
    box.hidden = false;
    track("first-use", { kind, shown: true });
  }
  T453.registerPlaceItem({ id: "firstuse", order: 2000, places: ["class", "work", "unfiled", "other"], render() { show(kindHere()); } });
  T453.firstUse = { kind: kindHere, seen, show };
})();
