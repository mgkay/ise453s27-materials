#=
Panel: the dashboard's one AI panel, the server's half (docs/panel.md; the spec, docs/panel-spec.md).
Included at the end of module Server, after LinkUI.jl, so the server's names and the link's are in
scope.

The student types in the panel and the assistant answers there. The assistant is the student's
own, started by the student (Open Claude Code, or any assistant that speaks MCP through the course
plugin's relay); the dashboard never runs one. It talks through three tools any MCP client can
call, registered with Link.register_tool!:

  panel_wait(after, seconds)  the entries after cursor `after` (kept, never removed), with the
                              place, the reach in force and the place's guidance; waits up to the
                              bound the caller allows (Link.wait_bound), then answers "waiting";
                              "closed" when the panel is closed, the activity closed, or the panel
                              quiet past the idle limit (an hour; panel_idle_why); where AI is off,
                              it goes on waiting
  panel_say(text)             the assistant's message in the panel (Markdown; the page sanitizes it)
  panel_end(reason)           the assistant leaves the loop; the panel says so

For features (the review is the first): panel_guidance!(kind, fn) supplies a place's guidance,
panel_closed!(kind, fn) closes the talk at a place while the panel stays open, panel_post!(kind,
text; who, data) puts an entry in the panel (the page's T453.panel.on(kind) sees it),
panel_talk(kind, id) and panel_turns(kind, id) read the latest talk at a place back, and
panel_open! and panel_close! do what the page's open and close do. The page's routes
are /api/panel/state, open, close, send and decide. The script tools (propose_edit, run_script)
and the reach the plugin's PreToolUse hook asks are in PanelScripts.jl.

The server runs one thread and HTTP.jl serves each connection in a task of its own, so a waiting
panel_wait sleeps in short steps and every other request goes on meanwhile.
=#

# ---------- the panel's state ----------
Base.@kwdef mutable struct PanelState
    open::Bool = false
    entries::Vector{Dict{String,Any}} = Dict{String,Any}[]   # every entry, in order, numbered by "n"
    seq::Int = 0
    waits::Dict{Int,String} = Dict{Int,String}()              # each panel_wait under way => its request id
    nwait::Int = 0
    cancelled::Set{String} = Set{String}()                    # request ids the client cancelled while waiting
    last_call::Float64 = 0.0                                  # any link tool call (the assistant at work)
    last_return::Float64 = 0.0                                # a panel_wait's return
    last_status::String = ""                                  # and what it answered
    last_entry::Float64 = 0.0                                 # the newest entry, any who (the idle limit)
    ended::Bool = false                                       # panel_end, until the next panel_wait
    end_reason::String = ""
    proposals::Dict{Int,Dict{String,Any}} = Dict{Int,Dict{String,Any}}()
    nprop::Int = 0
    calls::Vector{Dict{String,Any}} = Dict{String,Any}[]      # the last 500 calls and returns, timed (the live check reads them)
end
const PANEL = Ref(PanelState())
panel_reset!() = (PANEL[] = PanelState(); nothing)
push!(SCENARIO_RESET, (t, run) -> panel_reset!())          # each use-case workflow starts with a fresh panel

const PANEL_MAX_TEXT = 20_000
const PANEL_WORKING_S = 600      # the assistant counts as at work this long after its last call
const PANEL_LINE = "Call the ise453 panel_wait tool with after = 0, and follow what it returns."

# An idle panel lets its assistant go (activities-e8's report of 12/09: a panel left open at a
# page with AI off kept one waiting about 20 hours, a new assistant turn every 25 minutes). After
# this many minutes with no entry in the panel, from the student, the assistant or the dashboard,
# panel_wait answers "closed" and the assistant leaves; the panel itself stays open and takes the
# student's next entry, and the student starts an assistant again from it. PROTO_PANEL_IDLE_MIN
# sets the limit; 0 turns it off.
panel_idle_min() = something(tryparse(Float64, get(ENV, "PROTO_PANEL_IDLE_MIN", "60")), 60.0)
function panel_idle_why(p = PANEL[])
    lim = panel_idle_min()
    (lim > 0 && p.last_entry > 0 && time() - p.last_entry >= 60 * lim) || return ""
    return "the panel has been quiet for $(round(Int, lim)) minutes"
end

pnow() = Dates.format(now(), "HH:MM:SS")

# The conversation of a script, kept beside it (his ruling of 12/12, card 8): at each Submit, the
# panel's entries written while that script was open and not yet in the file are appended to
# <stem>-ai.md, one line each. The panel keeps its entries only in memory; this file is what a
# restart does not lose, and what Submit sends. It holds what the panel saw: at level 5, Claude
# Code's own terminal talk and its direct edits never pass through the dashboard.
const AI_WRITTEN = Dict{String,Int}()
push!(SCENARIO_RESET, (t, run) -> empty!(AI_WRITTEN))
function write_ai!(t, s)
    p = PANEL[]
    rel = slash(relp(t, s.path))
    last = get(AI_WRITTEN, s.path, 0)
    last > p.seq && (last = 0)
    here(e) = (er = slash(string(get(e, "rel", ""))); !isempty(er) && (er == rel || endswith(er, "/" * rel) || endswith(rel, "/" * er)))
    mine = [e for e in p.entries if e["n"] > last && e["kind"] != "session" && here(e)]
    isempty(mine) && return 0
    fresh = !isfile(ai_file(s))
    open(ai_file(s), "a") do io
        fresh && println(io, "# AI conversation for ", basename(s.path), "\n\nWhat the dashboard's AI panel saw: the talk, the proposals, the decisions and the runs.\n")
        for e in mine
            who = e["who"] == "student" ? "Student" : e["who"] == "assistant" ? "Assistant" : "Dashboard"
            txt = replace(strip(String(e["text"])), r"\s*\r?\n\s*" => " ")
            println(io, "- ", e["at"], " ", who, " (", e["kind"], "): ", txt)
        end
    end
    AI_WRITTEN[s.path] = p.entries[end]["n"]
    return length(mine)
end
function panel_log!(ev::Dict{String,Any})
    c = PANEL[].calls
    ev["t"] = time()
    push!(c, ev)
    length(c) > 500 && deleteat!(c, 1:length(c)-500)
    return nothing
end

"""
    panel_post!(kind, text; who = "dashboard", data = nothing) -> n

An entry in the panel, numbered n: `who` is "student", "assistant" or "dashboard" (the page and
features); `kind` names it ("text" what the student typed, "say", "end", "open", "close",
"proposal", "decision", "ran", "session" (a new assistant's first wait), or a feature's own, such
as the review's "record"). The page shows it and calls the handlers its T453.panel.on(kind)
registered. Every entry not the assistant's own, but for "session", reaches the assistant through
panel_wait.
"""
function panel_post!(kind::AbstractString, text::AbstractString; who::AbstractString = "dashboard", data = nothing)
    who in ("student", "assistant", "dashboard") || error("an entry's who is student, assistant or dashboard: $who")
    p = PANEL[]
    p.seq += 1
    e = Dict{String,Any}("n" => p.seq, "who" => String(who), "kind" => String(kind), "text" => String(text), "at" => pnow())
    data === nothing || (e["data"] = data)
    # The place it was written at, by its title: the panel draws a line where the place changes
    # and folds the talk at earlier places (round 3, card 2). An opening names its own place.
    pl = data isa AbstractDict && get(data, "place", nothing) isa AbstractDict ? data["place"] : LINK_FOCUS[].place
    e["where"] = String(get(pl, "title", ""))
    e["rel"] = slash(LINK_FOCUS[].rel)          # the script open when it was written (the conversation file, card 8)
    push!(p.entries, e)
    p.last_entry = time()
    return p.seq
end

"""
    panel_guidance!(kind, fn; ctx = false)

The guidance panel_wait gives where the student's place is of `kind` (the place the page reports:
"review", "work", "lecture", "class", "activity", "other"; "" for any place without its own).
`fn(root, place::Dict) -> String` (or `nothing`, for the default: the scripts' guidance by
reach), `root` the student's course folder; with `ctx = true`, `fn(ctx::Link.Ctx, place)`.
Registering a kind again replaces it. The review's conduct lives with the review:
panel_guidance!("review", rv_panel_guidance).
"""
panel_guidance!(kind::AbstractString, fn::Function; ctx::Bool = false) = (PANEL_GUIDANCE[String(kind)] = (fn, ctx); nothing)
const PANEL_GUIDANCE = Dict{String,Tuple{Function,Bool}}()

"""
    panel_closed!(kind, fn; ctx = false)

A place's own "closed": `fn(root, place::Dict) -> String` (why, in a few words) or `nothing` (or
"") while the talk there is open; with `ctx = true`, `fn(ctx::Link.Ctx, place)`. Where it gives
a reason, panel_wait answers "closed" with it (the assistant says goodbye and calls panel_end),
the panel shows it as off and takes no entry, and the Stop hook lets Claude Code stop, while the
panel itself may stay open. The review closes its talk after its record:
panel_closed!("review", (ctx, place) -> rv_link_closed(ctx) ? "the review's talk is over" : nothing; ctx = true).
"""
panel_closed!(kind::AbstractString, fn::Function; ctx::Bool = false) = (PANEL_CLOSED[String(kind)] = (fn, ctx); nothing)
const PANEL_CLOSED = Dict{String,Tuple{Function,Bool}}()

# A feature's hook for the place in `c`, or `nothing` when none is registered or it fails.
function panel_hook(reg, c::Link.Ctx; fallback = true)
    kind = String(get(c.place, "kind", ""))
    h = get(reg, kind, fallback ? get(reg, "", nothing) : nothing)
    h === nothing && return nothing
    fn, usectx = h
    try
        return fn(usectx ? c : c.root, c.place)
    catch e
        println("Panel hook for \"$kind\": ", sprint(showerror, e))
        return nothing
    end
end

# The feature's reason the talk at this place is closed, or "".
function panel_feature_closed(c::Link.Ctx)
    r = panel_hook(PANEL_CLOSED, c; fallback = false)
    return r === nothing ? "" : strip(string(r))
end

"""
    panel_talk(kind, id = nothing) -> Vector{Dict}

The entries of the latest talk at a place: from the first "open" entry for that place (`kind`,
and `id` when given, as `open({place})` named it) after the previous talk's end, up to the next
"end" (the assistant left), "close" (the student closed the panel) or opening at another place.
Each entry: "n", "who" ("student", "assistant", "dashboard"), "kind", "text", "at", and "data"
when it has some. Empty when the panel was never opened there. The review's Done reads it when no
record came.
"""
function panel_talk(kind::AbstractString, id = nothing)
    es = PANEL[].entries
    here(e) = (pl = get(something(get(e, "data", nothing), Dict{String,Any}()), "place", nothing);
               pl isa AbstractDict && string(get(pl, "kind", "")) == kind && (id === nothing || string(get(pl, "id", "")) == string(id)))
    j = findlast(e -> e["kind"] == "open" && here(e), es)
    j === nothing && return Dict{String,Any}[]
    lo, hi = j, length(es)
    for i in j-1:-1:1
        k = es[i]["kind"]
        (k in ("end", "close") || (k == "open" && !here(es[i]))) && break
        k == "open" && (lo = i)
    end
    for i in j+1:length(es)
        k = es[i]["kind"]
        (k in ("end", "close") || (k == "open" && !here(es[i]))) && (hi = i - 1; break)
    end
    return [deepcopy(e) for e in es[lo:hi]]
end

"""
    panel_turns(kind, id = nothing) -> (assistant = n, student = m)

The latest talk's count at a place (panel_talk): the assistant's messages (panel_say) and the
student's. The review's log takes `assistant` as its `turns`.
"""
function panel_turns(kind::AbstractString, id = nothing)
    es = panel_talk(kind, id)
    return (assistant = count(e -> e["kind"] == "say" && e["who"] == "assistant", es),
            student = count(e -> e["kind"] == "text" && e["who"] == "student", es))
end

"The panel opened, at a place and for a reason (both optional): an entry the assistant reads first."
function panel_open!(place = nothing, reason::AbstractString = "")
    p = PANEL[]
    pl = place isa AbstractDict ? Dict{String,Any}(String(k) => lstr(v) for (k, v) in place if v !== nothing) :
         copy(LINK_FOCUS[].place)
    was = p.open
    p.open = true
    (was && isempty(reason)) && return 0
    title = String(get(pl, "title", ""))
    text = "The student opened the AI panel" * (isempty(title) ? "" : " at " * title) * "." * (isempty(reason) ? "" : " " * reason)
    return panel_post!("open", text; data = Dict{String,Any}("place" => pl, "reason" => String(reason)))
end

"The panel closed: every wait answers \"closed\" and the assistant leaves the loop."
function panel_close!(reason::AbstractString = "")
    p = PANEL[]
    p.open || return 0
    p.open = false
    return panel_post!("close", "The student closed the AI panel." * (isempty(reason) ? "" : " " * reason))
end

# What panel_wait hands the assistant: every entry after `after` that is not its own. After 0, the
# conversation starts at the panel's last opening or the last assistant's leaving, whichever is
# later, so a new assistant does not answer an old conversation.
function panel_start()
    es = PANEL[].entries
    k = findlast(e -> e["kind"] in ("open", "end"), es)
    k === nothing && return 0
    return es[k]["kind"] == "open" ? es[k]["n"] - 1 : es[k]["n"]
end
function panel_since(after::Integer)
    a = after <= 0 ? panel_start() : after
    return [e for e in PANEL[].entries if e["n"] > a && e["who"] != "assistant" && e["kind"] != "session"]
end

# Why the panel is closed to the assistant, or "". `feature = false` leaves out the place's own
# hook (a waiting panel_wait asks it once a second, not at every step). `passing = true` (the
# wait) does not count AI off as closed: the assistant pauses there and waits, and the next entry
# from a place with AI reaches it with that place's rules (his ruling of 12/08, round 3, card 1,
# A). Leaving bought nothing, since the student's terminal stays open either way, and it left a
# second terminal and a goodbye behind. A page with no script open is AI off too. The panel takes
# no entry where AI is off all the same, and the link reads nothing there. A closed activity and a
# feature's own end of the talk (the review's) still close it.
function panel_closed_why(c::Link.Ctx; feature::Bool = true, passing::Bool = false)
    c.closed && return "the activity is closed in the dashboard"
    PANEL[].open || return "the student has closed the dashboard's AI panel (or not opened it)"
    c.reach.level == 0 && !passing && return "AI is off where the student is: " * c.reach.why
    return feature ? panel_feature_closed(c) : ""
end

const PANEL_REACH_GUIDANCE = (
    "AI reach 0 (off): nothing through the dashboard.",
    "AI reach 1 (hand-off only): use only what the student writes in the panel; read nothing through the dashboard " *
    "and write no code for the student's script.",
    "AI reach 2 (explain only): read what the student asks about with read_script, selected_code, explain_error, " *
    "lecture_block and find_in_lectures; explain the concept and point at the lecture blocks and the lines, by number, " *
    "where it is worked. Never state or confirm a value, a result or the missing expression of a homework line the " *
    "student has not solved: not in code, not in words, not as a yes or no to the student's guess (\"is it 20?\", " *
    "\"is it TH * CT?\"). Answer a guess with the concept and where to check it (which lecture block, which line to " *
    "run), and let the student's own run decide. Write no code for the student's script, propose no change and run " *
    "nothing: the student writes every line.",
    "AI reach 3 (talk it over, gated): as at reach 2, and hand_work for a study guide's first slip once its answer is " *
    "released: name the first step where the student's work parts from the answer, and do not redo the work. Give a " *
    "value only after the student's own entry for it is saved.",
    "AI reach 4 (proposes changes): read as at reach 2, and propose a change to the script with propose_edit: the exact " *
    "lines to replace, copied from read_script without their numbers, their replacement, and one line on why. Before " *
    "the student chooses, ask what the change will do. The student accepts or rejects it in the panel, and the choice " *
    "comes back through panel_wait. The student writes a prediction before Accept works; it comes back with the choice. " *
    "see_figures shows the figures of the student's latest run, as pictures: look before proposing a change to a plot. " *
    "Never edit the file directly, and run nothing.",
    "AI reach 5 (full): read, edit and run freely. Prefer propose_edit for a change the student should see before it " *
    "lands; run_script runs the script (the whole file from a fresh start, or one cell) in its own Julia session in " *
    "the dashboard and shows the run in the panel, and see_figures shows the figures of the latest run as pictures. Editing the file directly is allowed here; the dashboard shows the " *
    "changed file.")

function panel_guidance(c::Link.Ctx)
    pl = c.place
    g = panel_hook(PANEL_GUIDANCE, c)
    title = String(get(pl, "title", ""))
    head = "The student is at " * (isempty(title) ? "a page of the dashboard" : title) *
           (isempty(c.script) ? "" : ", with the script " * Link.relpath_shown(c, c.script) * " in front") * "."
    body = g === nothing || isempty(strip(string(g))) ? PANEL_REACH_GUIDANCE[c.reach.level+1] : string(g)
    return head * " " * body * " Answer in the panel with panel_say, in short Markdown; the student does not see the terminal. " *
           "What you may do here is \"AI: $(Link.reach_name(c.reach))\" on the dashboard's AI line: say it in those words " *
           "when it matters, never as \"reach $(c.reach.level)\"."
end

intarg(x) = x isa Integer ? Int(x) : x isa AbstractFloat && isinteger(x) ? Int(x) : x isa AbstractString ? tryparse(Int, strip(x)) : nothing

function panel_entry_line(e)
    "#$(e["n"]) $(e["who"]), $(e["at"]): " * e["text"]
end

function pt_wait(ctx::Link.Ctx, args)
    p = PANEL[]
    after = intarg(get(args, "after", nothing))
    after === nothing && return Link.failure("panel_wait", ctx, "Give after: 0 on the first call, then the cursor the last panel_wait gave.")
    secs = Link.wait_bound(ctx, get(args, "seconds", nothing))
    # A new assistant's first wait marks a new session in the panel (his live test of 12/08: with
    # the old talk above and nothing between, what was new was not clear). The page draws it as a
    # dashed line and folds the sessions before it; the assistant is not handed it (panel_since).
    # Not on a closed panel: that wait answers "closed" at once, and no session follows.
    (after <= 0 && p.open && !panel_connected(p)) &&
        panel_post!("session", "A new session: the assistant started listening.")
    p.ended = false
    id = (p.nwait += 1)
    rid = ctx.request_id === nothing ? "" : string(ctx.request_id)
    p.waits[id] = rid
    t0 = time()
    c, checked = ctx, t0
    fwhy = panel_feature_closed(c)                            # the place's own hook: once a second
    status, why, es, idle = "waiting", "", Dict{String,Any}[], false
    panel_log!(Dict{String,Any}("event" => "wait", "after" => after, "bound" => secs))
    try
        while true
            why = panel_closed_why(c; feature = false, passing = true)
            isempty(why) && (why = fwhy)
            isempty(why) && (why = panel_idle_why(p); idle = !isempty(why))
            isempty(why) || (status = "closed"; break)
            # Where AI is off the assistant pauses: nothing reaches it there, not even the
            # dashboard's notes (an opening, a run); they come with the next place with AI.
            es = c.reach.level == 0 ? Dict{String,Any}[] : panel_since(after)
            isempty(es) || (status = "message"; break)
            if !isempty(rid) && rid in p.cancelled
                delete!(p.cancelled, rid)
                status = "cancelled"
                break
            end
            time() - t0 >= secs && break
            sleep(0.2)
            if c.again !== nothing && time() - checked >= 1.0     # the student may have moved on, or closed the panel
                c = try
                    c.again()
                catch
                    c
                end
                fwhy = panel_feature_closed(c)
                checked = time()
            end
        end
    finally
        delete!(p.waits, id)
        p.last_return = time()
        p.last_status = status
    end
    # An entry may come within the second after the student moved (from a page with no script to
    # its question): its guidance is the place's where the student is now.
    if status == "message" && c.again !== nothing
        c = try
            c.again()
        catch
            c
        end
    end
    waited = round(Int, time() - t0)
    panel_log!(Dict{String,Any}("event" => "return", "status" => status, "waited" => waited, "entries" => length(es)))
    cursor = status == "closed" || status == "cancelled" ? max(after, 0) : p.seq
    a = Link.base_answer("panel_wait", c, c.reach)
    a["status"] = status
    a["place"] = isempty(c.place) ? nothing : copy(c.place)
    a["cursor"] = cursor
    a["waited"] = "$waited s (this call may wait up to $secs s)"
    a["entries"] = es
    # The guidance comes with what the assistant answers: a "waiting" answer stays short, since
    # every one of them stays in the assistant's context (the live check of 12/07: Claude Code
    # gives the model structuredContent as JSON, so a field there is not repeated in the text).
    a["guidance"] = status == "message" ? panel_guidance(c) : ""
    a["message"] = status == "message" ?
        "The student wrote in the dashboard's AI panel (entries below). Answer with panel_say (the student reads only the panel), within the guidance below; then call panel_wait with after = $cursor." :
                   status == "waiting" ?
        "No new entry in the panel; the last guidance stands. Call panel_wait again with after = $cursor (leave out seconds), and write nothing in between." :
                   status == "closed" && idle ?
        "Closed: $why. Do not wait again, and write nothing in the panel (the student is away): call panel_end with " *
        "reason \"the panel was quiet\" and stop. The panel then says the assistant has left, and the student starts one again there." :
                   status == "closed" ?
        "Closed: $why. Do not wait again. If a goodbye fits, say it in one line with panel_say; then call panel_end and stop." :
        "This wait was cancelled by the client. To go on listening, call panel_wait with after = $cursor."
    parts = Any[]
    isempty(es) || push!(parts, ["The panel's new entries (after $(after <= 0 ? "the start of this conversation" : "cursor $after"))",
                                 Link.capped(join(panel_entry_line.(es), "\n"))])
    isempty(parts) || (a["parts"] = parts)
    isempty(a["guidance"]) && delete!(a, "guidance")
    return a
end

function pt_say(ctx::Link.Ctx, args)
    text = strip(lstr(get(args, "text", "")))
    isempty(text) && return Link.failure("panel_say", ctx, "Give text: the message to show the student in the panel.")
    length(text) > PANEL_MAX_TEXT && (text = first(text, PANEL_MAX_TEXT) * "\n\n(cut at $PANEL_MAX_TEXT characters)")
    n = panel_post!("say", Link.scrub(text, ctx); who = "assistant")
    panel_log!(Dict{String,Any}("event" => "say", "n" => n))
    a = Link.base_answer("panel_say", ctx)
    a["message"] = PANEL[].open ? "Shown in the panel as entry $n. Keep the cursor the last panel_wait gave, and wait with it." :
                                  "Kept as entry $n, but the panel is closed: the student may not see it."
    return a
end

function pt_end(ctx::Link.Ctx, args)
    p = PANEL[]
    reason = strip(lstr(get(args, "reason", "")))
    panel_post!("end", isempty(reason) ? "The assistant left the panel." : "The assistant left the panel: " * reason; who = "assistant")
    p.ended, p.end_reason = true, String(reason)
    panel_log!(Dict{String,Any}("event" => "end"))
    a = Link.base_answer("panel_end", ctx)
    a["message"] = "The panel now says that the assistant has left. Stop here; the student starts an assistant again from the dashboard when needed."
    return a
end

Link.register_tool!("panel_wait",
    "Wait for what the student types in the ISE 453 dashboard's AI panel, and return it with the student's place, the AI " *
    "reach in force there and the dashboard's guidance for that place. `after` is a cursor: 0 on the first call, then " *
    "the cursor the last panel_wait returned (entries are kept, so one delivered to a call that was cut off comes again). " *
    "Leave out `seconds`: the dashboard waits as long as this assistant's configuration allows, then answers " *
    "\"waiting\" (call again with the same cursor). Where AI is off it goes on waiting: the panel takes no entry there, and " *
    "the next one comes from a place with AI, with that place's guidance. Answers \"closed\" when the panel or the " *
    "activity is closed, or the panel has been quiet a long while: then do what it says, call panel_end and stop.",
    Link.obj(Dict{String,Any}(
        "after" => Dict("type" => "integer", "description" => "The cursor: 0 on the first call, then the one the last panel_wait returned."),
        "seconds" => Dict("type" => "integer", "description" => "Optional: wait at most this long. Leave it out.")), ["after"]),
    pt_wait; needs = 0, closed_ok = true)
Link.register_tool!("panel_say",
    "Show a message to the student in the ISE 453 dashboard's AI panel, where the student reads every reply (the student " *
    "does not see the terminal). Markdown: short paragraphs, lists, `code`, \$...\$ for math.",
    Link.obj(Dict{String,Any}("text" => Dict("type" => "string", "description" => "The message, in Markdown.")), ["text"]),
    pt_say; needs = 0, closed_ok = true)
Link.register_tool!("panel_end",
    "Leave the dashboard's AI panel: it then tells the student the assistant has left. Call it after panel_wait answers " *
    "\"closed\", or when the student says goodbye.",
    Link.obj(Dict{String,Any}("reason" => Dict("type" => "string", "description" => "Optional: why, in a few words."))),
    pt_end; needs = 0, closed_ok = true)

# A client's cancellation of a call (Esc in Claude Code; a configured timeout; the relay when its
# client goes) ends that call's wait. Only an id now waiting is kept: ids repeat across sessions.
Link.on_notice!("notifications/cancelled", params -> begin
    rid = string(something(get(params, "requestId", nothing), ""))
    p = PANEL[]
    (!isempty(rid) && rid in values(p.waits)) && push!(p.cancelled, rid)
end)
Link.on_call!((name, ctx) -> begin
    PANEL[].last_call = time()
    panel_log!(Dict{String,Any}("event" => "call", "tool" => String(name)))
end)

# ---------- what the panel shows: the assistant's status ----------
# An assistant is connected: waiting now, back within 30 s of its last wait, or working on an
# entry. Open Claude Code starts no second one then (round 3, card 6: two answered at once, 12/08).
function panel_connected(p = PANEL[])
    isempty(p.waits) || return true
    p.ended && return false
    p.last_status == "waiting" && time() - p.last_return < 30 && return true
    p.last_status in ("closed", "cancelled") && return false
    return p.last_return > 0 && time() - p.last_call < PANEL_WORKING_S
end

"(state, words): none, waiting, working, ended, off."
function panel_status(c::Link.Ctx)
    p = PANEL[]
    c.closed && return ("off", "The activity is closed: no assistant here")
    # Where AI is off the assistant pauses (round 3, card 1): say that it is still there.
    paused = panel_connected(p) ? " (the assistant is waiting)" : ""
    c.reach == Link.NOTHING_OPEN && return ("off", "No script open: open one to write about it" * paused)
    c.reach.level == 0 && return ("off", "AI is off here: " * c.reach.why * paused)
    fc = panel_feature_closed(c)
    isempty(fc) || return ("off", uppercasefirst(fc))
    isempty(p.waits) || return ("waiting", "The assistant is listening")
    p.ended && return ("ended", "The assistant left the panel" * (isempty(p.end_reason) ? "" : ": " * p.end_reason))
    p.last_status == "waiting" && time() - p.last_return < 30 && return ("waiting", "The assistant is listening")
    p.last_status in ("closed", "cancelled") && return ("none", "No assistant connected (the last one left the panel)")
    p.last_return > 0 && time() - p.last_call < PANEL_WORKING_S && return ("working", "The assistant is working…")
    return ("none", "No assistant connected")
end

# Whether Claude Code is installed (checked at most once a minute: a PATH search).
const PANEL_CLAUDE = Ref((at = 0.0, found = false))
function panel_claude_found()
    !isempty(SCENARIOS) && return true
    time() - PANEL_CLAUDE[].at < 60 && return PANEL_CLAUDE[].found
    f = !isempty(Link.find_claude().path)
    PANEL_CLAUDE[] = (at = time(), found = f)
    return f
end

function panel_state(t::Tool, after::Integer; calls = false)
    p = PANEL[]
    c = link_ctx(t)
    st, words = panel_status(c)
    out = Dict{String,Any}("ok" => true, "open" => p.open, "status" => st, "words" => words,
                           "place" => c.place, "reach" => Link.reach_dict(c.reach),
                           "entries" => [e for e in p.entries if e["n"] > after], "cursor" => p.seq,
                           "proposals" => Dict(string(k) => v["state"] for (k, v) in p.proposals),
                           "claude" => panel_claude_found(), "line" => PANEL_LINE, "connected" => panel_connected(p))
    calls && (out["calls"] = p.calls)
    return out
end

route!("/api/panel/state", (t, req, body) ->
    panel_state(t, something(intarg(body === nothing ? 0 : get(body, :after, 0)), 0);
                calls = body !== nothing && get(body, :calls, false) === true))
route!("/api/panel/open", (t, req, body) -> begin
    pl = body === nothing ? nothing : get(body, :place, nothing)
    n = panel_open!(pl isa AbstractDict ? pl : nothing, body === nothing ? "" : lstr(get(body, :reason, "")))
    return (ok = true, n = n)
end)
route!("/api/panel/close", (t, req, body) -> (ok = true, n = panel_close!(body === nothing ? "" : lstr(get(body, :reason, "")))))
route!("/api/panel/send", (t, req, body) -> begin
    text = strip(lstr(body === nothing ? "" : get(body, :text, "")))
    isempty(text) && return (ok = false, reason = "Nothing to send.")
    who = lstr(get(body, :who, "student"))
    who in ("student", "dashboard") || return (ok = false, reason = "The page speaks for the student or the dashboard only.")
    PANEL[].open || return (ok = false, reason = "The panel is closed.")
    c = link_ctx(t)
    why = panel_closed_why(c)
    isempty(why) || return (ok = false, reason = "Not sent: " * why * ".")
    length(text) > PANEL_MAX_TEXT && return (ok = false, reason = "Too long: at most $PANEL_MAX_TEXT characters.")
    d = get(body, :data, nothing)
    kind = lstr(get(body, :kind, "text"))
    (occursin(r"^[a-z][a-z_]*$", kind) && (who == "dashboard" || kind == "text")) || return (ok = false, reason = "Not an entry the page sends.")
    n = panel_post!(kind, text; who = who, data = d === nothing ? nothing : JSON3.read(JSON3.write(d), Dict{String,Any}))
    return (ok = true, n = n)
end)
