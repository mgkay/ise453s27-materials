#=
Posted answers and solutions, and packages that stay with an Other-work folder (the buildout's
Phase 2, "Posted and marks"; docs/posted.md). Included at the end of module Server, so the
course, release and environment functions of Server.jl are in scope.

- An in-class activity's answer: course/release/<activity id>/answer.md, released the day after
  its class (in the course, staff release it into handouts; course/release/ stands in, as it does
  for the homework stages and the study-guide answers). Read through /api/posted/answer only once
  released; nothing is copied into the student's folder.
- A homework's posted solutions: course/release/<item>/<q>-solution.jl, posted at the item's
  deadline (7:00 am on its due day). The posted file is never opened: /api/posted/copy makes a
  working copy in the student's folder, work/<item>/posted/<item>-<q>-solution.jl, with the
  question's problem text beside it, and the page opens that. The copy is the student's; the
  posted file is only read (/api/posted/file, for the Answer tab's comparison).
- Other work's packages: /api/otherenv/keep gives the folder its own environment, a copy of the
  course's Project.toml and Manifest.toml at its top, as a project folder has; its scripts then
  run in it (env_root!, below), Open Julia here opens it, and /api/otherenv/add adds a package
  there, in a Julia of its own with the folder as its project. The course environment is never
  changed: its two files are compared around the add and put back if anything touched them.
=#
import TOML

# ---------- when things are released ----------
posted_course() = (f = course_file(); isfile(f) ? JSON3.read(read(f, String)) : nothing)
# The time of day the deadline rule reads. In scenario mode it is 08:00, so W6 (7:00 am to class)
# does not depend on when the use-case scripts run.
posted_clock() = isempty(SCENARIOS) ? Dates.format(now(), "HH:MM") : "08:00"
posted_id(x) = (s = String(x); occursin(r"^[A-Za-z0-9][A-Za-z0-9._-]*$", s) && !occursin("..", s) ? s : "")
posted_qsort(qs) = sort(qs; by = q -> (length(q), q))

# Each in-class activity with an answer in the shared release: the day it is released (the day
# after its class) and whether that day has come. In course mode the answer's arrival in
# handouts/released/ is its release, and the day only labels when it was expected. Never
# work/feedback/: an in-class answer is shared, and its release lifts the activity's AI reach, so a
# file the student makes in the student's own repository must not release it (shared_release_file).
function posted_answers(c)
    out = Dict{String,Any}()
    today = today_for(c).date
    for m in c.meetings
        a = get(m, :activity, nothing)
        a === nothing && continue
        id = posted_id(something(get(a, :id, nothing), ""))
        (isempty(id) || isempty(shared_release_file(id, "answer.md"))) && continue
        on = string(Date(String(m.date)) + Day(1))
        out[id] = (on = on, released = course_mode() || today >= on, path = String(something(get(a, :path, nothing), "")))
    end
    return out
end

# Each homework with posted solutions in the release folders: its deadline, whether it is open
# (sample mode: the deadline has passed; course mode: the files have arrived), the day it is
# assessed in class, its questions, and the student's working copies.
posted_copy_path(t::Tool, item, q) = item_path(t, item, "posted", "$item-$q-solution.jl")
function posted_solutions(t::Tool, c)
    due, assessed = Dict{String,String}(), Dict{String,String}()
    for m in c.meetings, (role, d) in ((:due, due), (:assessed, assessed)), x in get(m, role, [])
        id = something(get(x, :id, nothing), "")
        isempty(id) || haskey(d, id) || (d[String(id)] = String(m.date))
    end
    out = Dict{String,Any}()
    now_ = today_for(c).date * "T" * posted_clock()
    for item in release_items()
        haskey(due, item) || continue
        names = String[f for d in release_dirs(item) if isdir(d) for f in readdir(d)]
        qs = posted_qsort(unique([String(m[1]) for m in (match(r"^([a-z0-9]+)-solution\.jl$", f) for f in names) if m !== nothing]))
        isempty(qs) && continue
        at = due[item] * "T07:00"
        copies = Dict(q => (p = posted_copy_path(t, item, q); isfile(p) ? relp(t, p) : "") for q in qs)
        out[item] = (at = at, open = course_mode() || now_ >= at, assessed = get(assessed, item, ""), questions = qs, copies = copies)
    end
    return out
end

function posted_state(t::Tool)
    c = posted_course()
    c === nothing && return nothing
    return (answers = posted_answers(c), solutions = posted_solutions(t, c), clock = posted_clock())
end

# ---------- the routes ----------
# An activity's answer once released, else the plain reason: the page's route and the student's
# assistant (activity_answer, below) both read it here, so the link gets nothing the page withholds.
function posted_answer(id)
    id = posted_id(id)
    c = posted_course()
    a = (c === nothing || isempty(id)) ? nothing : get(posted_answers(c), id, nothing)
    a === nothing && return (ok = false, reason = "No answer is posted for this activity.")
    a.released || return (ok = false, reason = "The answer is released on $(Dates.format(Date(a.on), "e, u d")), the day after class.")
    return (ok = true, id = id, on = a.on, text = read(shared_release_file(id, "answer.md"), String))
end

function posted_solution(t::Tool, item, q)
    item, q = String(item), String(q)
    (occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", q)) || return (nothing, "Not a posted solution.")
    c = posted_course()
    s = c === nothing ? nothing : get(posted_solutions(t, c), item, nothing)
    (s === nothing || !(q in s.questions)) && return (nothing, "No posted solution for this question.")
    s.open || return (nothing, "The posted solution opens at the deadline, $(Dates.format(DateTime(s.at), "e, u d, H:MM")) am.")
    return (s, "")
end

# The working copy: made from the posted file the first time, never overwritten after (it is the
# student's), with the question's problem text beside it so its Problem tab shows it.
function posted_copy(t::Tool, item, q)
    s, why = posted_solution(t, item, q)
    s === nothing && return (ok = false, reason = why)
    item, q = String(item), String(q)
    to = posted_copy_path(t, item, q)
    made = !isfile(to)
    mkpath(dirname(to))
    made && write(to, posted_lf(read(release_file(item, "$q-solution.jl"), String)))
    prob, pto = release_file(item, "$q-problem.md"), joinpath(dirname(to), "$item-$q-problem.md")
    !isempty(prob) && !isfile(pto) && write(pto, read(prob))
    return (ok = true, rel = relp(t, to), made = made)
end

# The posted file itself, read only: the Answer tab sets the working copy beside it. Line endings
# are made LF, as the editor saves them: a Windows checkout gives the release files CRLF, and the
# tab's comparison of the copy with the posted file then marked every line changed.
posted_lf(s) = replace(s, "\r\n" => "\n")
function posted_file(t::Tool, item, q)
    s, why = posted_solution(t, item, q)
    s === nothing && return (ok = false, reason = why)
    return (ok = true, text = posted_lf(read(release_file(String(item), "$(q)-solution.jl"), String)), at = s.at)
end

course_field!(:posted, posted_state)
route!("/api/posted/answer", (t, req, body) -> posted_answer(body === nothing ? "" : get(body, :id, "")))
route!("/api/posted/copy", (t, req, body) -> posted_copy(t, get(body, :item, ""), get(body, :q, "")))
route!("/api/posted/file", (t, req, body) -> posted_file(t, get(body, :item, ""), get(body, :q, "")))

# ---------- the released answer, for the student's assistant (W4: "explain where they differ") ----------
# The in-class activity whose own script is `path`: course.json's activity path in the course folder,
# found as course_state finds it, with its answer's release (posted_answers). The page's Answer tab
# follows the same rule (answerKind: the activity's own file, its answer released), and so does the
# reach after class (LinkUI.jl, link_released). nothing for any other script.
function posted_activity_of(root::AbstractString, path::AbstractString)
    (isempty(root) || isempty(path)) && return nothing
    c = posted_course()
    c === nothing && return nothing
    key = Link.pathkey(normpath(path))
    for m in c.meetings
        a = get(m, :activity, nothing)
        (a === nothing || get(a, :path, nothing) === nothing) && continue
        full = normpath(joinpath(dirname(root), String(a.path)))
        (Link.pathkey(full) == key && startswith(full, joinpath(root, ""))) || continue
        id = posted_id(something(get(a, :id, nothing), ""))
        isempty(id) && return nothing
        return (id = id, title = String(something(get(a, :title, nothing), id)), answer = get(posted_answers(c), id, nothing))
    end
    return nothing
end

# The group's picks in its script, as the page reads them (parsePointers): each "#? <id>: ..." choice
# line, and the "#?> (<x>)" under it; id => (pick, the choice line's number), pick "" when none.
function posted_picks(src)
    out = Dict{String,Tuple{String,Int}}()
    lines = [rstrip(l, '\r') for l in split(src, '\n')]
    for (k, l) in enumerate(lines)
        m = match(r"^#\? (\S+): .", l)
        m === nothing && continue
        p = k < length(lines) ? match(r"^#\?> \(([a-z])\)", lines[k+1]) : nothing
        out[String(m[1])] = (p === nothing ? "" : String(p[1]), k)
    end
    return out
end

# The values the group submitted last (submitted/<stamp>-<stem>-values.txt beside the script), by
# each line's code with its comment and spaces taken out, as the Answer tab reads them.
posted_code(s) = replace(replace(String(s), r"\s+#.*$" => ""), r"\s+" => "")
function posted_submitted(path)
    stamps = submissions(path)
    isempty(stamps) && return nothing
    f = joinpath(dirname(path), "submitted", "$(last(stamps))-$(splitext(basename(path))[1])-values.txt")
    isfile(f) || return nothing
    vals = Dict{String,String}()
    for l in eachline(f)
        m = match(r"^\s*\d+ \| (.*?)  =>  (.*)$", l)
        m === nothing || (vals[posted_code(m[1])] = strip(m[2]))
    end
    return (stamp = last(stamps), values = vals)
end

# A value as the script shows it agrees with the answer's to the decimals shown (the Answer tab's rule).
function posted_agrees(shown, v)
    s = strip(replace(String(shown), "," => ""))
    occursin(r"^-?[0-9.]+(e-?\d+)?$"i, s) || return nothing
    x = tryparse(Float64, s)
    x === nothing && return nothing
    parts = split(split(lowercase(s), 'e')[1], '.')
    dec = length(parts) > 1 ? length(parts[2]) : 0
    return abs(x - v) <= 0.5 * 10.0^(-dec) + 1e-9 * abs(v)
end

function posted_link_answer(ctx::Link.Ctx, args)
    p = isempty(ctx.script) ? "" : Link.resolve(ctx.root, ctx.script)
    act = (isempty(p) || !isfile(p)) ? nothing : posted_activity_of(ctx.root, p)
    act === nothing && return Link.failure("activity_answer", ctx,
        "The script in front is not an in-class activity's own script; an activity's released answer is read beside it. " *
        "Ask the student to open the activity (In class on its class day).")
    r = posted_answer(act.id)
    if !r.ok                                  # not released yet, or none posted: the page's own reason
        a = Link.base_answer("activity_answer", ctx)
        a["status"] = "refused"
        a["message"] = "Refused: " * r.reason * " Tell the student why, and do not get the same thing another way."
        return a
    end
    md = posted_lf(r.text)
    mine = posted_picks(read(p, String))
    picks = Any[]
    for m in eachmatch(r"<!--\s*pick\s+(\S+)\s*=\s*([a-z])\s*-->", md)
        g, ln = get(mine, String(m[1]), ("", 0))
        push!(picks, Dict{String,Any}("choice" => String(m[1]), "answer" => String(m[2]), "group" => isempty(g) ? "not chosen" : g,
                                      "line" => ln, "agrees" => g == m[2]))
    end
    sub = posted_submitted(p)
    values = Any[]
    for m in eachmatch(r"<!--\s*value\s+(.+?)\s*=\s*([-0-9.eE]+)\s*-->", md)
        v = parse(Float64, m[2])
        g = sub === nothing ? nothing : get(sub.values, posted_code(m[1]), nothing)
        push!(values, Dict{String,Any}("value" => String(strip(m[1])), "answer" => round(v; digits = 4), "group" => g,
                                       "agrees" => g === nothing ? nothing : posted_agrees(g, v)))
    end
    on = Dates.format(Date(r.on), "e, u d")
    np, nv = count(x -> x["agrees"] === true, picks), count(x -> x["agrees"] === true, values)
    summary = (isempty(picks) ? "" : "$np of $(length(picks)) choices agree with the answer") *
              (isempty(values) ? "" : (isempty(picks) ? "" : "; ") * (sub === nothing ? "nothing submitted to compare the values with" :
                                                                       "$nv of $(length(values)) submitted values agree"))
    a = Link.base_answer("activity_answer", ctx)
    a["title"] = act.title
    a["path"] = Link.relpath_shown(ctx, p)
    a["released"] = r.on
    a["summary"] = summary
    a["picks"] = picks
    a["values"] = values
    a["note"] = "Released $on, the day after class, and shown beside the group's script in its Answer tab. $summary. " *
                "Read the group's script with read_script; explain where and why the two differ, pointing at its lines by " *
                "number; do not write the corrected script or a corrected line for the student."
    pickline(x) = "$(x["choice"]): the group's ($(x["group"]))" * (x["line"] > 0 ? ", line $(x["line"])" : "") *
                  "; the answer's ($(x["answer"])): " * (x["agrees"] ? "agrees" : "differs")
    valline(x) = "$(x["value"]): " * (x["group"] === nothing ? "not submitted" : "the group's $(x["group"])") *
                 "; the answer's $(x["answer"])" * (x["agrees"] === true ? ": agrees" : x["agrees"] === false ? ": differs" : "")
    parts = Any[]
    isempty(picks) || push!(parts, ["The choices: the group's pick (its choice line in the script) and the answer's", join(pickline.(picks), "\n")])
    isempty(values) || push!(parts, [sub === nothing ? "The values: nothing submitted yet" : "The values: as the group submitted them ($(sub.stamp)) and the answer's",
                                     join(valline.(values), "\n")])
    push!(parts, ["The released answer, as its Answer tab shows it", Link.capped(strip(replace(md, r"[ \t]*<!--.*?-->" => "")))])
    a["parts"] = parts
    return a
end
Link.register_tool!("activity_answer",
    "The released answer of the in-class activity open in the dashboard, as its Answer tab shows it beside the group's " *
    "script: the answer's choice against the group's pick for each (with the pick's line in the script), the values the " *
    "group submitted against the answer's, and the answer's reasons. For \"where do our script and the answer differ?\": " *
    "read the script with read_script and explain the differences; write nothing. Refused where the AI reach is below 2, " *
    "and until the answer is released (the day after class).",
    Link.obj(Dict{String,Any}()), posted_link_answer; needs = 2)

# The AI panel's guidance at the activity after class (docs/panel.md, panel_guidance!): at reach 2
# with its answer released, compare and explain; anywhere else, the scripts' guidance by reach.
const POSTED_GUIDANCE =
    "AI reach 2 (read and explain), after class: the in-class activity's answer is released, and its Answer tab sets it " *
    "beside the group's script. Read the group's script with read_script and the released answer with activity_answer, " *
    "and compare them choice by choice and value by value. Explain where they differ and why: what the group's pick or " *
    "line computes, what the answer's does instead, and the concept behind it (lecture_block and find_in_lectures show " *
    "where the lecture works it). Point at the script's lines by number. Where they agree, say so in a line and explain " *
    "the answer's reason. Never write the corrected script, or a corrected line, for the student; propose no change and " *
    "run nothing: the student makes every change."
function posted_panel_guidance(c::Link.Ctx, place)
    c.reach.level == 2 || return nothing
    p = isempty(c.script) ? "" : Link.resolve(c.root, c.script)
    act = isempty(p) ? nothing : posted_activity_of(c.root, p)
    (act === nothing || act.answer === nothing || !act.answer.released) && return nothing
    return POSTED_GUIDANCE
end
panel_guidance!("activity", posted_panel_guidance; ctx = true)

# Scenario mode only: the dashboard's day, so one use-case step can look at an activity on its class
# day and the day after (W4, P1) without a fresh run; each workflow's reset sets its own day again.
isempty(SCENARIOS) || route!("/api/posted/scenario-day", (t, req, body) -> begin
    d = body === nothing ? "" : lstr(get(body, :today, ""))
    occursin(r"^\d{4}-\d\d-\d\d$", d) || return (ok = false, reason = "A date as yyyy-mm-dd.")
    ENV["PROTO_TODAY"] = d
    return (ok = true, today = d)
end)

# ---------- Other work: packages that stay with the folder ----------
otherenv_own(root) = !isempty(root) && isfile(joinpath(root, "Project.toml"))
otherenv_deps(dir) = (f = joinpath(dir, "Project.toml"); isfile(f) ? sort(collect(keys(get(TOML.parsefile(f), "deps", Dict())))) : String[])

# A script in Other work runs in the folder's own environment once it has one (Server.jl's seam).
env_root!((t, rel) -> isother(rel) && otherenv_own(OTHER_ROOT[]) ? OTHER_ROOT[] : "")

function otherenv_info(t::Tool)
    root = OTHER_ROOT[]
    isempty(root) && return nothing
    own = otherenv_own(root)
    pk = own ? otherenv_deps(root) : String[]
    course = isempty(course_env()) ? String[] : otherenv_deps(course_env())
    return (own = own, packages = pk, added = setdiff(pk, course), name = basename(root))
end
course_field!(:otherenv, otherenv_info)

otherenv_busy(t::Tool) = any(s -> isother(relp(t, s.path)) && s.progress !== nothing, values(t.sessions))
# The folder's scripts take its environment from their next run: their sessions start again.
function otherenv_restart!(t::Tool)
    for s in values(t.sessions)
        isother(relp(t, s.path)) || continue
        s.envroot = own_env_root(t, s.path)
        stop_worker(s.worker)
        s.worker = nothing
    end
end

function otherenv_keep(t::Tool)
    root = OTHER_ROOT[]
    isempty(root) && return (ok = false, reason = "Pick a folder for Other work first.")
    otherenv_busy(t) && return (ok = false, reason = "A script in this folder is running; try again once it ends.")
    made = !otherenv_own(root)
    if made
        env = course_env()
        isempty(env) && return (ok = false, reason = "The course environment could not be found to copy.")
        for f in ENV_FILES
            isfile(joinpath(env, f)) && cp(joinpath(env, f), joinpath(root, f))
        end
    end
    otherenv_restart!(t)
    return (ok = true, made = made, info = otherenv_info(t))
end

# Pkg.add in the folder's environment, in a Julia of its own (the dashboard's sessions are never
# asked to change an environment). In scenario mode it works offline and skips precompiling, so
# a standard-library package is added in seconds.
function otherenv_add(t::Tool, name)
    root = OTHER_ROOT[]
    otherenv_own(root) || return (ok = false, reason = "Keep packages with this folder first: it then has an environment of its own.")
    n = replace(strip(String(name)), r"\.jl$" => "")
    occursin(r"^[A-Za-z][A-Za-z0-9_]*$", n) || return (ok = false, reason = "A package's name is letters, digits and underscores, such as Printf or Plots.")
    otherenv_busy(t) && return (ok = false, reason = "A script in this folder is running; add the package once it ends.")
    before = env_state()
    julia = joinpath(Sys.BINDIR, Base.julia_exename())
    e = Dict{String,String}(k => v for (k, v) in ENV if !(k in ("JULIA_LOAD_PATH", "JULIA_PROJECT")))
    isempty(SCENARIOS) || (e["JULIA_PKG_OFFLINE"] = "true"; e["JULIA_PKG_PRECOMPILE_AUTO"] = "0")
    log = IOBuffer()
    ok = try
        run(pipeline(Cmd(setenv(`$julia --startup-file=no --project=$root -e "using Pkg; Pkg.add($(repr(n)))"`, e); dir = root, windows_hide = true);
                     stdout = log, stderr = log))
        true
    catch
        false
    end
    restored = restore_env!(before)      # the course's own files: never changed by an add here
    otherenv_restart!(t)
    text = String(take!(log))
    lines = filter(!isempty, strip.(split(text, '\n')))
    err = findfirst(l -> startswith(l, "ERROR"), lines)
    return (ok = ok && n in otherenv_deps(root), name = n, info = otherenv_info(t), course_kept = isempty(restored),
            reason = ok ? "" : err === nothing ? "Pkg could not add $n." : lines[err], log = join(last(lines, 8), "\n"))
end

route!("/api/otherenv/keep", (t, req, body) -> otherenv_keep(t))
route!("/api/otherenv/add", (t, req, body) -> otherenv_add(t, body === nothing ? "" : get(body, :name, "")))
