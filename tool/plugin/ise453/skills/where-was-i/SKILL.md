---
name: where-was-i
description: Say where the student is in the ISE 453 course dashboard, in two sentences - the open lecture or work item, the open script, its last error if any, and how far AI may help there. Use when the student asks where they were, what they had open, or what they were working on in the dashboard.
allowed-tools: mcp__plugin_ise453_ise453__where_am_i
---

Call the `where_am_i` tool of the ISE 453 dashboard (server `ise453`) once, with no arguments.
Then answer in exactly two sentences, in plain words, and nothing else:

1. Where the student is: the open lecture or work item and the open script (its title, and its
   path in the course folder), and, if the last run failed, the line and the error in a few
   words.
2. How far AI may help there: the reach in force (0 to 5) and what it allows, in the tool's own
   terms. If the activity is closed, say so instead.

Rules:
- Use only what `where_am_i` returns. Read no file, run nothing, and fix nothing.
- If the tool says the dashboard is not open, answer in one sentence: open the ISE 453 dashboard
  first, then ask again.
- If the reach is 0 or 1, do not offer help with the script; say that this activity keeps AI out
  and why, as the tool words it.
