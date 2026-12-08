#=
PanelScripts: a script's AI reach, used through the AI panel (docs/panel.md, "Scripts"). Included
after Panel.jl. The reach is the dashboard's, as the link decides it (LinkUI.jl's link_reach):

  0  off: panel_wait answers "closed" (Panel.jl)
  2  explain: the read tools as built (read_script, selected_code, explain_error, lecture_block,
     find_in_lectures)
  4  propose_edit: a change shown in the panel with Accept and Reject; the page applies it into
     the editor and saves it, so the page stays the file's one writer, and asks first when the
     editor holds edits not yet saved
  5  run_script too (the run in the script's own Julia session), and direct edits

For Claude Code, the plugin's PreToolUse hook asks the dashboard (the course method
"ise453/file_reach") before Claude Code's own Edit, Write, MultiEdit or NotebookEdit touches a
file, so a course file below reach 5 stays the student's outside the link too. "ise453/panel" tells
the plugin's Stop hook whether the panel still has the assistant in its loop.
=#

slashed(t) = replace(String(t), "\r\n" => "\n")

# A script the tool names (or the one in front), with the reach that applies to it: the lower of
# its own and the reach in force, as read_script decides. (path, rel, reach) or an answer Dict.
function panel_script(ctx::Link.Ctx, tool, rel)
    if isempty(rel)
        isempty(ctx.script) && return Link.failure(tool, ctx, "No script is open in the dashboard. Name one with `path`, or ask the student to open it.")
        p = Link.resolve(ctx.root, ctx.script)
        isempty(p) && return Link.failure(tool, ctx, "The open script is outside the student's course folder.")
        r = ctx.reach
    else
        p = Link.resolve(ctx.root, rel)
        isempty(p) && return Link.failure(tool, ctx, "Refused: \"$(Link.scrub(rel, ctx))\" is outside the student's course folder.")
        isopen = !isempty(ctx.script) && Link.pathkey(p) == Link.pathkey(Link.resolve(ctx.root, ctx.script))
        r = isopen ? ctx.reach : Link.lower(ctx.reach, ctx.reach_for(p))
    end
    (endswith(lowercase(p), ".jl") && isfile(p)) || return Link.failure(tool, ctx, "No script (.jl) \"$(Link.scrub(isempty(rel) ? p : rel, ctx))\" saved in the student's course folder.")
    r.level < Link.NEEDS[tool] && return Link.refusal(tool, ctx, r)
    return (path = p, rel = Link.relpath_shown(ctx, p), reach = r)
end

# Text copied from read_script keeps its line numbers ("   6 | x = 1"): taken off when every line has one.
function unnumbered(s)
    ls = split(s, '\n')
    pat = r"^[ >]\s*\d+ \| ?"
    all(l -> isempty(l) || occursin(pat, l), ls) && any(l -> occursin(pat, l), ls) || return s
    return join([replace(l, pat => ""; count = 1) for l in ls], "\n")
end

function pt_propose(ctx::Link.Ctx, args)
    s = panel_script(ctx, "propose_edit", lstr(get(args, "path", "")))
    s isa Dict && return s
    old = unnumbered(slashed(lstr(get(args, "old_text", ""))))
    new = unnumbered(slashed(lstr(get(args, "new_text", ""))))
    why = strip(lstr(get(args, "why", "")))
    isempty(why) && return Link.failure("propose_edit", ctx, "Give why: one line on what the change does, for the student to read before choosing.")
    old == new && return Link.failure("propose_edit", ctx, "The new text is the old text: nothing would change.")
    src = slashed(read(s.path, String))
    if isempty(old)
        line = count(==('\n'), src) + 1
    else
        hits = findall(old, src)
        isempty(hits) && return Link.failure("propose_edit", ctx, "old_text is not in $(s.rel) as saved. Read it again with read_script and copy the lines exactly, without their numbers.")
        length(hits) > 1 && return Link.failure("propose_edit", ctx, "old_text occurs $(length(hits)) times in $(s.rel): include a line or two around it so it occurs once.")
        line = count(==('\n'), src[1:prevind(src, first(hits[1]))]) + 1
    end
    p = PANEL[]
    id = (p.nprop += 1)
    prop = Dict{String,Any}("id" => id, "rel" => s.rel, "old" => old, "new" => new, "why" => String(why), "line" => line,
                            "state" => "pending")
    p.proposals[id] = prop
    panel_post!("proposal", String(why); who = "assistant", data = prop)
    a = Link.base_answer("propose_edit", ctx, s.reach)
    a["path"] = s.rel
    a["change"] = "change $id, at line $line"
    a["message"] = "Proposed as change $id: the panel shows it with Accept and Reject" * (p.open ? "" : " (the panel is closed now: the student sees it when it opens)") *
                   ". Ask the student what the change will do before choosing, with panel_say; the choice comes back through panel_wait. " *
                   "Do not edit the file yourself."
    return a
