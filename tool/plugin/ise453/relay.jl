# relay.jl: the stdio MCP server Claude Code starts for the ISE 453 course plugin (round 15, Q6;
# the spike's relay, spikes/ai-check/relay.jl, made the course's). It passes each MCP message to
# the running ISE 453 dashboard and each answer back; the dashboard decides every answer.
#
# Standard library only, so it starts in about a second. It reads where the dashboard is
# (dashboard.json in ~/.ise453, or ISE453_LINK_DIR: port and token, written by the dashboard on
# start, outside every repository) for EVERY message, so it follows the dashboard across restarts.
# It answers initialize and ping itself, so Claude Code never marks the server failed because the
# dashboard was not open yet, and while the dashboard is closed it serves the last tool list the
# dashboard wrote (tools.json) and answers each call "Open the ISE 453 dashboard first".
# Each message is handled in its own task, so a slow call never holds up a ping.
#
# Waits (the panel's panel_wait). ISE453_PANEL_WAIT, the seconds this client's configuration lets
# a call wait, goes to the dashboard with every message (the X-ISE453-Wait header); unset, the
# dashboard keeps every wait short enough for any assistant (45 s). The course plugin's .mcp.json
# sets it to 1,500 beside a per-server "timeout" of 30 minutes. A call the dashboard has not
# answered in ISE453_LINK_TIMEOUT seconds (1,200, or the wait and two minutes more) is answered
# "did not answer in time". When the client goes (stdin closes), the relay tells the dashboard
# that every call still open is cancelled, so a panel stops showing the assistant as listening.
#
# Started by the plugin's .mcp.json (other assistants: plugin/ise453/AGENTS.md):
#   julia --startup-file=no --history-file=no ${CLAUDE_PLUGIN_ROOT}/relay.jl

include(joinpath(@__DIR__, "link_client.jl"))

const RELAY_VERSION = "0.2.0"
const WAIT = clamp(something(tryparse(Int, get(ENV, "ISE453_PANEL_WAIT", "")), 0), 0, 1500)
const TIMEOUT = something(tryparse(Float64, get(ENV, "ISE453_LINK_TIMEOUT", "")), max(1200.0, WAIT + 120.0))
const INSTRUCTIONS = "The ISE 453 course dashboard, where the student works. Call where_am_i first: it says " *
    "where the student is and how far AI may help there (reach 0 to 5). When the dashboard refuses, tell the " *
    "student why and do not get the same thing another way. When the student works in the dashboard's AI panel, " *
    "talk there: panel_wait for what the student types, panel_say to answer, and follow the guidance it returns."
const FALLBACK_TOOLS = """{"tools":[{"name":"where_am_i","description":"Where the student is in the ISE 453 course dashboard, and the AI reach in force. Call it first.","inputSchema":{"type":"object","properties":{}}}]}"""

const OUT = ReentrantLock()
emit(s) = lock(OUT) do
    write(stdout, s, "\n")
    flush(stdout)
end
note(s) = try
    println(stderr, "ise453 relay: ", s)       # Claude Code keeps a server's stderr in its log
    flush(stderr)
catch
end

const OPEN_CALLS = Set{String}()               # the ids (raw JSON) of tool calls not answered yet
const OPEN_LOCK = ReentrantLock()

function handle(line)
    m = members(line)
    method = unq(get(m, "method", ""))
    id = get(m, "id", nothing)                    # raw JSON (a number or a string), echoed as it came
    if method == "initialize" && id !== nothing
        pv = get(members(get(m, "params", "{}")), "protocolVersion", "\"2025-06-18\"")
        emit("""{"jsonrpc":"2.0","id":$id,"result":{"protocolVersion":$pv,"capabilities":{"tools":{"listChanged":false}},""" *
             """"serverInfo":{"name":"ise453","title":"ISE 453 course dashboard","version":"$RELAY_VERSION"},"instructions":$(jstr(INSTRUCTIONS))}}""")
        return
    end
    if method == "ping" && id !== nothing
        emit("""{"jsonrpc":"2.0","id":$id,"result":{}}""")
        return
    end
    tracked = method == "tools/call" && id !== nothing
    tracked && lock(() -> push!(OPEN_CALLS, id), OPEN_LOCK)
    reply, why = try
        post(line; timeout = TIMEOUT, wait = WAIT)
    finally
        tracked && lock(() -> delete!(OPEN_CALLS, id), OPEN_LOCK)
    end
    if reply === nothing
        note("$method: $why")
        id === nothing && return                  # a notification: nothing to answer
        if method == "tools/list"
            f = joinpath(DIR, "tools.json")
            s = isfile(f) ? strip(read(f, String)) : ""
            emit("""{"jsonrpc":"2.0","id":$id,"result":$(startswith(s, "{") ? s : FALLBACK_TOOLS)}""")
        elseif method == "tools/call"
            emit("""{"jsonrpc":"2.0","id":$id,"result":{"content":[{"type":"text","text":$(jstr(why))}],"isError":true}}""")
        else
            emit("""{"jsonrpc":"2.0","id":$id,"error":{"code":-32000,"message":$(jstr(why))}}""")
        end
        return
    end
    isempty(strip(reply)) || emit(strip(reply))
end

function main()
    tasks = Task[]
    for line in eachline(stdin)
        isempty(strip(line)) && continue
        filter!(!istaskdone, tasks)
        push!(tasks, @async try
            handle(line)
        catch e
            note("error: " * sprint(showerror, e))
        end)
    end
    # stdin closed (the client is ending): every call still open is cancelled at the dashboard, so
    # a wait does not hold on for nobody; then a moment for answers already on their way, no more.
    ids = lock(() -> collect(OPEN_CALLS), OPEN_LOCK)
    for id in ids
        try
            post("""{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":$id,"reason":"the client closed"}}"""; timeout = 2.0)
        catch
        end
    end
    t0 = time()
    for t in tasks
        timedwait(() -> istaskdone(t), max(0.01, 2.0 - (time() - t0)))
    end
end

main()
