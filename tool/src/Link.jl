#=
Link: the dashboard's side of its link to the student's own Claude Code (round 15, Q6: the relay,
the "Open Claude Code" button and a course plugin; deep dive Secs. 3, 10 and 17).

Claude Code starts the course plugin's stdio relay (plugin/ise453/relay.jl). The relay reads
where the dashboard is from a file outside every repository (~/.ise453/dashboard.json, written
here on start and removed on stop) and posts each MCP message to the dashboard, which answers it
here from what the dashboard itself knows: a Ctx the server fills for each request.

- advertise / withdraw: the port and a link token of its own (not the page's token), on start
  and on stop. http_reply: the whole of the server's /link route (Host, Origin, token, JSON).
- handle: one JSON-RPC message from the relay answered (tools/list, tools/call, ping).
- The first tools: where_am_i, read_script, lecture_block, explain_error, each registered with
  register_tool!, through which a feature adds its own (src/features/LinkUI.jl). Every answer carries
  the AI reach in force (0 to 5), which the dashboard decides from the script's "#! ai:" header
  and its own state, never from anything the relay or Claude sends. A tool the reach forbids
  answers with a refusal that says why; a closed activity answers "closed".
- open_claude: a terminal running `claude` in a folder (Windows: a new console through
  cmd/start, which opens in Windows Terminal where it is the default; macOS: Terminal through
  osascript), with a dry run that returns the command instead.

Every tool answers at once (reads only), well under Claude Code's 30-minute abort of a silent
call. A tool that waits (the panel's panel_wait, src/features/Panel.jl) returns within
wait_bound: SHORT_WAIT seconds for any assistant, or what the caller's configuration allows (the
relay's X-ISE453-Wait header, set by the course plugin's .mcp.json beside its raised timeout), at
most MAX_WAIT; then it is asked again. Nothing here registers a route: link/README.md lists what
the server routes. Besides MCP's methods, `handle` answers methods of the course's own
("ise453/..." , register_method!) for the plugin's hooks, and hands notifications (a client's
cancellation) to on_notice! handlers.
=#
module Link

import JSON3
using Random, Dates

# Lectures.jl reads a lecture's student script into its blocks. Inside the server it is loaded
# already (Server.Lectures, so Link.jl is included after it); alone, as in a test, Link loads it.
if isdefined(parentmodule(@__MODULE__), :Lectures)
    const Lectures = parentmodule(@__MODULE__).Lectures
else
    include(joinpath(@__DIR__, "Lectures.jl"))
end

const PROTOCOL = 1          # the relay and the dashboard agree on /link and dashboard.json's fields
const SHORT_WAIT = 45       # seconds a waiting tool holds a call by default: under the 60 s tool timeout of
                            # Codex CLI and of clients built on the MCP SDK, so any assistant tolerates it
const MAX_WAIT = 1500       # seconds: the longest any tool may wait, when the caller's configuration allows
                            # it (Claude Code with the course plugin: 25 minutes, under its raised 30-minute timeout)
const MAX_TEXT = 60_000     # characters of a script or block returned at most

# ---------- the AI reach (deep dive Sec. 3; round 15, Q1) ----------
# The page's own words for each reach (the AI line at the foot of the dashboard, AI_WORDS in
# assets/index.html), so the assistant names a reach as the student sees it, never by its number.
const REACH_NAMES = ("off", "hand-off only", "explain only", "talk it over, gated",
                     "proposes changes", "full")
const SAY_REACH = "To the student, name it by the AI line's words at the foot of the dashboard (\"AI: explain only\"), never by its number."
# What the assistant may do at each reach, in one line, so a refusal never surprises.
const REACH_MAY = (
    "nothing through the dashboard",
    "nothing through the dashboard; the student brings to Claude only what they choose",
    "read the student's script, its runs and the lectures; explain the concept and point at lecture blocks and lines; " *
    "never state or confirm a value, a result or the missing expression of an unsolved homework line, even in words " *
    "or when the student offers a guess; write nothing",
    "converse in the activity's panel; a value only after the student's own entry is saved; write no course code",
    "propose changes for the student to predict, then accept or reject; never edit the file",
    "edit and run freely")

"""
    Reach(level, why)

The AI reach in force, 0 to 5, and why, in words a refusal can quote ("this activity allows no
AI until its answer is released").
"""
struct Reach
    level::Int
    why::String
end
reach_name(r::Reach) = REACH_NAMES[r.level+1]
reach_dict(r::Reach) = Dict{String,Any}("level" => r.level, "name" => reach_name(r), "why" => r.why,
                                        "may" => REACH_MAY[r.level+1])

const NO_SETTING = Reach(0, "this script has no course AI setting, so the link reads nothing from it")
# A page with no script in front, a homework's page on the way to its question: nothing to read,
# so 0, but a panel_wait under way keeps waiting there instead of ending the session (Panel.jl).
const NOTHING_OPEN = Reach(0, "no script is open here")
const UNTIL_RELEASE = "this activity allows no AI until its answer is released"
const IN_CLASS = "this in-class activity allows no AI in class; explain only once its answer is released"
const AFTER_CLASS = "the in-class activity's answer is released: explain only, to compare the group's script with it"

