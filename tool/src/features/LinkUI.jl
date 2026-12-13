#=
LinkUI: the link to the student's Claude Code, wired into the dashboard (round 15, Q6; link/README.md
lists the routes). Included at the end of module Server, so the server's own names are in scope.

- What the page reports (POST /api/link/focus): the script in front, the place (a lecture, a class
  day, an assignment, an activity, the review), whether the activity is closed, the lines selected.
  link_ctx(t) builds the Link.Ctx a tool call reads from it and from the server's own state (the
  session's last error, its Julia), and the reach in force, decided here, never by Claude.
- Open Claude Code (POST /api/link/open-claude): a terminal running `claude` in the student's
  course folder. In scenario mode a dry run: the command, and no window.
- Tools of the dashboard's own, registered through Link.register_tool!: selected_code,
  find_in_lectures, hand_work, review_state.
- Scenario mode only (POST /api/link/scenario-call): the use-case scripts stand in for Claude Code.
  The server reads the advertisement written to the scenario's own link folder, as the relay
  reads ~/.ise453/dashboard.json, and posts the message to its own /link with that token, so the
  call goes through the same checks the relay's does. A page cannot post to /link itself: every
  browser request carries an Origin, which /link refuses.
=#

# ---------- what the page reports ----------
Base.@kwdef mutable struct LinkFocus
    rel::String = ""                                    # the script in front, by its path in the course folder; "" when a page is shown
    place::Dict{String,Any} = Dict{String,Any}()        # "kind", "id", "title"
    closed::Bool = false                                # the activity is closed: every tool but where_am_i says goodbye
    selection::Union{Nothing,Dict{String,Any}} = nothing   # "from", "to": the lines selected (1-based)
    draft::Union{Nothing,Dict{String,Any}} = nothing       # the client project's request as typed: "proj", "text", "reviewing" (B3)
end
const LINK_FOCUS = Ref(LinkFocus())

# The project's reach, for its scripts and, with no script in front, for its page (the client's requests, B3).
const LINK_PROJECT_REACH = Link.Reach(5, "a project: full reach all term; the in-class authentication checks the content")

# The reach of a script whose header sets none: the dashboard's own rules, which the page's AI line
# repeated before (a lecture's script and a homework script 2 in phase A, a project 5).
function link_default(t::Tool, path)
    isempty(path) && return Link.NO_SETTING
    rel = relp(t, path)
    (isother(rel) || startswith(rel, "..")) && return Link.NO_SETTING
    ir = item_rel(t, rel)       # the path as the items folder's own, whichever layout (nothing when not under it)
    ir !== nothing && occursin(r"^proj[^/]*/", ir) && return LINK_PROJECT_REACH
    startswith(rel, "lectures/") && return Link.Reach(2, "a lecture's script in phase A: explain, never edit")
    ir !== nothing && occursin(r"^hw\d+/", ir) && return Link.Reach(2, "a homework script in phase A: explain, never edit")
    return Link.NO_SETTING
end
const LINK_REVIEW_REACH = Link.Reach(3, "the review: talk it over in its panel, gated: a value only after the student's own prediction is saved")
const LINK_LECTURE_REACH = Link.Reach(2, "the course's lectures in phase A: explain, never edit")