end
Link.register_tool!("propose_edit",
    "Propose a change to a script, shown to the student in the dashboard's AI panel with Accept and Reject; the dashboard " *
    "applies it if the student accepts, and panel_wait returns the choice. `old_text` is the exact text to replace (copied " *
    "from read_script without the line numbers; it must occur once; empty adds `new_text` at the end), `new_text` its " *
    "replacement, `why` one line for the student. `path` names the script (leave it out for the open one). Refused where " *
    "the AI reach is below 4 (propose changes).",
    Link.obj(Dict{String,Any}(
        "old_text" => Dict("type" => "string", "description" => "The exact lines to replace, as the script has them; empty to add at the end."),
        "new_text" => Dict("type" => "string", "description" => "What replaces them."),
        "why" => Dict("type" => "string", "description" => "One line on what the change does."),
        "path" => Dict("type" => "string", "description" => "A script's path under the student's course folder; leave it out for the open script.")),
        ["old_text", "new_text", "why"]),
    pt_propose; needs = 4)

# The page's half of a proposal: the student's choice, after the page applied it (or not).
route!("/api/panel/decide", (t, req, body) -> begin
    id = something(intarg(body === nothing ? nothing : get(body, :id, nothing)), 0)
    p = PANEL[]
    prop = get(p.proposals, id, nothing)
    prop === nothing && return (ok = false, reason = "No change $id.")
    prop["state"] == "pending" || return (ok = false, reason = "Change $id was $(prop["state"]) already.")
    d = lstr(get(body, :decision, ""))
    d in ("accepted", "rejected") || return (ok = false, reason = "A choice is accepted or rejected.")
    prop["state"] = d
    note = strip(lstr(get(body, :note, "")))
    text = d == "accepted" ?
        "The student accepted change $id to $(prop["rel"]) (line $(prop["line"])); the dashboard applied it and saved the script." :
        "The student rejected change $id to $(prop["rel"]) (line $(prop["line"])); the script is as it was."
    isempty(note) || (text *= " The student's words: " * note)
    n = panel_post!("decision", text; data = Dict{String,Any}("id" => id, "decision" => d, "rel" => prop["rel"]))
    return (ok = true, n = n)
end)

# ---------- reach 5: run_script ----------
const PANEL_CELL = r"^##(?!#)\s?(.*)$"
function panel_cells(src)
    ls = split(src, '\n')
    heads = [(k, strip(String(m[1]))) for (k, m) in ((k, match(PANEL_CELL, l)) for (k, l) in enumerate(ls)) if m !== nothing]
    return [(title = h[2], first = h[1], last = i < length(heads) ? heads[i+1][1] - 1 : length(ls)) for (i, h) in enumerate(heads)]
end

function pt_run(ctx::Link.Ctx, args)
    s = panel_script(ctx, "run_script", lstr(get(args, "path", "")))
    s isa Dict && return s
    t = LINK_TOOL[]
    t === nothing && return Link.failure("run_script", ctx, "The dashboard has no Julia session to run it in.")
    src = read(s.path, String)
    cell = get(args, "cell", nothing)
    first, last, what = 0, 0, "the whole file, from a fresh start"
    if cell !== nothing && !isempty(strip(lstr(cell)))
        cs = panel_cells(src)
        k = intarg(cell)
        i = k !== nothing ? (1 <= k <= length(cs) ? k : nothing) :
            findfirst(c -> occursin(lowercase(strip(lstr(cell))), lowercase(c.title)), cs)
        i === nothing && return Link.failure("run_script", ctx, "No cell \"$(lstr(cell))\" in $(s.rel). Its cells: " *
                                             (isempty(cs) ? "none (no ## lines)" : join(["$j. $(c.title)" for (j, c) in enumerate(cs)], "; ")) * ".")
        first, last = cs[i].first, cs[i].last
        what = "cell $i, \"$(cs[i].title)\" (lines $first to $last), in the session as it stands"
    end
    ss = session!(t, s.path)
    r = ask(ss, (:run, src, s.path, first, last, first == 0, named(ss, src, "blocks")))
    res = r.result
    e = Link.errinfo(get(res, :error, nothing))
    steps = get(res, :steps, Any[])
    outs = get(res, :outputs, Any[])
    secs = get(res, :seconds, nothing)
    a = Link.base_answer("run_script", ctx, s.reach)
    a["path"] = s.rel
    a["note"] = "ran " * what * (secs === nothing ? "" : ", $(secs) s") * " in the script's own Julia session in the dashboard"
    parts = Any[]
    out = strip(r.out)
    isempty(out) || push!(parts, ["What it printed", Link.capped(Link.scrub(out, ctx))])
    if !isempty(steps)
        shown = steps[max(1, length(steps) - 59):end]
        push!(parts, ["Each line's value (line: value)" * (length(steps) > 60 ? ", the last 60" : ""),
                      join(["line $(st.line): $(Link.scrub(string(st.short), ctx))" for st in shown], "\n")])
    end
    if e !== nothing
        a["line"] = e.line
        a["error"] = Link.scrub(e.simple, ctx)
        isempty(e.julia) || (a["julia"] = Link.scrub(e.julia, ctx))
    end
    nt = count(o -> get(o, :kind, "") == "table", outs)
    nf = count(o -> get(o, :kind, "") == "plot", outs)
    (nt + nf) > 0 && push!(parts, ["Tables and figures", "$nt table(s) and $nf figure(s); the student sees them on running the script in the dashboard."])
    a["parts"] = parts
    panel_post!("ran", "Ran $(s.rel) ($what): " * (e === nothing ? "no error" : "an error at line $(e.line)") *
                (secs === nothing ? "." : ", $(secs) s."); who = "assistant",
                data = Dict{String,Any}("rel" => s.rel, "error" => e === nothing ? nothing : e.line, "first" => first, "last" => last))
    return a