# A script's header: its leading "#! key: value" lines (Kit.header's rule, repeated here so the
# link needs nothing else of the server).
function header(src::AbstractString)
    h = Dict{String,String}()
    for line in split(src, '\n')
        m = match(r"^#!\s*([A-Za-z]+)\s*:\s*(.*?)\s*$", line)
        m === nothing && (startswith(line, "#") ? continue : break)
        h[lowercase(m[1])] = m[2]
    end
    return h
end

"""
    reach_of(header; released = false, default = NO_SETTING) -> Reach

The reach a script's header sets. `#! ai:` takes `off` (0), a number 0 to 5, or two numbers with
the word "release" ("0 until released, then 3"): the first before the activity's answer is
released, the second after. A header with no `ai:` line falls back on its `kind:` as the page's
AI line does (guide 0, then 3 after the release; agent 5; foundation and by-hand scripts 2,
phase A) and on `mode: in-class` (0); else `default`. A value that cannot be read gives 0.

An in-class activity (`mode: in-class`) is the one rule that turns AI on after class: its
`#! ai:` line (`off`, or none) holds in class, and once its answer is released (`released`: the
day after class, as the server decides it, docs/posted.md) the reach is at least 2, explain only,
so the student's assistant can compare the group's script with the answer. A line that names
its own reach after the release ("0 until released, then 0") keeps it, and a higher reach stays.
"""
function reach_of(h::AbstractDict; released::Bool = false, default::Reach = NO_SETTING)
    v = lowercase(strip(String(get(h, "ai", ""))))
    inclass = lowercase(strip(String(get(h, "mode", "")))) == "in-class"
    after(r::Reach) = inclass && released && r.level < 2 ? Reach(2, AFTER_CLASS) : r
    if !isempty(v)
        v in ("off", "none") && return after(Reach(0, inclass ? IN_CLASS : "this activity allows no AI"))
        nums = [parse(Int, m.match) for m in eachmatch(r"\d+", v)]
        bad = Reach(0, "this script's AI setting (\"$v\") cannot be read, so the link allows no AI")
        (isempty(nums) || any(n -> !(0 <= n <= 5), nums)) && return bad
        if occursin("releas", v) && length(nums) == 2
            released && return Reach(nums[2], "the activity's answer is released")
            return Reach(nums[1], nums[1] == 0 ? UNTIL_RELEASE :
                                  "until its answer is released, this activity allows reach $(nums[1])")
        end
        length(nums) == 1 || return bad
        n = nums[1]
        return after(Reach(n, n == 0 ? (inclass ? IN_CLASS : "this activity allows no AI") :
                              n == 1 ? "this activity allows only a hand-off" : "the script's header sets reach $n"))
    end
    kind = lowercase(strip(String(get(h, "kind", ""))))
    kind == "guide" && return released ? Reach(3, "the study guide's answer is released: first-slip help") :
                                         Reach(0, UNTIL_RELEASE)
    kind == "agent" && return Reach(5, "an agent question: the agent writes and runs the code")
    kind in ("foundation", "by-hand") && return Reach(2, "a homework script in phase A: explain, never edit")
    inclass && return after(Reach(0, "an in-class activity allows no AI in class unless it declares a part; explain only once its answer is released"))
    return default
end

# The prototype's release: a guide problem's answer is in work/<item>/released/<pid>-answer.md,
# beside the script (Server.submit_attempt puts it there; the page's guideReleased reads it).
function answer_released(path::AbstractString, h::AbstractDict = header(read(path, String)))
    pid = String(get(h, "pid", get(h, "question", "")))
    isempty(pid) && return false
    return isfile(joinpath(dirname(path), "released", pid * "-answer.md"))
end

"The reach a script file's header sets, read from the file on the dashboard's side."
function reach_of_file(path::AbstractString; released = nothing, default::Reach = NO_SETTING)
    isfile(path) || return default
    h = header(read(path, String))
    return reach_of(h; released = released === nothing ? answer_released(path, h) : released, default = default)
end

# ---------- what the server tells the link, per request ----------
"""
    Ctx(; root, script, place, reach, last_error, closed, lecture_root, worker, reach_for)

What the dashboard knows when a call arrives, filled by the server (link/README.md):
- `root`: the student root (ISE453/work); the link reads no script outside it.
- `script`: the open script (the tab in front), an absolute path, or "".
- `place`: the open lecture or work item: "kind" (lecture, work, activity, other), "id", "title".
- `reach`: the reach in force for the open script, decided by the dashboard (reach_of_file).
- `last_error`: the open script's last run's error, as Kit reports it ((line, simple, julia),
  a NamedTuple or a Dict), or nothing.
- `closed`: the activity has been closed by the student; every tool then answers "closed".
- `lecture_root`: the lectures' folder (Server.lecture_root()).
- `worker`: the open script's Julia session in a few words ("ready", "running line 12"), or "".
- `reach_for`: a named script's own reach (path -> Reach); reading it takes the lower of that
  and the reach in force.
- `focus`: what else the page last reported, for a registered tool to read: "selection", the
  lines selected in the open script ("from", "to", 1-based), for one.
- `again`: a function of no arguments giving the Ctx as it is now (the server's), for a tool that
  waits and must notice the student moving on; `nothing` where there is none.
- `wait_max`, `request_id`: set by `handle` for each call: the longest wait the caller's
  configuration allows (0: SHORT_WAIT), and the JSON-RPC id (a client's cancellation names it).
"""
Base.@kwdef mutable struct Ctx
    root::String = ""
    script::String = ""
    place::Dict{String,Any} = Dict{String,Any}()
    reach::Reach = NO_SETTING
    last_error::Any = nothing
    closed::Bool = false
    lecture_root::String = ""
    worker::String = ""
    reach_for::Function = p -> reach_of_file(p)
    focus::Dict{String,Any} = Dict{String,Any}()
    again::Union{Nothing,Function} = nothing
    wait_max::Int = 0
    request_id::Any = nothing