# ---------- a course script's reach comes from the course's own copy ----------
# The student's working copy of a course script is the student's to edit (or an assistant's, at
# reach 5 elsewhere), so its header never sets its reach (the TA's trial: "#! ai: 5" in HW 1 Q1's
# copy moved it from 2 to 5). The course's own copy decides, the one the student cannot edit,
# matched by the script's path: an in-class activity's work file, course mode, is its script in
# handouts/released/<activity id>/ (ica_course_copy); a work item's work/<item>/<item>-<q>.jl is <item>/<q>.jl in
# handouts/, materials/ or the sample's release stand-in (course_script); a lecture's copy
# lectures/<stem>.student.jl is the lecture's student script; any other script, the same path under
# handouts/ or materials/ beside the student root, or in the sample's originals (the in-class
# activity). "" when the script is the student's own.
function link_course_copy(t::Tool, path)
    rel = relp(t, path)
    (isempty(rel) || isother(rel) || startswith(rel, "..")) && return ""
    c = ica_course_copy_of(t, joinpath(t.root, split(rel, '/')...))
    isempty(c) || return c
    ir = item_rel(t, rel)
    m = ir === nothing ? nothing : match(r"^([a-z0-9]+)/\1-([a-z0-9]+)\.jl$", ir)
    m === nothing || return course_script(t, String(m[1]), String(m[2]))
    m = match(r"^lectures/([^/]+?)(\.student)?\.jl$", rel)
    if m !== nothing
        root = lecture_root()
        isempty(root) && return ""
        L = try findfirst(x -> x.stem == m[1], Lectures.registry(root).lectures) catch; nothing end
        L === nothing && return ""
        p = Lectures.script_path(root, Lectures.registry(root).lectures[L])
        return isfile(p) ? p : ""
    end
    up = dirname(rstrip(normpath(t.root), ['\\', '/']))
    fixture = normpath(joinpath(dirname(ASSETS), "activities", "originals"))
    for p in (joinpath(up, "handouts", rel), joinpath(up, "materials", rel), joinpath(fixture, rel))
        normpath(p) == normpath(path) && continue
        isfile(p) && return p
    end
    return ""
end

# Whether the answer a script waits for is released, for Link.reach_of: a study guide's, beside
# the script (Link.answer_released), or an in-class activity's, the day after its class, by the
# rule the page's Answer tab follows (Posted.jl, posted_activity_of: the activity's own script, its
# answer released). Only the dashboard's own state decides: nothing the student writes.
function link_released(t::Tool, path, h)
    Link.answer_released(path, h) && return true
    isdefined(@__MODULE__, :posted_activity_of) || return false
    a = try posted_activity_of(t.root, path) catch; nothing end
    return a !== nothing && a.answer !== nothing && a.answer.released
end

# A script's reach. A course script: its course copy's header decides (with the folder's default
# where that header sets none, and the release beside the student's copy, or the in-class
# activity's answer released). The student's own script: the folder's default, which its own
# header may lower but never raise, nor may a course script its header names (#! item: and
# #! question: or #! pid:) be outdone by a copy elsewhere.
function link_script_reach(t::Tool, path)
    isempty(path) && return Link.NO_SETTING
    def = link_default(t, path)
    src = link_course_copy(t, path)
    if !isempty(src)
        h = Link.header(read(src, String))
        return Link.reach_of(h; released = link_released(t, path, h), default = def)
    end
    isfile(path) || return def
    h = Link.header(read(path, String))
    r = Link.lower(def, Link.reach_of(h; released = link_released(t, path, h), default = def))
    item, q = String(get(h, "item", "")), String(get(h, "question", get(h, "pid", "")))
    if occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", q)
        c = course_script(t, item, q)
        if !isempty(c)
            ch = Link.header(read(c, String))
            r = Link.lower(r, Link.reach_of(ch; released = link_released(t, path, ch), default = def))
        end
    end
    return r
end

# The review's place counts only for the review's own page (no script in front) while that review
# is open (released, before its due time): a page that reports "review" over a script, or for a
# review not open, is read as what it is (the TA's trial: "review" gave reach 3 to any script).
function link_review_open(place)
    isdefined(@__MODULE__, :rv_status) || return false
    id = String(get(place, "id", ""))
    occursin(r"^\d+\.\d+$", id) || return false
    try
        c = rv_course()
        m = rv_meeting(c, id)
        return m !== nothing && rv_status(c, m).status == "open"
    catch
        return false
    end
end

