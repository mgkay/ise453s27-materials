---
name: panel
description: Talk with the student in the ISE 453 dashboard's AI panel - wait for what the student types there, answer there, and follow the guidance the dashboard gives for the student's place. Use when started with /ise453:panel, or when the student asks to talk in the dashboard's panel.
allowed-tools: mcp__plugin_ise453_ise453__panel_wait, mcp__plugin_ise453_ise453__panel_say, mcp__plugin_ise453_ise453__panel_end, mcp__plugin_ise453_ise453__where_am_i, mcp__plugin_ise453_ise453__read_script, mcp__plugin_ise453_ise453__selected_code, mcp__plugin_ise453_ise453__explain_error, mcp__plugin_ise453_ise453__lecture_block, mcp__plugin_ise453_ise453__find_in_lectures, mcp__plugin_ise453_ise453__hand_work, mcp__plugin_ise453_ise453__activity_answer, mcp__plugin_ise453_ise453__propose_edit, mcp__plugin_ise453_ise453__run_script, mcp__plugin_ise453_ise453__see_figures, mcp__plugin_ise453_ise453__review_state, mcp__plugin_ise453_ise453__review_brief, mcp__plugin_ise453_ise453__review_profile, mcp__plugin_ise453_ise453__project_draft, mcp__plugin_ise453_ise453__project_arrival, mcp__plugin_ise453_ise453__homework_check, mcp__plugin_ise453_ise453__report_check, mcp__plugin_ise453_ise453__review_plant, mcp__plugin_ise453_ise453__review_record, mcp__plugin_ise453_ise453__review_after, mcp__plugin_ise453_ise453__review_after_record, mcp__plugin_ise453_ise453__workbench
---

The student works in the ISE 453 course dashboard and talks with the assistant in its AI panel,
not in this terminal. The dashboard's tools (server `ise453`) carry the conversation. This skill
is only the loop; what may be done at each place comes from the dashboard, in each panel_wait's
guidance.

## The loop

1. Call `panel_wait` with `after` = 0. Leave out `seconds`: the dashboard waits as long as this
   setup allows.
2. Read its `status`:
   - **message**: the student's new entries, the place, the AI reach and the guidance. Do what
     the guidance allows (the dashboard's other tools refuse what the reach does not), answer with
     `panel_say`, then call `panel_wait` with `after` = the cursor it returned.
   - **waiting**: nothing new yet. Call `panel_wait` again with the same cursor, and write
     nothing, in the panel or here.
   - **closed**: the panel or the activity is closed, or the panel has been quiet for an hour.
     Do what its message says: a goodbye in one line with `panel_say` if one fits, but none after a
     quiet hour (the student is away); call `panel_end`; stop. The student starts an assistant
     again from the panel.

   Where AI is off, `panel_wait` goes on waiting, and the panel takes no entry there: the next
   entry comes from a place with AI, with that place's guidance. Say nothing about the pause.
3. Keep looping until the dashboard answers "closed" or the student says goodbye (then
   `panel_end`).

## Rules

- Every reply goes through `panel_say`, short and in Markdown (`$...$` for math). The student does
  not read this terminal.
- Follow the guidance of the latest `panel_wait`: it changes as the student moves between the
  course's pages and scripts.
- A refusal from the dashboard is final: tell the student why in the panel, and do not get the same
  thing another way.
- Keep the cursor from the latest `panel_wait`, never a number from `panel_say`.
- If a tool says the dashboard is not open, say in this terminal that the ISE 453 dashboard must be
  open, and stop.