end

"""
    wait_bound(ctx, seconds) -> Int

How long a waiting tool may hold this call: `seconds` if given (at least 1), never more than the
caller allows: `ctx.wait_max` when its configuration says so (at most MAX_WAIT), else SHORT_WAIT.
`ISE453_PANEL_WAIT_CAP` (seconds; for tests and the live check only) lowers it further.
"""
function wait_bound(ctx::Ctx, seconds = nothing)
    allowed = ctx.wait_max > 0 ? min(ctx.wait_max, MAX_WAIT) : SHORT_WAIT
    cap = tryparse(Int, get(ENV, "ISE453_PANEL_WAIT_CAP", ""))
    cap === nothing || (allowed = min(allowed, max(cap, 1)))
    s = seconds isa Real ? seconds : seconds isa AbstractString ? tryparse(Float64, seconds) : nothing
    (s === nothing || !isfinite(s)) && return allowed
    return clamp(round(Int, s), 1, allowed)
end

# ---------- paths: only under the student root ----------
slash(p) = replace(p, '\\' => '/')
pathkey(p) = Sys.iswindows() ? lowercase(p) : p
trimsep(p) = (q = rstrip(p, ['\\', '/']); isempty(q) || endswith(q, ':') ? p : q)
function under(q, base)
    q, b = pathkey(q), pathkey(base)
    return q == b || startswith(q, joinpath(b, ""))
end

"""
    resolve(root, rel) -> String

The absolute path of `rel` (relative to the root, or absolute) if it lies under the student root,
symbolic links followed; "" otherwise.
"""
function resolve(root::AbstractString, rel::AbstractString)
    (isempty(root) || isempty(rel) || occursin('\0', rel)) && return ""
    base = trimsep(normpath(abspath(root)))
    p = trimsep(normpath(isabspath(rel) ? rel : joinpath(base, rel)))
    under(p, base) || return ""
    if ispath(p)                            # a link inside the root may lead out of it
        rb, rp = realpath(base), realpath(p)
        under(rp, rb) || return ""
    end
    return p
end

relpath_shown(ctx::Ctx, p) = (q = resolve(ctx.root, p); isempty(q) ? "" : slash(relpath(q, trimsep(normpath(abspath(ctx.root))))))

# What goes to Claude names no folder above the student root: the home folder holds the
# student's account name.
function scrub(s::AbstractString, ctx::Ctx)
    out = String(s)
    for base in (isempty(ctx.root) ? String[] : [trimsep(normpath(abspath(ctx.root)))])
        for b in unique([base, slash(base)])
            out = replace(out, b * "\\" => "", b * "/" => "", b => ".")
        end
    end
    h = homedir()
    for b in unique([h, slash(h)])
        isempty(b) || (out = replace(out, b => "~"))
    end
    return out
end

# ---------- the tools: a registry other features add to ----------
obj(props, req = String[]) = Dict{String,Any}("type" => "object", "properties" => props, "required" => req)
const TOOLS = Dict{String,Any}[]          # tools/list's entries (and tools.json's), in registration order
const CALLS = Dict{String,Function}()     # name => fn(ctx, args) -> answer Dict
const NEEDS = Dict{String,Int}()          # name => the reach a tool needs
const CLOSED_OK = Set{String}(["where_am_i"])   # tools that answer for themselves when the activity is closed

"""
    register_tool!(name, description, input_schema, fn; needs = 0, closed_ok = false)

A tool the link serves: `fn(ctx::Ctx, args::AbstractDict)` returns an answer Dict, made with
`base_answer(name, ctx)` and filled (or `refusal`, `failure`). Below reach `needs` it is refused
before `fn` is called, saying why; with the activity closed it answers "closed" (where_am_i, and
a tool registered with `closed_ok`, answers for itself: the panel's tools say goodbye there).
Registering a name again replaces it. The four first tools are registered here; a feature
registers its own from its file (src/features/*.jl), before the dashboard advertises, so
tools.json lists them too.
"""
function register_tool!(name::AbstractString, description::AbstractString, input_schema::AbstractDict, fn::Function;
                        needs::Integer = 0, closed_ok::Bool = false)
    0 <= needs <= 5 || error("A tool's reach is 0 to 5: $needs")
    name = String(name)
    occursin(r"^[a-z][a-z0-9_]*$", name) || error("A tool's name is lower case, digits and underscores: $name")
    entry = Dict{String,Any}("name" => name, "description" => String(description),
                             "inputSchema" => Dict{String,Any}(String(k) => v for (k, v) in input_schema))
    i = findfirst(t -> t["name"] == name, TOOLS)
    i === nothing ? push!(TOOLS, entry) : (TOOLS[i] = entry)
    CALLS[name] = fn
    NEEDS[name] = Int(needs)
    closed_ok ? push!(CLOSED_OK, name) : (name == "where_am_i" || delete!(CLOSED_OK, name))
    return nothing