# The reach in force: the review's panel 3 (its own page, while it is open); a page with no script
# in front, a lecture or a class day 2 (the course's lectures, which are posted; a review not open
# reads as its class day) and anything else 0 (Link.NOTHING_OPEN, which a waiting panel_wait outlasts);
# else the script's own (link_script_reach).
function link_reach(t::Tool, script, place)
    kind = String(get(place, "kind", ""))
    kind == "review" && isempty(script) && return link_review_open(place) ? LINK_REVIEW_REACH : LINK_LECTURE_REACH
    kind == "project" && isempty(script) && occursin(r"^proj\d+$", String(get(place, "id", ""))) && return LINK_PROJECT_REACH
    isempty(script) && return kind in ("lecture", "class") ? LINK_LECTURE_REACH : Link.NOTHING_OPEN
    return link_script_reach(t, script)
end

function link_worker_words(s)
    s === nothing && return "not started"
    pr = s.progress
    pr !== nothing && return pr.line > 0 ? "running line $(pr.line)" : "running"
    return s.worker !== nothing && process_running(s.worker.proc) ? "ready" : "not started"
end

const LINK_TOOL = Ref{Any}(nothing)      # the Tool the last call came through (the panel's script tools run in its sessions)

"The Link.Ctx of a tool call: what the page last reported, and the server's own state."
function link_ctx(t::Tool)
    LINK_TOOL[] = t
    f = LINK_FOCUS[]
    script = isempty(f.rel) ? "" : inside(t, f.rel)
    (isempty(script) || !isfile(script)) && (script = "")
    s = isempty(script) ? nothing : get(t.sessions, script, nothing)
    focus = Dict{String,Any}()
    f.selection === nothing || (focus["selection"] = copy(f.selection))
    f.draft === nothing || (focus["draft"] = copy(f.draft))
    return Link.Ctx(root = t.root, script = script, place = copy(f.place), reach = link_reach(t, script, f.place),
                    last_error = s === nothing ? nothing : s.lasterr, closed = f.closed, lecture_root = lecture_root(),
                    worker = link_worker_words(s), reach_for = p -> link_script_reach(t, p),
                    focus = focus, again = () -> link_ctx(t))
end

lstr(x) = x === nothing ? "" : string(x)
function link_read_focus(body)
    body === nothing && return LinkFocus()
    pl = get(body, :place, nothing)
    place = pl isa AbstractDict ? Dict{String,Any}(String(k) => lstr(v) for (k, v) in pl if v !== nothing) : Dict{String,Any}()
    sel = get(body, :sel, nothing)
    selection = nothing
    if sel isa AbstractDict && get(sel, :from, nothing) isa Integer
        a = Int(sel[:from])
        b = get(sel, :to, nothing) isa Integer ? Int(sel[:to]) : a
        a >= 1 && (selection = Dict{String,Any}("from" => min(a, b), "to" => max(a, b)))
    end
    # The client project's request as typed in the box (B3), only from the project's place; capped.
    dr = get(body, :draft, nothing)
    draft = dr isa AbstractDict && get(place, "kind", "") == "project" ?
        Dict{String,Any}("proj" => lstr(get(dr, :proj, "")), "text" => first(lstr(get(dr, :text, "")), 20_000),
                         "reviewing" => get(dr, :reviewing, false) === true) : nothing
    return LinkFocus(rel = lstr(get(body, :rel, "")), place = place, closed = get(body, :closed, false) === true,
                     selection = selection, draft = draft)
end

route!("/api/link/focus", (t, req, body) -> begin
    LINK_FOCUS[] = link_read_focus(body)
    c = link_ctx(t)
    return (ok = true, reach = Link.reach_dict(c.reach), linked = LINK[] !== nothing)
end)

# ---------- Open Claude Code ----------
# The student's course folder: ISE453/ when the root is its work/ repository (the buildout's
# contract 1: the course's CLAUDE.md and settings live there), else the root itself.
function link_claude_folder(t::Tool)
    r = rstrip(normpath(t.root), ['\\', '/'])
    up = dirname(r)
    return lowercase(basename(r)) == "work" && lowercase(basename(up)) == "ise453" ? up : r
end

