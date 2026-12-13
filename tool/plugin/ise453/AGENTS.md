# ISE 453: working with the course dashboard's AI panel

The course ships this file for coding assistants other than Claude Code (OpenAI Codex CLI, GitHub
Copilot CLI, VS Code's agent mode, and others that read AGENTS.md and speak MCP). The course
setup copies it into the course folder as `AGENTS.md`. Claude Code needs none of it: the course
plugin brings the same loop as its `panel` skill.

The student works in the ISE 453 course dashboard and talks with the assistant in the dashboard's
AI panel. The dashboard decides what an assistant may do at each place (the AI reach, 0 to 5) and
says so in every answer; its tools refuse what the reach does not allow.

## The loop

When the student asks to talk in the panel (or says "Call the ise453 panel_wait tool with after =
0, and follow what it returns"):

1. Call the `ise453` server's `panel_wait` with `after` = 0. Leave out `seconds`.
2. Read its `status`:
   - **message**: the student's new entries, the place, the AI reach and the guidance for the
     place. Do what the guidance allows, answer with `panel_say` (the student reads only the
     panel), then call `panel_wait` with `after` = the cursor it returned.
   - **waiting**: nothing new yet. Call `panel_wait` again with the same cursor; write nothing.
   - **closed**: the panel or the activity is closed. Say a one-line goodbye with `panel_say` if
     it fits, call `panel_end`, and stop. Where AI is off, `panel_wait` goes on waiting (the panel
     takes no entry there); say nothing about the pause.
3. Keep looping until "closed", or until the student says goodbye (then `panel_end`).

A refusal from the dashboard is final: tell the student why in the panel, and do not get the same
thing another way. Without Claude Code's edit hook, the dashboard cannot stop this assistant's own
file edits: below reach 5, change a course script only through `propose_edit`, never directly.

## Connecting the assistant (once)

The link is the course plugin's relay, a standard-library Julia script that passes MCP messages to
the running dashboard: `<course folder>/materials/tool/plugin/ise453/relay.jl` (below, `RELAY`,
written as an absolute path). Julia must be on the PATH.

**OpenAI Codex CLI** (`~/.codex/config.toml`):

    [mcp_servers.ise453]
    command = "julia"
    args = ["--startup-file=no", "--history-file=no", "RELAY"]
    startup_timeout_sec = 30

**GitHub Copilot CLI** (`~/.copilot/mcp-config.json`):

    {
      "mcpServers": {
        "ise453": {
          "type": "local",
          "command": "julia",
          "args": ["--startup-file=no", "--history-file=no", "RELAY"],
          "tools": ["*"]
        }
      }
    }

The same JSON in a file can serve one session only: `copilot --additional-mcp-config @<file>`.
Copilot CLI needs a Copilot plan that includes it (Copilot Free does; students verified through
GitHub Education get Copilot Pro); without one it stops with "Access denied by policy settings".
Sign Copilot in with `copilot login`. If Copilot reports "Third-party MCP servers are disabled by
your organization's Copilot policy", the ise453 tools are missing: a Copilot license still being
set up does this for a few minutes, and an organization's Copilot policy can turn MCP servers off.

**VS Code agent mode** (`.vscode/mcp.json` in the course folder):

    {
      "servers": {
        "ise453": { "type": "stdio", "command": "julia", "args": ["--startup-file=no", "--history-file=no", "RELAY"] }
      }
    }

## Waits

`panel_wait` holds a call for 45 seconds at most by default, under the 60-second tool timeout these
assistants use (Codex CLI's `tool_timeout_sec` defaults to 60), and then answers "waiting". Each
"waiting" answer costs the assistant one model turn, so an idle panel costs about 80 turns an hour.
Where the assistant's tool timeout can be raised, raise it and let the relay say so: for Codex CLI,
these two lines added to the `[mcp_servers.ise453]` table above

    tool_timeout_sec = 1800
    env = { ISE453_PANEL_WAIT = "1500" }

let each wait last up to 25 minutes (the relay's `ISE453_PANEL_WAIT` must stay below the
assistant's own timeout). Claude Code's course plugin sets the same pair.