end
tool_names() = [t["name"] for t in TOOLS]

# Seen by a feature: each tool call as it arrives, fn(name, ctx) (the panel shows the assistant at work).
const ON_CALL = Function[]
on_call!(fn::Function) = (push!(ON_CALL, fn); nothing)

# Methods of the course's own, beside MCP's: "ise453/<name>", answered for the plugin's hooks
# (Claude Code's PreToolUse hook asks a file's reach), never listed as tools. fn(ctx, params) -> Dict.
const METHODS = Dict{String,Function}()
function register_method!(name::AbstractString, fn::Function)
    startswith(name, "ise453/") || error("A course method's name starts with ise453/: $name")
    METHODS[String(name)] = fn
    return nothing
end

# Notifications the dashboard acts on (a client's "notifications/cancelled" ends a wait):
# fn(params) for each, by method; a handler's error is ignored, as a notification has no answer.
const NOTICES = Dict{String,Vector{Function}}()
on_notice!(method::AbstractString, fn::Function) = (push!(get!(() -> Function[], NOTICES, String(method)), fn); nothing)

lower(a::Reach, b::Reach) = b.level < a.level ? b : a

function base_answer(tool, ctx::Ctx, r::Reach = ctx.reach)
    Dict{String,Any}("tool" => tool, "status" => "ok", "reach" => reach_dict(r),
                     "activity" => ctx.closed ? "closed" : "open")
end

function refusal(tool, ctx::Ctx, r::Reach)
    a = base_answer(tool, ctx, r)
    need = NEEDS[tool]
    a["status"] = "refused"
    a["message"] = "Refused: $(r.why) (AI reach $(r.level), $(reach_name(r))); $tool needs reach $need " *
                   "($(REACH_NAMES[need+1])). Tell the student why, and do not get the same thing another way. " * SAY_REACH
    return a
end

function closed_answer(tool, ctx::Ctx)
    a = base_answer(tool, ctx)
    a["status"] = "closed"
    a["message"] = "The activity is closed in the dashboard. Say a short goodbye and end the session; do not call the dashboard again."
    return a
end

function failure(tool, ctx::Ctx, msg)
    a = base_answer(tool, ctx)
    a["status"] = "error"
    a["message"] = msg
    return a
end

script_title(path, h = header(read(path, String))) = String(get(h, "title", basename(path)))

function errinfo(e)
    e === nothing && return nothing
    g(k) = e isa AbstractDict ? get(e, String(k), get(e, k, nothing)) : (hasproperty(e, k) ? getproperty(e, k) : nothing)
    line = g(:line)
    line = line isa Integer ? Int(line) : something(tryparse(Int, string(something(line, ""))), 0)
    return (line = line, simple = string(something(g(:simple), "")), julia = string(something(g(:julia), "")))
end

numbered(lines, from, to; mark = 0) =
    join(["$(i == mark ? ">" : " ")$(lpad(i, 4)) | $(lines[i])" for i in max(from, 1):min(to, length(lines))], "\n")

function capped(s)
    length(s) <= MAX_TEXT && return s
    i = prevind(s, MAX_TEXT + 1)
    return s[1:i] * "\n(cut at $MAX_TEXT characters; $(length(s) - length(s[1:i])) more not shown)"
end

function where_am_i(ctx::Ctx, args)
    a = base_answer("where_am_i", ctx)
    a["place"] = isempty(ctx.place) ? nothing : Dict{String,Any}(String(k) => v for (k, v) in ctx.place)
    if !isempty(ctx.script) && isfile(ctx.script)
        rel = relpath_shown(ctx, ctx.script)
        a["script"] = Dict{String,Any}("path" => isempty(rel) ? nothing : rel, "name" => basename(ctx.script),
                                       "title" => isempty(rel) ? nothing : script_title(ctx.script))
        isempty(rel) && (a["script"]["note"] = "outside the student's course folder: the link does not read it")
    else
        a["script"] = nothing
    end
    e = errinfo(ctx.last_error)
    a["last_run"] = e === nothing ? "no error" :
                    ctx.reach.level < 2 ? "an error (its details are not given at this reach)" :
                    Dict{String,Any}("line" => e.line, "error" => scrub(e.simple, ctx))
    isempty(ctx.worker) || (a["julia_session"] = ctx.worker)
    sel = get(ctx.focus, "selection", nothing)
    if sel isa AbstractDict && a["script"] !== nothing
        f, t = get(sel, "from", 0), get(sel, "to", 0)
        a["selection"] = f == t ? "line $f" : "lines $f to $t"
    end
    ctx.closed && (a["message"] = "The activity is closed in the dashboard: say a short goodbye and end the session.")
    return a