# {panel: true} starts Claude Code in the AI panel's loop (its first prompt the plugin's panel
# skill, docs/panel.md): the page opens the panel first, so the loop finds it open.
const LINK_PANEL_PROMPT = "/ise453:panel"
route!("/api/link/open-claude", (t, req, body) -> begin
    dir = link_claude_folder(t)
    dry = !isempty(SCENARIOS)                 # the use-case scripts open no window
    panel = body !== nothing && get(body, :panel, false) === true
    # One assistant at a time in the panel (round 3, card 6): a second would answer the same entries.
    panel && isdefined(@__MODULE__, :panel_connected) && panel_connected() &&
        return (ok = false, message = "An assistant is already listening in the AI panel: write to it there.", folder = basename(dir), command = nothing)
    r = Link.open_claude(dir; dry_run = dry, claude = dry ? "claude" : nothing, prompt = panel ? LINK_PANEL_PROMPT : "")
    msg = dry && r.ok ? r.message * " (The use-case scripts open no window; the command: " * join(r.command, " ") * ")" : r.message
    return (ok = r.ok, message = msg, folder = basename(dir), command = dry ? join(r.command, " ") : nothing)
end)

course_field!(:link, t -> (on = LINK[] !== nothing, folder = basename(link_claude_folder(t))))

