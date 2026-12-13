# panel_stop.jl: the course plugin's Stop hook for Claude Code (optional, Claude Code's alone;
# docs/panel.md, "Claude Code's extras"). When Claude Code is about to end its turn while the
# student is still in the dashboard's AI panel, it sends Claude back to the panel loop once.
#
# It blocks only when all hold: this is not already a continuation it caused (stop_hook_active),
# the dashboard answers, the panel is open to the assistant (AI off included: the assistant pauses
# there, round 3 of the site view's questions, 12/08), no panel_end, nobody is listening now, and a
# panel_wait returned within the last 30 minutes (the time bound: an assistant away longer
# is let go). Otherwise, and whenever the dashboard is not running, Claude Code stops as usual.

include(joinpath(@__DIR__, "..", "link_client.jl"))

const BOUND = 1800          # seconds since the last panel_wait returned

function main()
    m = members(read(stdin, String))
    get(m, "stop_hook_active", "false") == "true" && return
    r = ask_dashboard("ise453/panel", "{}"; timeout = 5.0)
    r === nothing && return
    yes(k) = get(r, k, "false") == "true"
    since = something(tryparse(Int, get(r, "since_return", "-1")), -1)
    (yes("open") && !yes("ended") && !yes("waiting") && 0 <= since <= BOUND) || return
    println("""{"decision":"block","reason":"The student is still in the ISE 453 dashboard's AI panel and reads replies only there. Call panel_wait with the cursor the last one gave (leave out seconds) and answer with panel_say; if the conversation is over, call panel_end instead."}""")
end

main()