end

function read_script(ctx::Ctx, args)
    rel = String(something(get(args, "path", nothing), ""))
    if isempty(rel)
        isempty(ctx.script) && return failure("read_script", ctx, "No script is open in the dashboard. Name one with `path`, or ask the student to open it.")
        p = resolve(ctx.root, ctx.script)
        isempty(p) && return failure("read_script", ctx, "The open script is outside the student's course folder, so the link does not read it.")
        r = ctx.reach
    else
        p = resolve(ctx.root, rel)
        isempty(p) && return failure("read_script", ctx, "Refused: \"$(scrub(rel, ctx))\" is outside the student's course folder. The link reads only scripts in it.")
        (endswith(lowercase(p), ".jl") && isfile(p)) || return failure("read_script", ctx, "No script (.jl) \"$(scrub(rel, ctx))\" in the student's course folder.")
        isopen = !isempty(ctx.script) && pathkey(p) == pathkey(resolve(ctx.root, ctx.script))
        r = isopen ? ctx.reach : lower(ctx.reach, ctx.reach_for(p))
    end
    r.level < NEEDS["read_script"] && return refusal("read_script", ctx, r)
    isfile(p) || return failure("read_script", ctx, "The open script is not saved in the course folder yet.")
    src = read(p, String)
    lines = split(src, '\n')
    a = base_answer("read_script", ctx, r)
    a["path"] = relpath_shown(ctx, p)
    a["title"] = script_title(p)
    a["lines"] = length(lines)
    a["text"] = capped(numbered(lines, 1, length(lines)))
    return a
end

function lecture_block(ctx::Ctx, args)
    r = ctx.reach
    r.level < NEEDS["lecture_block"] && return refusal("lecture_block", ctx, r)
    id = strip(string(something(get(args, "lecture", nothing), "")))
    occursin(r"^\d+\.\d+$", id) || return failure("lecture_block", ctx, "A lecture id is two numbers with a dot, such as \"1.3\".")
    nraw = get(args, "block", nothing)
    n = nraw isa Integer ? Int(nraw) : nraw isa AbstractFloat && isinteger(nraw) ? Int(nraw) :
        tryparse(Int, strip(string(something(nraw, ""))))
    n === nothing && return failure("lecture_block", ctx, "A block is its number, as the lecture page shows it (Code block 5 is 5).")
    isempty(ctx.lecture_root) && return failure("lecture_block", ctx, "The dashboard has no lectures folder.")
    L = Lectures.lec(ctx.lecture_root, id)
    L === nothing && return failure("lecture_block", ctx, "No lecture $id in the course.")
    sp = Lectures.script_path(ctx.lecture_root, L)
    isfile(sp) || return failure("lecture_block", ctx, "Lecture $id has no code.")
    # The student script's own blocks, unsplit: the whole of "Code block n" as the script has it.
    bs = Lectures.parse_script(ctx.lecture_root, sp)
    i = findfirst(b -> b.n == n && b.kind in (:code, :display), bs)
    if i === nothing
        have = sort(unique([b.n for b in bs if b.n > 0]))
        return failure("lecture_block", ctx, "Lecture $id has no code block $n" *
                       (isempty(have) ? "." : "; its code blocks are numbered $(first(have)) to $(last(have))."))
    end
    b = bs[i]
    a = base_answer("lecture_block", ctx)
    a["lecture"] = id
    a["lecture_title"] = L.short
    a["block"] = n
    a["title"] = b.title
    a["cell"] = b.cell
    b.sec > 0 && (a["section"] = "Sec. $(b.sec). $(b.sectitle)")
    b.kind === :display && (a["note"] = "shown in the lecture only; the student script does not run it")
    a["text"] = capped(b.code)
    return a
end

function explain_error(ctx::Ctx, args)
    r = ctx.reach
    r.level < NEEDS["explain_error"] && return refusal("explain_error", ctx, r)
    e = errinfo(ctx.last_error)
    a = base_answer("explain_error", ctx)
    if e === nothing
        a["status"] = "no error"
        a["message"] = "The open script's last run had no error."
        return a
    end
    a["line"] = e.line
    a["error"] = scrub(e.simple, ctx)
    isempty(e.julia) || (a["julia"] = scrub(e.julia, ctx))
    p = isempty(ctx.script) ? "" : resolve(ctx.root, ctx.script)
    if !isempty(p) && isfile(p) && e.line > 0
        lines = split(read(p, String), '\n')
        a["path"] = relpath_shown(ctx, p)
        a["around"] = numbered(lines, e.line - 3, e.line + 3; mark = e.line)
    end
    return a
end

register_tool!("where_am_i",
    "Where the student is in the ISE 453 course dashboard: the open lecture or work item, the open " *
    "script (its path under the student's course folder, and its title), its last run's error if any, " *
    "and the AI reach in force (0 to 5) with the reason and what the assistant may do there. Call it " *
    "first. Every other answer carries the reach too.",
    obj(Dict{String,Any}()), where_am_i; needs = 0)