end
Link.register_tool!("run_script",
    "Run a script in its own Julia session in the dashboard (the session the student's dashboard uses) and return what " *
    "it printed, each line's value and any error: the whole file from a fresh start, or with `cell` (its number or " *
    "title) one cell in the session as it stands. Runs the file as saved. The run shows in the AI panel. Refused where " *
    "the AI reach is below 5 (full).",
    Link.obj(Dict{String,Any}(
        "path" => Dict("type" => "string", "description" => "A script's path under the student's course folder; leave it out for the open script."),
        "cell" => Dict("type" => "string", "description" => "Optional: one cell, by its number or a word of its title."))),
    pt_run; needs = 5)

# ---------- for the plugin's hooks: a file's reach, and the panel's state ----------
"""
    panel_file_reach(ctx, path) -> Reach

The reach that governs writing a file of the student's course folder: a script's own (its
header, else the server's default for its folder); any other file takes the highest reach of the
scripts beside it (an agent question's draft beside its reach-5 script), else its folder's default.
"""
function panel_file_reach(ctx::Link.Ctx, p::AbstractString)
    endswith(lowercase(p), ".jl") && return ctx.reach_for(p)
    dir = dirname(p)
    js = isdir(dir) ? [joinpath(dir, f) for f in readdir(dir) if endswith(lowercase(f), ".jl") && isfile(joinpath(dir, f))] : String[]
    isempty(js) && return ctx.reach_for(joinpath(dir, "_.jl"))      # no script there: the folder's default
    rs = [ctx.reach_for(j) for j in js]
    return rs[argmax([r.level for r in rs])]
end

Link.register_method!("ise453/file_reach", (ctx, params) -> begin
    path = lstr(get(params, "path", ""))
    p = isempty(path) ? "" : Link.resolve(ctx.root, path)
    isempty(p) && return Dict{String,Any}("course_file" => false, "may_edit" => true,
                                          "why" => "not a file of the student's course folder: the dashboard does not decide it")
    r = panel_file_reach(ctx, p)
    rel = Link.relpath_shown(ctx, p)
    may = r.level >= 5
    return Dict{String,Any}("course_file" => true, "path" => rel, "level" => r.level, "name" => Link.reach_name(r),
                            "why" => r.why, "may_edit" => may,
                            "message" => may ? "" :
        "The ISE 453 dashboard keeps $rel at AI reach $(r.level) ($(Link.reach_name(r))): $(r.why). Editing it needs reach 5. " *
        (r.level == 4 ? "Propose the change with the dashboard's propose_edit tool instead, for the student to accept or reject." :
                        "Do not change it another way; tell the student why."))
end)

Link.register_method!("ise453/panel", (ctx, params) -> begin
    p = PANEL[]
    st, words = panel_status(ctx)
    # "open" for the Stop hook: open to the assistant here (not off, nor closed by the place's feature).
    return Dict{String,Any}("open" => p.open && st != "off", "state" => st, "words" => words, "ended" => p.ended,
                            "waiting" => !isempty(p.waits), "reach" => ctx.reach.level,
                            "since_return" => p.last_return > 0 ? round(Int, time() - p.last_return) : -1,
                            "since_call" => p.last_call > 0 ? round(Int, time() - p.last_call) : -1)
end)
