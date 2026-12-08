#!/bin/bash
# Start the ISE 453 course dashboard with no window (macOS; round 19, card 1): what start.js does on
# Windows. The ISE 453 app (make-shortcut-mac.sh) runs this. The page opens in the browser;
# closing its tab stops the tool, and so do fifteen minutes with no page open. The tool's
# messages go to run/tool.log. First run on a Mac in the TA's trial (12/07, macOS 26.7.3, Apple silicon).
here="$(cd "$(dirname "$0")/.." && pwd)"
run="$here/run"; url_file="$run/tool.url"; log="$run/tool.log"; failed="$run/tool.failed"
# What opens: the student's work folder, ISE453/work, found from this file's own place (the tool is
# ISE453/materials/tool, so it is ../../work). An argument names a script or folder instead. A
# development checkout has no ../../work: there the variable PROTO_FIRST names the script.
work="$(cd "$here/../../work" 2>/dev/null && pwd)"
first="${1:-${work:-$PROTO_FIRST}}"
wait_seconds=180                      # a first start compiles, so it can take a minute or more
mkdir -p "$run"
# run/ holds tool.url (the page's address with its key) and tool.log: the owner's alone
# (docs/security.md, finding 3). The log is made 0600 before Julia writes to it.
chmod 700 "$run"
touch "$log"
chmod 600 "$log"

say() { osascript -e "display dialog \"$1\" with title \"ISE 453 course dashboard\" buttons {\"OK\"} default button 1 with icon caution" >/dev/null 2>&1; }
if [ -z "$first" ]; then say "There is no work folder to open: this tool is not in an ISE453 folder (ISE453/materials/tool)."; exit 1; fi

# A running tool answers /api/ping with its token: then its page is opened and nothing starts.
if [ -f "$url_file" ]; then
  url="$(tr -d '[:space:]' < "$url_file")"
  base="${url%%/\?t=*}"; tok="${url##*\?t=}"
  if curl -s -f -m 3 -X POST -H "X-Token: $tok" "$base/api/ping" >/dev/null 2>&1; then
    open "$url"; exit 0
  fi
fi
rm -f "$url_file" "$failed"

# An app started from Finder has a short PATH, so look where juliaup and Homebrew put julia.
julia="$(command -v julia)"
for j in "$HOME/.juliaup/bin/julia" /opt/homebrew/bin/julia /usr/local/bin/julia; do
  [ -z "$julia" ] && [ -x "$j" ] && julia="$j"
done
if [ -z "$julia" ]; then say "Julia was not found. Run the course setup again, or ask Claude Code to repair it."; exit 1; fi

# Started from the tool's folder: juliaup takes a folder's version (juliaup override set, in the
# course folder or above) from where julia starts, and an app starts in /.
cd "$here" || exit 1
( "$julia" --startup-file=no --project="$here" "$here/src/main.jl" "$first" > "$log" 2>&1 || echo $? > "$failed" ) &

for ((i = 0; i < wait_seconds * 2; i++)); do
  [ -f "$url_file" ] && exit 0                 # listening: the tool opens its page itself
  if [ -f "$failed" ]; then
    gist="$(grep -m1 -A5 '^ERROR' "$log" || tail -n 15 "$log")"
    say "Julia stopped before the tool started. What Julia said (all of it is in run/tool.log): ${gist//\"/\'}"
    exit 1
  fi
  sleep 0.5
done
say "The tool has not started after 3 minutes. It may still be preparing its packages; its page opens by itself if it starts."
exit 1