register_tool!("read_script",
    "The text of the script open in the dashboard, its lines numbered; or, with `path`, another " *
    "script (.jl) under the student's course folder, by its path there as where_am_i gives it. " *
    "Refused where the AI reach is below 2 (explain only), and for any path outside the folder.",
    obj(Dict{String,Any}("path" => Dict("type" => "string",
        "description" => "A script's path under the student's course folder; leave it out for the open script."))),
    read_script; needs = 2)
register_tool!("lecture_block",
    "One code block of a lecture, as the lecture's student script has it: its title, the cell and " *
    "section it sits in, and its code, by lecture id (\"1.3\") and block number (Code block 5 is 5). " *
    "Refused where the AI reach is below 2.",
    obj(Dict{String,Any}(
        "lecture" => Dict("type" => "string", "description" => "The lecture's id, such as \"1.3\"."),
        "block" => Dict("type" => "integer", "description" => "The code block's number, as the lecture page shows it.")),
        ["lecture", "block"]),
    lecture_block; needs = 2)
register_tool!("explain_error",
    "The open script's last error, in the dashboard's plain words and in Julia's, with the lines " *
    "around it numbered. Explain it to the student; where the reach is below 4, do not write the " *
    "fix, nor state the value or expression the line is missing. Refused where the AI reach is below 2.",
    obj(Dict{String,Any}()), explain_error; needs = 2)

# The answer as Claude reads it: Claude Code passes a result's text to the model, so the text
# carries everything (structuredContent holds the same, for a client that reads it).
function render(a::Dict)
    io = IOBuffer()
    r = a["reach"]
    haskey(a, "message") && println(io, a["message"])
    for k in ("place", "script", "path", "title", "lecture", "lecture_title", "block", "cell", "section",
              "line", "error", "julia", "julia_session", "last_run", "selection", "from_lecture", "review",
              "file", "sections", "step", "note", "lines", "panel", "cursor", "waited", "change")
        haskey(a, k) || continue
        v = a[k]
        v === nothing && (println(io, k, ": none"); continue)
        v isa AbstractDict ? println(io, k, ": ", join(("$kk: $vv" for (kk, vv) in sort(collect(v); by = first) if vv !== nothing), "; ")) :
        v isa AbstractVector ? println(io, k, ": ", isempty(v) ? "none yet" : join(string.(v), "; ")) :
                               println(io, k, ": ", v)
    end
    println(io, "AI reach in force: $(r["level"]) ($(r["name"])): $(r["why"]). The assistant may: $(r["may"]).")
    println(io, "Activity: $(a["activity"]).")
    haskey(a, "around") && print(io, "\nThe lines around it:\n", a["around"], "\n")
    haskey(a, "text") && print(io, "\n", a["text"], "\n")
    # A registered tool's own text parts, each under its heading: [heading, text] pairs.
    for (head, body) in get(a, "parts", Any[])
        print(io, "\n", head, ":\n", body, "\n")
    end
    # The AI panel's guidance for the place (panel_wait), a field of its own in structuredContent.
    haskey(a, "guidance") && print(io, "\nGuidance for this place (from the dashboard):\n", a["guidance"], "\n")
    return String(take!(io))
end

function call_tool(name, args, ctx::Ctx)
    f = get(CALLS, name, nothing)
    f === nothing && return Dict{String,Any}("content" => [Dict("type" => "text", "text" => "No tool $name in the ISE 453 dashboard.")],
                                             "isError" => true)
    for g in ON_CALL
        try g(name, ctx) catch end
    end
    a = try
        ctx.closed && !(name in CLOSED_OK) ? closed_answer(name, ctx) :
        ctx.reach.level < NEEDS[name] ? refusal(name, ctx, ctx.reach) : f(ctx, args)
    catch e
        failure(name, ctx, "The dashboard could not answer: " * scrub(sprint(showerror, e), ctx))
    end
    # An answer may carry pictures (see_figures): as MCP image items after the text, never inside
    # structuredContent (the text would then repeat a megabyte of base64).
    imgs = pop!(a, "images", nothing)
    content = Any[Dict("type" => "text", "text" => render(a))]
    imgs === nothing || for im in imgs
        # A plain string is a PNG; a Dict carries its own "data" and "mimeType" (a photo may be a JPEG).
        im isa AbstractDict ? push!(content, Dict("type" => "image", "data" => String(im["data"]),
                                                  "mimeType" => String(get(im, "mimeType", "image/png")))) :
                              push!(content, Dict("type" => "image", "data" => String(im), "mimeType" => "image/png"))
    end
    return Dict{String,Any}("content" => content, "structuredContent" => a, "isError" => a["status"] == "error")
end

rpc_error(id, code, msg) = Dict{String,Any}("jsonrpc" => "2.0", "id" => id, "error" => Dict("code" => code, "message" => msg))