# ---------- scenario mode: a stand-in for Claude Code ----------
if !isempty(SCENARIOS)
    route!("/api/link/scenario-call", (t, req, body) -> begin
        f = joinpath(SCENARIOS, "link", "dashboard.json")
        isfile(f) || return (ok = false, status = 0, reason = "No advertisement in the scenario's link folder.")
        d = JSON3.read(read(f, String))
        method = lstr(get(body, :method, "tools/call"))
        # A course method (the plugin's hooks ask one) or a notification carries its own params.
        params = something(get(body, :params, nothing), Dict{String,Any}())
        method == "tools/call" && (params = Dict{String,Any}("name" => lstr(get(body, :name, "")),
                                                              "arguments" => something(get(body, :arguments, nothing), Dict{String,Any}())))
        msg = Dict{String,Any}("jsonrpc" => "2.0", "method" => method, "params" => params)
        startswith(method, "notifications/") || (msg["id"] = something(get(body, :id, nothing), 1))
        tok = get(body, :badtoken, false) === true ? Link.new_token() : String(d.token)
        hs = ["Authorization" => "Bearer " * tok, "Content-Type" => "application/json"]
        get(body, :wait, nothing) isa Integer && push!(hs, "X-ISE453-Wait" => string(body.wait))   # as the course plugin's relay sends it
        r = HTTP.post("http://127.0.0.1:$(d.port)$(get(d, :path, "/link"))", hs, JSON3.write(msg);
                      status_exception = false, readtimeout = 120)
        out = String(r.body)
        return (ok = r.status == 200, status = r.status, answer = isempty(out) ? nothing : JSON3.read(out))
    end)
    # The staff side sets a work item's AI reach (a phase that allows proposed changes, say): the
    # course's own copy of <item>/<q>.jl, with an "#! ai:" line, committed to the run's handouts
    # repository and pulled into the handouts/ beside the course folder, where the dashboard reads
    # a course script's reach (link_course_copy). The student's working copy is not touched.
    route!("/api/link/scenario-course", (t, req, body) -> begin
        item, q, ai = lstr(get(body, :item, "")), lstr(get(body, :q, "")), lstr(get(body, :ai, ""))
        (occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", q) && occursin(r"^[0-5]$", ai)) ||
            return (ok = false, reason = "An item, a question and a reach 0 to 5.")
        src = release_file(item, "$q.jl")
        h = joinpath(dirname(t.root), "handouts")
        (!isempty(src) && Git.is_repo(h)) || return (ok = false, reason = "No such question, or no handouts repository in this run.")
        lines = split(read(src, String), '\n')
        k = something(findfirst(l -> !startswith(l, "#!"), lines), length(lines) + 1) - 1     # the header's last line
        text = join(vcat(lines[1:k], ["#! ai: $ai"], lines[k+1:end]), "\n")
        to = joinpath(h, item, "$q.jl")
        mkpath(dirname(to))
        write(to, text)
        for args in (("add", "--", "$item/$q.jl"), ("commit", "--quiet", "-m", "Set $item $q to AI reach $ai"), ("push", "--quiet", "origin", "HEAD"))
            r = Git.run_git(h, args...)
            r.code == 0 || return (ok = false, reason = "git " * args[1] * ": " * strip(r.err))
        end
        return (ok = true, file = "handouts/$item/$q.jl")
    end)
end

# ---------- the dashboard's own tools ----------
const LINK_CELL_LINE = r"^##(?!#)\s*(.*?)\s*$"

# The cell a line sits in: the nearest "## " line above it.
function link_cell_of(lines, i)
    for k in min(i, length(lines)):-1:1
        m = match(LINK_CELL_LINE, lines[k])
        m === nothing || return String(m[1])
    end
    return ""
end

# A copy from a lecture names it in its cell line ("## From Lecture 1.3, Example 5"); a script
# started from a lecture, in its header ("#! lecture: 1.3"). The block it came from, by number.
function link_lecture_source(ctx::Link.Ctx, cell, h)
    m = match(r"^From Lecture (\d+\.\d+), (.*)$", cell)
    id, what = m === nothing ? (strip(String(get(h, "lecture", ""))), "") : (String(m[1]), String(m[2]))
    id = String(something(match(r"^\d+\.\d+", id), (match = "",)).match)
    isempty(id) && return nothing
    out = Dict{String,Any}("lecture" => id)
    isempty(what) || (out["what"] = what)
    try
        L = isempty(ctx.lecture_root) ? nothing : Lectures.lec(ctx.lecture_root, id)
        if L !== nothing && !isempty(what)
            bs = Lectures.parse_script(ctx.lecture_root, Lectures.script_path(ctx.lecture_root, L))
            ex = match(r"^Example (\d+(?:\([a-z]+\))?)", what)
            cb = match(r"Code block (\d+)", what)
            b = cb !== nothing ? findfirst(x -> x.n == parse(Int, cb[1]), bs) :
                ex !== nothing ? findfirst(x -> x.example == ex[1] && x.n > 0, bs) : nothing
            b === nothing || (out["block"] = bs[b].n; out["title"] = bs[b].title)
        end
    catch
    end
    return out
end

function lt_selected_code(ctx::Link.Ctx, args)
    p = isempty(ctx.script) ? "" : Link.resolve(ctx.root, ctx.script)
    isempty(p) && return Link.failure("selected_code", ctx, "No script of the student's course folder is open in the dashboard.")
    sel = get(ctx.focus, "selection", nothing)
    sel === nothing && return Link.failure("selected_code", ctx,
        "Nothing is selected in the open script. Ask the student to select the line or lines, or to put the cursor on one.")
    src = read(p, String)
    lines = split(src, '\n')
    f = clamp(Int(sel["from"]), 1, length(lines))
    l = clamp(Int(sel["to"]), f, length(lines))
    s1, s2 = block_at(src, f), block_at(src, l)
    # The whole of each expression the selection touches; a comment or blank line alone is its own block.
    bf = s1 === nothing || s1[1] > f ? f : s1[1]
    bl = s2 === nothing || s2[1] > l ? l : max(l, s2[2])
    a = Link.base_answer("selected_code", ctx)
    a["path"] = Link.relpath_shown(ctx, p)
    a["selection"] = f == l ? "line $f" : "lines $f to $l"
    cell = link_cell_of(lines, f)
    isempty(cell) || (a["cell"] = cell)
    srcl = link_lecture_source(ctx, cell, Link.header(src))
    if srcl !== nothing
        a["from_lecture"] = "Lecture $(srcl["lecture"])" * (haskey(srcl, "what") ? ", $(srcl["what"])" : " (named in the script's header)") *
                            (haskey(srcl, "block") ? "; its Code block $(srcl["block"]), $(srcl["title"]) (lecture_block gives the lecture's own code)" : "")
        a["source"] = srcl
    end
    a["selected"] = Dict{String,Any}("from" => f, "to" => l, "text" => Link.capped(join(lines[f:l], "\n")))
    a["block_lines"] = Dict{String,Any}("from" => bf, "to" => bl, "text" => Link.capped(join(lines[bf:bl], "\n")))
    a["parts"] = Any[["The selected lines", Link.numbered(lines, f, l)],
                     ["The whole expression they belong to (lines $bf to $bl)", Link.capped(Link.numbered(lines, bf, bl))]]
    return a
end
Link.register_tool!("selected_code",
    "The lines the student has selected in the script open in the dashboard (or the cursor's line), with the whole " *
    "expression they belong to (a loop, a function, a multi-line line), the cell they sit in, and, for code copied from " *
    "a lecture, the lecture and code block it came from. Use it for \"what does this line compute?\" and \"what is this " *
    "block for?\". Refused where the AI reach is below 2.",
    Link.obj(Dict{String,Any}()), lt_selected_code; needs = 2)

const LINK_FIND_STOP = Set(["the", "and", "where", "did", "we", "what", "how", "compute", "computed", "computes", "calculate",
                       "for", "with", "was", "were", "this", "that", "which", "from", "code", "block", "lecture", "find", "our"])
# The lectures the student is working from: the script in front's "#! lecture:" line (the course's
# own copy's, else the script's), else the lecture or class day shown.
function link_find_from(ctx::Link.Ctx)
    ids = String[]
    p = isempty(ctx.script) ? "" : Link.resolve(ctx.root, ctx.script)
    if !isempty(p) && isfile(p)
        t = LINK_TOOL[]
        c = t === nothing ? "" : link_course_copy(t, p)
        h = Link.header(read(isempty(c) ? p : c, String))
        append!(ids, [String(m.match) for m in eachmatch(r"\d+\.\d+", String(get(h, "lecture", "")))])
    end
    if isempty(ids) && get(ctx.place, "kind", "") in ("lecture", "class", "review")
        for k in ("id", "title")
            m = match(r"\b(\d+\.\d+)\b", String(get(ctx.place, k, "")))
            m === nothing || (push!(ids, String(m[1])); break)
        end
    end
    return unique(ids)
end
function lt_find_in_lectures(ctx::Link.Ctx, args)
    q = strip(lstr(get(args, "query", "")))
    words = unique([lowercase(w) for w in split(q, r"[^\p{L}\p{N}]+") if length(w) > 1 && !(lowercase(w) in LINK_FIND_STOP)])
    isempty(words) && return Link.failure("find_in_lectures", ctx, "Name what to look for in a few words, such as \"cycle time\".")
    isempty(ctx.lecture_root) && return Link.failure("find_in_lectures", ctx, "The dashboard has no lectures folder.")
    lecs = lecture_list().lectures
    # Ranked from where the student is (the TA's trial: Little's Law asked from HW 1 Q1, which names
    # lecture 1.3, gave 6.1 first): the lectures named first, then the earlier ones, nearest first,
    # then the later ones; within each, the better match first.
    from = link_find_from(ctx)
    at = [k for (k, x) in enumerate(lecs) if x.id in from]
    anchor = isempty(at) ? 0 : maximum(at)
    rank(k, id) = anchor == 0 ? (0, 0) : id in from ? (0, 0) : k < anchor ? (1, anchor - k) : (2, k - anchor)
    hits = Any[]
    for (k, x) in enumerate(lecs)
        (x.released && x.code) || continue                  # only what is posted: never an unposted lecture
        L = Lectures.lec(ctx.lecture_root, x.id)
        L === nothing && continue
        bs = try Lectures.parse_script(ctx.lecture_root, Lectures.script_path(ctx.lecture_root, L)) catch; continue end
        seen = Set{Int}()
        for b in bs
            (b.n > 0 && b.kind in (:code, :display) && !(b.n in seen)) || continue
            push!(seen, b.n)
            title, rest = lowercase(b.title), lowercase(b.cell * " " * b.sectitle)
            score = sum(w -> occursin(w, title) ? 2 : occursin(w, rest) ? 1 : 0, words)
            all(w -> occursin(w, title) || occursin(w, rest), words) || continue
            push!(hits, (score = score, order = k, n = b.n, lecture = x.id, short = x.short, title = b.title,
                         cell = b.cell, section = b.sec > 0 ? "Sec. $(b.sec). $(b.sectitle)" : ""))
        end
    end
    sort!(hits; by = h -> (rank(h.order, h.lecture)[1], -h.score, rank(h.order, h.lecture)[2], h.order, h.n))
    hits = hits[1:min(8, length(hits))]
    a = Link.base_answer("find_in_lectures", ctx)
    isempty(from) || (a["ranked_from"] = "lecture " * join(from, " and ") * " first (where the student is working), then the earlier lectures, then the later ones")
    a["matches"] = [Dict{String,Any}("lecture" => h.lecture, "lecture_title" => h.short, "block" => h.n, "title" => h.title,
                                     "cell" => h.cell, "section" => h.section) for h in hits]
    if isempty(hits)
        a["message"] = "No code block of the posted lectures has \"$(q)\" in its title, cell or section."
    else
        where_(h) = (w = unique(filter(!isempty, [h.section, h.cell])); isempty(w) ? "" : " (" * join(w, "; ") * ")")
        order_ = isempty(from) ? "best match first" :
                 "those of lecture " * join(from, " and ") * " first (where the student is working), then the earlier lectures, then the later ones; the best match first within each"
        a["parts"] = Any[["Code blocks of the posted lectures, $order_ (lecture_block gives each one's code)",
                          join(["Lecture $(h.lecture), Code block $(h.n): $(h.title)" * where_(h) for h in hits], "\n")]]
    end
    return a
end
Link.register_tool!("find_in_lectures",
    "Search the posted lectures' code blocks by what they compute, for \"where did we compute cycle time?\": the blocks " *
    "whose title, cell or section holds every word of `query`, best match first, each with its lecture and block number " *
    "(lecture_block gives its code). Refused where the AI reach is below 2.",
    Link.obj(Dict{String,Any}("query" => Dict("type" => "string", "description" => "A few words, such as \"cycle time\".")), ["query"]),
    lt_find_in_lectures; needs = 2)

function lt_hand_work(ctx::Link.Ctx, args)
    p = isempty(ctx.script) ? "" : Link.resolve(ctx.root, ctx.script)
    isempty(p) && return Link.failure("hand_work", ctx, "No script of the student's course folder is open in the dashboard.")
    src = read(p, String)
    lines = split(src, '\n')
    mf = joinpath(dirname(p), splitext(basename(p))[1] * "-match.json")
    rows = isfile(mf) ? collect(JSON3.read(read(mf, String))) : Any[]
    steps = Any[]
    for r in rows
        ln = get(r, :line, nothing)
        ln = ln isa Integer ? Int(ln) : something(tryparse(Int, lstr(ln)), 0)
        push!(steps, Dict{String,Any}("step" => lstr(get(r, :lab, "")), "line" => ln, "by_hand" => lstr(get(r, :val, "")),
                                      "code" => 1 <= ln <= length(lines) ? strip(lines[ln]) : ""))
    end
    h = Link.header(src)
    pid = String(get(h, "pid", get(h, "question", "")))
    ans = isempty(pid) ? "" : joinpath(dirname(p), "released", pid * "-answer.md")
    a = Link.base_answer("hand_work", ctx)
    a["path"] = Link.relpath_shown(ctx, p)
    a["steps"] = steps
    a["note"] = isempty(steps) ? "The student has tied no hand step to a line yet." :
                "Find the first step where the student's hand value parts from the answer; name it and its line, and do not redo the work."
    parts = Any[["The student's hand steps (step, line, the line's code, the value by hand)",
                 isempty(steps) ? "(none yet)" : join(["$(s["step"]): line $(s["line"]) `$(s["code"])`, by hand $(s["by_hand"])" for s in steps], "\n")]]
    if !isempty(ans) && isfile(ans)
        a["answer"] = "released"
        push!(parts, ["The released answer", Link.capped(read(ans, String))])
    else
        a["answer"] = "not released"
    end
    a["parts"] = parts
    return a
end
Link.register_tool!("hand_work",
    "A by-hand or study-guide script's hand work: each hand step the student tied to a script line, with the line's code " *
    "and the value worked by hand, and the problem's answer once it is released. For \"find my first slip\". Refused " *
    "where the AI reach is below 3 (a study guide's answer not yet released, for one).",
    Link.obj(Dict{String,Any}()), lt_hand_work; needs = 3)

# The review's file: reviews/<stem>.md in the work repository, found as the review's own routes
# find it (Review.jl's rv_work_of: PROTO_WORK, else the root when it is the repository, else its
# work/ folder), so the page and the link read one file. Its headings in order, and the step the
# student is on: the last one written. Shown by its path under the root, or under the work
# repository when that lies elsewhere.
function link_review_file(ctx::Link.Ctx, stem)
    w = rv_work_of(ctx.root)
    f = joinpath(w, "reviews", stem * ".md")
    base = rstrip(normpath(abspath(ctx.root)), ['\\', '/'])
    shown = Link.under(normpath(abspath(f)), base) ? relpath(f, base) : relpath(f, w)
    return f, isfile(f), Link.slash(shown)
end
function lt_review_state(ctx::Link.Ctx, args)
    get(ctx.place, "kind", "") == "review" ||
        return Link.failure("review_state", ctx, "No review is open in the dashboard: the student opens it from the class day or To do.")
    # From the end of the review's talk (the record, or Done) to the end of the run, and past its
    # due time, the review is closed to the link, whatever the page last reported.
    rv_link_closed(ctx; talk = true) && return Link.closed_answer("review_state", ctx)
    id = String(get(ctx.place, "id", ""))
    stem = id
    if occursin(r"^\d+\.\d+$", id) && !isempty(ctx.lecture_root)
        L = try Lectures.lec(ctx.lecture_root, id) catch; nothing end
        L === nothing || (stem = L.stem)
    end
    occursin(r"^[A-Za-z0-9][A-Za-z0-9._-]*$", stem) || return Link.failure("review_state", ctx, "The open review has no name the dashboard can read.")
    f, has, shown = link_review_file(ctx, stem)
    a = Link.base_answer("review_state", ctx)
    a["review"] = String(get(ctx.place, "title", "the review of lecture $id"))
    a["file"] = shown
    if !has
        a["sections"] = Any[]
        a["step"] = "not started: the review's file is not written yet"
        return a
    end
    lines = split(read(f, String), '\n')
    heads = [(k, String(m[2])) for (k, m) in ((k, match(r"^(#{2,4})\s+(.*?)\s*$", l)) for (k, l) in enumerate(lines)) if m !== nothing]
    a["sections"] = [h[2] for h in heads]
    a["step"] = isempty(heads) ? "the file has no headings yet" : last(heads)[2]
    a["parts"] = Any[["The review's file as the student has saved it", Link.capped(Link.numbered(lines, 1, length(lines)))]]
    return a
end
Link.register_tool!("review_state",
    "The review open in the dashboard's review panel: its file (work/reviews/<stem>.md, with the course's headings), the " *
    "sections written so far, the step the student is on, and what the student has saved. Talk it over at reach 3, gated: " *
    "a block's value only after the student's own prediction is saved. Refused where the AI reach is below 3; closed from " *
    "the end of the review's talk (its record, or Done) to the end of the run, past its due time, and once the student " *
    "closes the review.",
    Link.obj(Dict{String,Any}()), lt_review_state; needs = 3)
