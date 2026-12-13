---
name: agent-question
description: Draft the formulation and the implementation of the student's model for an ISE 453 agent question, in the dashboard's workbench files, from the concept the student wrote. Use when the student asks Claude to draft, translate, formulate or implement the model of a homework's agent question, or names the workbench.
allowed-tools: mcp__plugin_ise453_ise453__where_am_i, mcp__plugin_ise453_ise453__workbench, Read, Edit, Write, Bash(julia:*)
---

The agent question of an ISE 453 homework is worked in the dashboard's workbench. The student's
model is the student's: its name, its relation to a lecture model, its concept (the model
format's keywords), its predictions and its checks. Claude translates the concept into a
formulation and an implementation, and nothing else. The deep dive's rule: Claude drafts the
formulation, then the implementation, keeping the concept's constraint names, and asks where the
concept is ambiguous rather than resolving it. It never edits the concept.

The same workbench serves an in-class activity whose header has `#! workbench:`: its files are
`<id>.md` (the student's words) and `<id>-claude.md` (Claude's), beside the activity's script, and
Claude works there only at that activity's AI level, which the `workbench` tool reports.

## 1. Find the files

Call the dashboard's `workbench` tool (server `ise453`) with no arguments. It names the four files
and who writes each, the stage released, the concept as the student wrote it, and the constraint
names and assumption letters to keep. If the tool is not there, call `where_am_i`: the open script
is `work/<item>/<item>-<q>.jl`, and the other files sit beside it:

| File | Whose | Claude may |
|:--|:--|:--|
| `<item>-<q>.md` | the student's own words | read only; never edit, never write |
| `<item>-<q>-claude.md` | Claude's draft | write |
| `<item>-<q>.jl` | the script | write only cells titled `## ... (Claude's draft)` |
| `<item>-<q>-checks.json` | the dashboard's record | never edit |
| `released/` | what the course released | read only |

If the dashboard says the AI reach is below 5, that the question is closed (every stage
submitted), or that the script is not an agent question's, say so in one sentence and stop.

## 2. Check the concept first

Read the student's `## Concept`. If it is not complete (the tool lists what is missing), or a
constraint has no name, or a phrase can be read two ways, do not complete or choose for the
student: write the question under `## Questions for the student` in Claude's file and tell the
student. Use only data that `released/` holds; never guess a later stage's data.

## 3. Write Claude's file: the formulation

`<item>-<q>-claude.md`, in this shape:

    # HW 1, Q4: Claude's draft

    Written by Claude Code from the student's concept in hw1-q4.md. The implementation is in
    hw1-q4.jl, in the cell "Implementation (Claude's draft)".

    ## Formulation

    **minimize:** ...            (the concept's own objective, in symbols)
    **solve for:** (a) ...       (each unknown with its domain)
    **subject to:** (a) <name>: ... (the concept's constraints, same letters and names)
    **assumptions:** (a) ...     (the concept's, same letters)

    where <each symbol, with units; the released data>

    ## Questions for the student

    - ... (or "None this time" and why)

Formulas in LaTeX between `$...$` (the dashboard renders them). Keep the student's letters and
names exactly; add no constraint or assumption the concept does not have: ask instead.

## 4. Write the implementation in the script

Add (or replace) one cell in `<item>-<q>.jl`, titled `## Implementation (Claude's draft)`, after
the student's own cells; change no other cell. In it:

- each constraint's name appears on the line that carries it (a JuMP constraint by that name,
  `@constraint(model, cycle_time, ...)`, or a trailing comment `# cycle time`);
- each assumption is checked where it can be (`@assert`, an input check) and its line carries
  `# assumption (a)`, as the lectures' implementations do;
- the released data, named as in the formulation's `where`.

Run the script once (`julia --project=<course environment> <script>`, or ask the student to run it
in the dashboard) and fix only what stops it. Do not run the student's checks and do not report
whether the answer is right: the predictions and the checks are the student's, saved in the
dashboard before each result.

## 5. Tell the student

In two or three sentences: what was written where, the questions left for them, and that the
workbench shows the draft beside their sections. Do not suggest predictions, check names or
verdicts.