"""
    handle(req::AbstractDict, ctx; wait_max = 0) -> Dict

One JSON-RPC message from the relay, answered: a response Dict, or an empty Dict for a
notification (nothing to send back; an on_notice! handler sees it). `ctx` is a Ctx, or a function
of no arguments returning one (called only for a tool call or a course method). `wait_max` is the
longest wait the caller's configuration allows (the relay's X-ISE453-Wait header), 0 if it names
none.
"""
function handle(req::AbstractDict, ctx; wait_max::Integer = 0)::Dict{String,Any}
    method = string(something(get(req, "method", nothing), ""))
    if !haskey(req, "id")                                    # a notification
        p = get(req, "params", nothing)
        for f in get(NOTICES, method, Function[])
            try f(p isa AbstractDict ? p : Dict{String,Any}()) catch end
        end
        return Dict{String,Any}()
    end
    id = req["id"]
    params = something(get(req, "params", nothing), Dict{String,Any}())
    params isa AbstractDict || return rpc_error(id, -32602, "params must be an object")
    getctx() = (c = ctx isa Function ? ctx() : ctx; c.wait_max = Int(wait_max); c.request_id = id; c)
    result = if method == "initialize"
        Dict{String,Any}("protocolVersion" => string(get(params, "protocolVersion", "2025-06-18")),
                         "capabilities" => Dict("tools" => Dict("listChanged" => false)),
                         "serverInfo" => Dict("name" => "ise453", "version" => "0.1.0"))
    elseif method == "ping"
        Dict{String,Any}()
    elseif method == "tools/list"
        Dict{String,Any}("tools" => TOOLS)
    elseif method == "tools/call"
        name = string(something(get(params, "name", nothing), ""))
        args = something(get(params, "arguments", nothing), Dict{String,Any}())
        args isa AbstractDict || return rpc_error(id, -32602, "arguments must be an object")
        call_tool(name, args, getctx())
    elseif haskey(METHODS, method)
        try
            METHODS[method](getctx(), params)
        catch e
            return rpc_error(id, -32603, "The dashboard could not answer: " * sprint(showerror, e))
        end
    else
        return rpc_error(id, -32601, "No method $method")
    end
    return Dict{String,Any}("jsonrpc" => "2.0", "id" => id, "result" => result)
end

# ---------- where the dashboard is: advertised outside every repository ----------
"""
    Advert(port, token, file)

What advertise wrote: the dashboard's port, the link's own token (64 hex digits from the
system's random source), and the file.
"""
struct Advert
    port::Int
    token::String
    file::String
end

link_dir() = get(ENV, "ISE453_LINK_DIR", joinpath(homedir(), ".ise453"))
new_token() = bytes2hex(rand(RandomDevice(), UInt8, 32))

"""
    advertise(port; dir = link_dir(), token = new_token(), cleanup = true) -> Advert

Write dashboard.json (port, token) in the user's own folder (~/.ise453 on Windows and macOS;
ISE453_LINK_DIR overrides it), outside every repository, and tools.json (the tool list, for the
relay to serve while the dashboard is closed). With `cleanup`, withdraw it when Julia exits.
"""
function advertise(port::Integer; dir::AbstractString = link_dir(), token::AbstractString = new_token(), cleanup::Bool = true)
    mkpath(dir)
    f = joinpath(dir, "dashboard.json")
    tmp = f * ".tmp$(getpid())"
    write(tmp, JSON3.write(Dict("protocol" => PROTOCOL, "port" => port, "token" => token, "path" => "/link",
                                "pid" => getpid(), "started" => Dates.format(now(), "yyyy-mm-ddTHH:MM:SS"))))
    Sys.isunix() && chmod(tmp, 0o600)
    for k in 1:20                           # a relay reading it at that instant can hold it briefly
        try
            mv(tmp, f; force = true)
            break
        catch
            k == 20 && rethrow()
            sleep(0.05)
        end
    end
    write(joinpath(dir, "tools.json"), JSON3.write(Dict("tools" => TOOLS)))
    adv = Advert(port, String(token), f)
    cleanup && atexit(() -> withdraw(adv))
    return adv
end

"Remove dashboard.json if it is still this dashboard's (never another's); true if removed."
function withdraw(adv::Advert)
    try
        isfile(adv.file) || return false
        d = JSON3.read(read(adv.file, String))
        String(get(d, :token, "")) == adv.token || return false
        rm(adv.file)
        return true
    catch
        return false
    end
end

# Compared in time independent of where the strings first differ.
function secure_eq(a::AbstractString, b::AbstractString)
    x, y = codeunits(a), codeunits(b)
    length(x) == length(y) || return false
    d = 0x00
    for i in eachindex(x, y)
        d |= x[i] ⊻ y[i]
    end
    return d == 0x00
end

"""
    http_reply(adv, body, auth, host, ctx; origin = "", wait = "") -> (status, body)

The whole of the server's /link route: the request must come to 127.0.0.1 (or localhost) on the
dashboard's port, carry no Origin (a browser page always sends one; the relay never does) and
the link's token as "Authorization: Bearer <token>". 202 with no body answers a notification.
`wait` is the relay's X-ISE453-Wait header: the seconds its configuration lets a call wait.
"""
function http_reply(adv::Advert, body::AbstractString, auth::AbstractString, host::AbstractString, ctx;
                    origin::AbstractString = "", wait::AbstractString = "")
    isempty(origin) || return (403, "")
    host in ("127.0.0.1:$(adv.port)", "localhost:$(adv.port)") || return (403, "")
    secure_eq(auth, "Bearer " * adv.token) || return (401, "")
    req = try
        JSON3.read(body, Dict{String,Any})
    catch
        return (200, JSON3.write(rpc_error(nothing, -32700, "The message is not a JSON object.")))
    end
    w = something(tryparse(Int, strip(wait)), 0)
    out = handle(req, ctx; wait_max = clamp(w, 0, MAX_WAIT))
    isempty(out) && return (202, "")
    return (200, JSON3.write(out))
end

# ---------- "Open Claude Code" (deep dive Sec. 10: the button comes first) ----------
# The tool launches the student's own `claude` from the PATH and types nothing into it, never
# logs the terminal, and sets no key or token in its environment.
function find_claude()
    p = Sys.which("claude")
    p === nothing || return (path = p, onpath = true)
    # A dashboard started from Finder or a shortcut may not see the shell's PATH: the usual places.
    h = homedir()
    places = Sys.iswindows() ? [joinpath(h, ".local", "bin", "claude.exe"), joinpath(get(ENV, "APPDATA", ""), "npm", "claude.cmd")] :
             [joinpath(h, ".local", "bin", "claude"), joinpath(h, ".claude", "local", "claude"),
              "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
    for q in places
        isfile(q) && return (path = q, onpath = false)
    end
    return (path = "", onpath = false)
end

const NO_CLAUDE = "Claude Code is not installed, or `claude` is not on the PATH. Install Claude Code " *
                  "(the course's setup page says how), then close and reopen the dashboard so it sees it."

applescript(s) = "\"" * replace(s, "\\" => "\\\\", "\"" => "\\\"") * "\""
shellquote(s) = "'" * replace(s, "'" => "'\\''") * "'"

"""
    open_claude(folder; dry_run = false, os = :auto, claude = nothing, prompt = "") -> (ok, message, command)

Open a terminal running `claude` in `folder`: on Windows a new console through `cmd /c start`
(Windows Terminal where it is the default terminal), on macOS Terminal through osascript. With
`dry_run`, return the command without running it. `claude` overrides where Claude Code is found
("" means not found); `os` (:windows, :mac) overrides the system, for a dry run. `prompt`, if
given, is Claude Code's first prompt (`claude "<prompt>"`, an interactive session that starts
with it): the panel's `/ise453:panel`. It is one of the dashboard's own constants, never text
from the page: only letters, digits, spaces and `/:._-` pass.
"""
function open_claude(folder::AbstractString; dry_run::Bool = false, os::Symbol = :auto, claude = nothing,
                     prompt::AbstractString = "")
    os = os === :auto ? (Sys.iswindows() ? :windows : Sys.isapple() ? :mac : :other) : os
    dir = trimsep(normpath(abspath(folder)))
    isdir(dir) || return (ok = false, message = "No folder $(folder) to open Claude Code in.", command = String[])
    occursin(r"^[A-Za-z0-9 /:._-]*$", prompt) || return (ok = false, message = "Not a prompt Open Claude Code starts with.", command = String[])
    c = claude === nothing ? find_claude() : (path = String(claude), onpath = String(claude) == "claude")
    isempty(c.path) && return (ok = false, message = NO_CLAUDE, command = String[])
    exe = c.onpath ? "claude" : c.path
    cmdv = if os === :windows
        # start's first quoted argument is the window's title; /D its folder; cmd /k keeps the
        # window open after Claude Code ends, so its last words stay readable.
        q = occursin(' ', exe) ? "\"$exe\"" : exe
        v = ["cmd", "/c", "start", "\"ISE 453 Claude Code\"", "/D", "\"$dir\"", "cmd", "/k"]
        if isempty(prompt)
            push!(v, q)
        elseif startswith(q, '"')
            # cmd /k drops the first and the last quote of a line that starts with one: one more pair.
            push!(v, "\"" * q * " \"" * prompt * "\"\"")
        else
            append!(v, [q, "\"$prompt\""])
        end
        v
    elseif os === :mac
        script = "cd " * shellquote(dir) * " && " * (c.onpath ? "claude" : shellquote(exe)) *
                 (isempty(prompt) ? "" : " " * shellquote(prompt))
        ["osascript", "-e", "tell application \"Terminal\" to do script " * applescript(script),
                      "-e", "tell application \"Terminal\" to activate"]
    else
        return (ok = false, message = "Open Claude Code works on Windows and macOS; on this system, open a terminal in $dir and type claude.",
                command = String[])
    end
    msg = "Claude Code opened in a new terminal window, in $(basename(dir)). Approve the course's link there if asked."
    dry_run && return (ok = true, message = msg, command = cmdv)
    try
        # Verbatim: the arguments carry their own quotes, as cmd and start read them. Not hidden:
        # a hidden cmd could hide the console start opens.
        cmd = os === :windows ? Cmd(Cmd(cmdv); windows_verbatim = true) : Cmd(cmdv)
        run(cmd; wait = false)            # as Server.open_in_browser runs its `start`
    catch e
        return (ok = false, message = "Could not open a terminal: " * sprint(showerror, e), command = cmdv)
    end
    return (ok = true, message = msg, command = cmdv)
end

end # module
