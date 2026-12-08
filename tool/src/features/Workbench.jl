# ---------- the agent question's workbench (W5, W13; deep dive Secs. 9 and 18) ----------
# A feature file, included at the end of module Server (README, "Adding a feature"), so the
# server's own functions (session!, ask, named, save_text, work_file, release_dir, SCENARIOS,
# lecture_root, relp, slash) are in scope. docs/workbench.md describes the whole feature.
#
# An agent question (work.json kind "agent") is released in stages. Its workbench keeps four
# files apart, each with one author, in the question's folder work/<item>/:
#
#   <item>-<q>.md          the student's own words: name, relation, concept, three checks
#                          (each named, what it tests, what to run, the prediction, the verdict).
#                          Written only by the dashboard, from what the student types; it is also
#                          the homework Check's notes file (docs/homework-check.md), so the
#                          checks' names and verdicts are read there.
#   <item>-<q>-claude.md   Claude's draft: the formulation, and questions where the concept is
#                          ambiguous. Written by Claude Code (the course plugin's agent-question
#                          skill); the dashboard never writes it.
#   <item>-<q>.jl          the script: cells whose title says "(Claude's draft)" hold Claude's
#                          implementation; any other cell is the student's.
#   <item>-<q>-checks.json the dashboard's record: when each prediction was saved, and when each
#                          check ran, what it ran and what came back. The gate reads it: a check
#                          runs only once its prediction is saved, and a prediction is fixed once
#                          its check has run.
#
# Submit stage k (here and through /api/stage, the script's own Submit) sends those files with
# Git.submit; the release that follows carries stage k's reference and stage k + 1, and the
# dashboard's side reads it from released/ after a fast-forward update (Git.update).

isdefined(@__MODULE__, :Git) || include(joinpath(@__DIR__, "..", "Git.jl"))

const WB_CHECKS = 3
const WB_KINDS = ["uses", "special case", "generalization", "restriction", "relaxation", "variant", "new"]
const WB_VERDICTS = ["accept", "reject", "escalate"]
# Lecture 1.2, Sec. 3.2, Table 2 (read from the lecture when the homework Check's module is loaded).
const WB_NINE = ["Units", "Bounds", "Assumptions", "Prior", "Nudge", "Landmark", "Triangulate", "Balance", "Source"]
const WB_NONAME = "(no name yet)"
const WB_NOTEXT = "(not written yet)"
const WB_PLACEHOLDERS = Set(["", "?", "-", "tbd", "todo", "idk", "none", "n/a", "na", "nothing", "skip"])

wb_valid(item, q) = occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", q)
function wb_paths(t::Tool, item, q)
    dir = item_path(t, item)
    stem = "$item-$q"
    return (dir = dir, stem = stem, script = joinpath(dir, stem * ".jl"), mine = joinpath(dir, stem * ".md"),
            claude = joinpath(dir, stem * "-claude.md"), record = joinpath(dir, stem * "-checks.json"),
            released = joinpath(dir, "released"))
end
wb_now() = Dates.format(now(), "yyyy-mm-ddTHH:MM:SS")
oneline(s) = strip(replace(String(s), r"\s*\r?\n\s*" => " "))

# The question's entry in work.json, if it is an agent question.
function wb_qdef(item, q)
    isfile(work_file()) || return nothing
    defs = JSON3.read(read(work_file(), String))
    d = get(defs, Symbol(item), nothing)
    d === nothing && return nothing
    for x in get(d, :questions, [])
        String(get(x, :id, "")) == q && String(get(x, :kind, "")) == "agent" && return x
    end
    return nothing
end

# ---------- the student's file: written from fields, read back by its fixed layout ----------
wb_blank_check() = Dict{String,Any}("name" => "", "tests" => "", "run" => "", "prediction" => "", "verdict" => "")
wb_blank() = Dict{String,Any}("name" => "", "base" => "", "kind" => "", "relation" => "", "concept" => "",
                              "checks" => [wb_blank_check() for _ in 1:WB_CHECKS])

function wb_title(item, q)
    d = wb_qdef(item, q)
    short = d === nothing ? uppercase(q) : String(get(d, :short, uppercase(q)))
    label = replace(uppercase(item), r"^([A-Z]+)(\d+)$" => s"\1 \2")
    return "$label, $short"
end

function wb_write_mine(path, st, item, q)
    io = IOBuffer()
    stem = splitext(basename(path))[1]
    println(io, "# ", wb_title(item, q), ": the student's own words\n")
    println(io, "The workbench of the ISE 453 course dashboard writes this file from what the student types. ",
            "Claude's draft is in $stem-claude.md and in the script's cells marked \"(Claude's draft)\"; ",
            "$stem-checks.json is the dashboard's record of when each prediction was saved and each check was run.\n")
    println(io, "## Name\n")
    println(io, isempty(strip(st["name"])) ? WB_NOTEXT : oneline(st["name"]), "\n")
    println(io, "## Relation\n")
    println(io, "- **Base:** ", isempty(strip(st["base"])) ? WB_NOTEXT : oneline(st["base"]))
    println(io, "- **Kind:** ", isempty(strip(st["kind"])) ? WB_NOTEXT : oneline(st["kind"]), "\n")
    rel = strip(st["relation"])
    println(io, isempty(rel) ? WB_NOTEXT : rel, "\n")
    println(io, "## Concept\n")
    c = strip(replace(st["concept"], "\r\n" => "\n"))
    println(io, isempty(c) ? WB_NOTEXT : c, "\n")
    println(io, "## Checks\n")
    for c in st["checks"]
        name = isempty(strip(c["name"])) ? WB_NONAME : oneline(c["name"])
        tests = isempty(strip(c["tests"])) ? WB_NOTEXT : oneline(c["tests"])
        println(io, "- **", name, ":** ", tests)
        isempty(strip(c["run"])) || println(io, "  Run = `", oneline(c["run"]), "`")
        isempty(strip(c["prediction"])) || println(io, "  Prediction = ", oneline(c["prediction"]))
        isempty(strip(c["verdict"])) || println(io, "  Verdict = ", oneline(c["verdict"]))
    end
    mkpath(dirname(path))
    write(path, String(take!(io)))
end

unwritten(s) = (x = strip(s); x == WB_NOTEXT ? "" : String(x))

function wb_read_mine(path)
    st = wb_blank()
    isfile(path) || return st
    secs = Dict{String,Vector{String}}()
    cur = ""
    for l in split(replace(read(path, String), "\r\n" => "\n"), '\n')
        m = match(r"^## (.+?)\s*$", l)
        if m !== nothing
            cur = String(m[1]); secs[cur] = String[]
        elseif !isempty(cur)
            push!(secs[cur], String(l))
        end
    end
    body(k) = strip(join(get(secs, k, String[]), "\n"))
    st["name"] = unwritten(body("Name"))
    rest = String[]
    for l in get(secs, "Relation", String[])
        if (m = match(r"^- \*\*Base:\*\*\s?(.*)$", l)) !== nothing
            st["base"] = unwritten(m[1])
        elseif (m = match(r"^- \*\*Kind:\*\*\s?(.*)$", l)) !== nothing
            st["kind"] = unwritten(m[1])
        else
            push!(rest, l)
        end
    end
    st["relation"] = unwritten(join(rest, "\n"))
    st["concept"] = unwritten(body("Concept"))
    k = 0
    for l in get(secs, "Checks", String[])
        if (m = match(r"^- \*\*(.*?):\*\*\s?(.*)$", l)) !== nothing
            k += 1
            k > WB_CHECKS && break
            st["checks"][k]["name"] = m[1] == WB_NONAME ? "" : String(m[1])
            st["checks"][k]["tests"] = unwritten(m[2])
        elseif k >= 1
            s = strip(l)
            if (m = match(r"^Run = `(.*)`$", s)) !== nothing
                st["checks"][k]["run"] = String(m[1])
            elseif (m = match(r"^Prediction = (.*)$", s)) !== nothing
                st["checks"][k]["prediction"] = String(m[1])
            elseif (m = match(r"^Verdict = (.*)$", s)) !== nothing
                st["checks"][k]["verdict"] = String(m[1])
            end
        end
    end
    return st
end

# ---------- the dashboard's record of predictions, runs and stages ----------
function wb_record(path)
    r = Dict{String,Any}("checks" => Dict{String,Any}(), "stages" => Any[])
    isfile(path) || return r
    x = try
        JSON3.read(read(path, String), Dict{String,Any})
    catch
        return r
    end
    haskey(x, "checks") && (r["checks"] = Dict{String,Any}(String(k) => Dict{String,Any}(String(a) => b for (a, b) in v) for (k, v) in x["checks"]))
    haskey(x, "stages") && (r["stages"] = Any[Dict{String,Any}(String(a) => b for (a, b) in s) for s in x["stages"]])
    return r
end
wb_save_record(path, r) = (mkpath(dirname(path)); write(path, JSON3.write(r)))
wb_ran(r, k) = (c = get(r["checks"], string(k), nothing); c !== nothing && !isempty(string(something(get(c, "ran_at", ""), ""))))
wb_settled(r, k) = wb_ran(r, k) && get(r["checks"][string(k)], "error", nothing) === nothing

# ---------- the concept: the model format's keywords (docs/model-callouts.md, Sec. 3) ----------
const WB_KEY = r"^[*_\s]*(minimize|maximize|solve for|subject to|return|assumptions|where)[*_\s]*:[*_]*\s*(.*)$"i
const WB_ITEM = r"^\s*\(([a-z])\)\s*(.*)$"
function wb_concept(text)
    slots = Dict{String,Any}()
    order = String[]
    cur = ""
    for l in split(replace(String(text), "\r\n" => "\n"), '\n')
        m = match(WB_KEY, l)
        if m !== nothing
            cur = lowercase(m[1])
            push!(order, cur)
            slots[cur] = Dict{String,Any}("line" => strip(m[2]), "items" => Any[])
        elseif !isempty(cur) && (m = match(WB_ITEM, l)) !== nothing
            push!(slots[cur]["items"], (letter = String(m[1]), text = strip(String(m[2]))))
        elseif !isempty(cur) && !isempty(strip(l))
            s = slots[cur]
            isempty(s["items"]) ? (s["line"] = strip(s["line"] * " " * strip(l))) :
                (s["items"][end] = (letter = s["items"][end].letter, text = strip(s["items"][end].text * " " * strip(l))))
        end
    end
    # An item left as the skeleton has it ("(a)", or "(a) name:") is not filled.
    said(x) = !isempty(strip(replace(x, r"^[^:]{1,40}:\s*$" => "")))
    filled(k) = haskey(slots, k) && (!isempty(slots[k]["line"]) || any(i -> said(i.text), slots[k]["items"]))
    problems = String[]
    any(k -> haskey(slots, k), ("minimize", "maximize", "solve for", "return")) ||
        push!(problems, "Say what the model produces: minimize or maximize, solve for, or return.")
    for k in order
        k == "assumptions" && continue
        filled(k) || push!(problems, "$k: is empty: fill it, or take the line out.")
    end
    haskey(slots, "assumptions") && filled("assumptions") ||
        push!(problems, "State the assumptions, lettered (a), (b), ...; a model with none says none.")
    "where" in order && push!(problems, "where: belongs to the formulation, not the concept: it is Claude's rung.")
    constraints = Any[]
    for i in (haskey(slots, "subject to") ? slots["subject to"]["items"] : [])
        said(i.text) || continue
        m = match(r"^([^:]{1,40}):\s*(.*)$", i.text)
        push!(constraints, (letter = i.letter, name = m === nothing ? "" : strip(String(m[1])), text = m === nothing ? i.text : strip(String(m[2]))))
    end
    assumptions = haskey(slots, "assumptions") ? [(letter = i.letter, text = i.text) for i in slots["assumptions"]["items"] if said(i.text)] : Any[]
    return (keywords = order, constraints = constraints, assumptions = assumptions, problems = problems)
end

# What stage 1 needs before it is sent: the student's early choices, committed before the data.
function wb_stage1_missing(st)
    out = String[]
    isempty(strip(st["name"])) && push!(out, "Name the model.")
    (isempty(strip(st["kind"])) || (isempty(strip(st["base"])) && st["kind"] != "new")) &&
        push!(out, "Name its relation to a lecture model: the base and the kind.")
    isempty(strip(st["concept"])) ? push!(out, "Write the concept from the keyword skeleton.") :
                                    append!(out, wb_concept(st["concept"]).problems)
    return out
end

# The script as it was sent with stage k: the copy kept in submitted/ (the newest, if sent twice).
function wb_stage_copy(P, k)
    d = joinpath(P.dir, "submitted")
    isdir(d) || return nothing
    fs = sort([f for f in readdir(d) if endswith(f, "-$(P.stem)-stage$k.jl")])
    return isempty(fs) ? nothing : joinpath(d, last(fs))
end

# What stage k (2 and on) needs before it is sent: work of its own, done with the stage's data. The
# model still whole (stage 1's gate); the script's code changed since it was sent with stage k - 1
# (the stage's computation: the agent's implementation, then the change the stage asks for); and
# min(k, 3) of the checks settled after stage 1 was sent (the data's arrival), each with its
# prediction saved before its run, a result, and a verdict. As the prediction gate, it checks
# existence and order, not content (the deep dive's finding 8).
function wb_stage_missing(t::Tool, P, item, q, k, rec)
    st = wb_read_mine(P.mine)
    k == 1 && return wb_stage1_missing(st)
    out = String[]
    m1 = wb_stage1_missing(st)
    isempty(m1) || push!(out, "The model sent with stage 1 is no longer whole: " * join(m1, " "))
    script = isfile(P.script) ? read(P.script, String) : ""
    prev = wb_stage_copy(P, k - 1)
    start = course_script(t, item, q)
    before = prev !== nothing ? read(prev, String) : isempty(start) ? "" : read(start, String)
    code_lines(script) == code_lines(before) &&
        push!(out, "The script's code is as it was sent with stage $(k - 1): stage $k's own work goes into it first " *
                   "(what the stage asks, computed and run).")
    s1 = [string(get(s, "at", "")) for s in rec["stages"] if get(s, "k", 0) == 1]
    since = isempty(s1) ? "" : minimum(s1)
    done = Int[]
    for j in 1:WB_CHECKS
        wb_settled(rec, j) || continue
        c = rec["checks"][string(j)]
        p, r = string(something(get(c, "predicted_at", ""), "")), string(something(get(c, "ran_at", ""), ""))
        (!isempty(p) && p <= r && r >= since && strip(st["checks"][j]["verdict"]) in WB_VERDICTS) && push!(done, j)
    end
    need = min(k, WB_CHECKS)
    length(done) < need &&
        push!(out, "Stage $k needs $need checks done since the data arrived, each with its prediction saved before its run, " *
                   "its result and a verdict; " * (isempty(done) ? "none is" : length(done) == 1 ? "one is" : "$(length(done)) are") * " done.")
    return out
end

# ---------- Claude's draft: its file, and the script's cells marked as Claude's ----------
function wb_cells(text)
    lines = split(replace(text, "\r\n" => "\n"), '\n')
    heads = [(i, String(m[1])) for (i, l) in enumerate(lines) for m in (match(r"^##(?!#)\s?(.*)$", l),) if m !== nothing]
    out = Any[]
    for (j, (i, title)) in enumerate(heads)
        last = j < length(heads) ? heads[j+1][1] - 1 : length(lines)
        while last > i && isempty(strip(lines[last]))
            last -= 1
        end
        push!(out, (title = strip(title), first = i, last = last, code = join(lines[i+1:last], "\n")))
    end
    return out
end
wb_claudes(cells) = [c for c in cells if occursin(r"claude"i, c.title)]
normname(s) = strip(replace(lowercase(String(s)), r"[\s_\-]+" => " "))

# Where each constraint name and assumption letter of the concept is carried in Claude's cells:
# check 2's "row and assumption to line" starts from this list.
function wb_links(concept, cells)
    lines = Tuple{Int,String}[]
    for c in cells, (k, l) in enumerate(split(c.code, '\n'))
        push!(lines, (c.first + k, String(l)))
    end
    out = Any[]
    for x in concept.constraints
        isempty(x.name) && continue
        n = normname(x.name)
        hits = [i for (i, l) in lines if occursin(n, normname(l))]
        push!(out, (what = "($(x.letter)) $(x.name)", kind = "constraint", lines = hits))
    end
    for a in concept.assumptions
        re = Regex("assumptions?\\b[^\\n]*\\($(a.letter)\\)", "i")
        hits = [i for (i, l) in lines if occursin(re, l)]
        push!(out, (what = "assumption ($(a.letter))", kind = "assumption", lines = hits))
    end
    return out
end

# ---------- what is released: read from released/ ----------
function wb_released(P, q)
    isdir(P.released) || return Any[]
    out = Any[]
    for f in readdir(P.released)
        m = match(Regex("^" * q * "-(stage|reference)-(\\d+)\\.md\$"), f)
        m === nothing && continue
        push!(out, (name = f, ref = m[1] == "reference", k = parse(Int, m[2]), md = read(joinpath(P.released, f), String)))
    end
    return sort!(out; by = x -> 2x.k + (x.ref ? 1 : 0))
end
function wb_stage(P, q, n, rec)
    rel = wb_released(P, q)
    stages = count(x -> !x.ref, rel)
    refs = count(x -> x.ref, rel)
    sent = sort(unique([Int(s["k"]) for s in rec["stages"]]))
    next = min(n, refs + 1)
    done = refs >= n
    # Submitted, and its reference not yet here: the release has not arrived (or not been pulled).
    waiting = !done && next in sent
    return (n = n, stages = stages, refs = refs, next = next, done = done, sent = sent, waiting = waiting)
end

# ---------- the student's work repository (contract 1: ISE453/work) ----------
# The first of work/ and the course folder that is a git repository's own folder; "" when none
# is (the prototype's sample folder, which is no repository: its Submit is kept here and the
# release simulated from course/release/, as iteration 7 did).
function wb_work_root(t::Tool)
    p = get(ENV, "PROTO_WORK", "")
    !isempty(p) && Git.is_repo(p) && return normpath(p)
    for d in (course_mode() ? (t.root,) : (joinpath(t.root, "work"), t.root))      # course mode: the root is the repository
        Git.is_repo(d) && return d
    end
    return ""
end
wb_github(t::Tool) = joinpath(dirname(t.root), "github")

function wb_git!(dir, args...)
    r = Git.run_git(dir, args...)
    r.code == 0 || error("git $(join(args, ' ')) in $(basename(dir)): $(strip(r.err))")
    return r
end

wb_who(d, name, mail) = for (k, v) in ("user.name" => name, "user.email" => mail, "core.autocrlf" => "false", "commit.gpgsign" => "false")
    wb_git!(d, "config", k, v)
end

# Scenario mode only, when the run's course folder is no repository (the work pages' reset makes it
# one, with a bare origin in the run's folder; this is the fallback without them): the run's work/
# folder becomes the student's repository, with a bare repository beside the run standing in for
# GitHub. Nothing outside the run is touched.
function wb_scenario_repo!(t::Tool)
    isempty(SCENARIOS) && return ""
    W = joinpath(t.root, "work")
    isdir(W) || return ""
    Git.is_repo(W) && return W
    gh = wb_github(t)
    mkpath(gh)
    origin = joinpath(gh, "work.git")
    wb_git!(gh, "init", "--quiet", "--bare", "-b", "main", origin)
    wb_git!(W, "init", "--quiet", "-b", "main")
    wb_who(W, "ISE 453 student (scenario)", "student@example.invalid")
    wb_git!(W, "remote", "add", "origin", origin)
    wb_git!(W, "add", "-A")                       # the run's starting folder, once: the setup's clone
    wb_git!(W, "commit", "--quiet", "-m", "Start (scenario)")
    wb_git!(W, "push", "--quiet", "-u", "origin", "main")
    return W
end

# The staff side that releases the next stage, standing in for the course's release job: a clone
# beside the course folder, github/staff. In scenario mode it is made when first needed, from the
# student repository's origin when that is a bare repository on this machine (the run's GitHub). Checked out as committed (no line-ending
# conversion from this machine's settings), so the stand-in never holds a change of its own.
#
# Scenario mode is checked first: outside it there is no stand-in, whatever is at github/staff (a
# folder of the student's own is never taken for one, and so never reset; docs/security.md,
# finding 5).
function wb_staff(t::Tool, W)
    (isempty(SCENARIOS) || isempty(W)) && return ""
    staff = joinpath(wb_github(t), "staff")
    Git.is_repo(staff) && return staff             # one there already (a test's, or this run's)
    r = Git.run_git(W, "remote", "get-url", "origin")
    url = strip(r.out)
    (r.code == 0 && !isempty(url) && isdir(url)) || return ""
    mkpath(wb_github(t))
    wb_git!(wb_github(t), "clone", "--quiet", "-c", "core.autocrlf=false", url, staff)
    wb_who(staff, "ISE 453 staff (scenario)", "staff@example.invalid")
    return staff
end

# The release of stage k's reference and stage k + 1, from the instructor repository (here
# course/release/<item>/). With a stand-in staff clone (scenario mode), the staff side commits them
# to work/<item>/released/ on "GitHub", and the dashboard reads them after Git.update, as it will in
# the course. Without one, the files are copied straight into released/ (the prototype's
# simulated release, iteration 7).
function wb_release!(t::Tool, W, P, item, q, k)
    files = [f for f in ("$q-reference-$k.md", "$q-stage-$(k + 1).md") if !isempty(release_file(item, f))]
    isempty(files) && return (files = String[], how = "none")
    staff = wb_staff(t, W)
    if !isempty(staff)
        isempty(SCENARIOS) && error("The staff stand-in is scenario mode's alone.")   # never a hard reset outside it
        rel = slash(relpath(joinpath(P.dir, "released"), W))
        wb_git!(staff, "fetch", "--quiet", "origin")
        wb_git!(staff, "reset", "--quiet", "--hard", "origin/main")    # the stand-in's own clone: GitHub as it is
        for f in files
            to = joinpath(staff, split(rel, '/')..., f)
            mkpath(dirname(to))
            cp(release_file(item, f), to; force = true)
            wb_git!(staff, "add", "--", rel * "/" * f)
        end
        wb_git!(staff, "commit", "--quiet", "-m", "Release $item $q: reference $k" * (length(files) > 1 ? ", stage $(k + 1)" : ""))
        wb_git!(staff, "push", "--quiet", "origin", "main")
        return (files = files, how = "github")
    end
    mkpath(P.released)
    for f in files
        to = joinpath(P.released, f)
        isfile(to) || cp(release_file(item, f), to)
    end
    return (files = files, how = "copied")
end

gitpart(r) = r === nothing ? nothing :
    (ok = r.ok, kind = String(r.kind), error = r.error, note = r.note,
     commit = hasproperty(r, :commit) ? r.commit : "", pushed = hasproperty(r, :pushed) ? r.pushed : false,
     changed = hasproperty(r, :changed) ? r.changed : String[], paths = hasproperty(r, :paths) ? r.paths : String[])

# Submit stage k: the workbench's files and the script by name (Git.submit), a copy kept in
# submitted/ (the page's ✓, as /api/stage kept it), the stage recorded, then the release, then
# the dashboard's side of it: an update that brings released/ in. Every stage is gated, from the
# workbench and from the script's own Submit alike: a stage is sent only with its own work
# (wb_stage_missing), so a reference and the next stage never come back for an empty submit.
function wb_submit(t::Tool, item, q, k::Int)
    wb_valid(item, q) || return (ok = false, reason = "Not an agent question.")
    d = wb_qdef(item, q)
    d === nothing && return (ok = false, reason = "$item $q is not an agent question.")
    P = wb_paths(t, item, q)
    isfile(P.script) || return (ok = false, reason = "Start the question first: its script is not in $(item_shown(t, item, "")) yet.")
    n = Int(get(d, :stages, 1))
    rec = wb_record(P.record)
    st = wb_stage(P, q, n, rec)
    st.done && return (ok = false, reason = "Every stage of this question has been submitted.")
    k == st.next || return (ok = false, reason = "Stage $(st.next) is the one to submit now.")
    st.waiting && return (ok = false, reason = "Stage $k is submitted; its release has not arrived yet.")
    miss = wb_stage_missing(t, P, item, q, k, rec)
    where_ = " Do it in $(String(get(d, :short, uppercase(q)))) workbench (in the assignment's top bar), then submit stage $k again."
    isempty(miss) || return (ok = false, missing = miss,
        reason = (k == 1 ? "Stage 1 is the model, committed before the data: " : "Stage $k is sent with its own work: ") * join(miss, " ") * where_)
    W = wb_work_root(t)
    isempty(W) && (W = wb_scenario_repo!(t))
    stamp = Dates.format(now(), "yyyy-mm-dd_HHMMSS")
    mkpath(joinpath(P.dir, "submitted"))
    cp(P.script, joinpath(P.dir, "submitted", "$stamp-$(P.stem)-stage$k.jl"); force = true)
    # The stage goes into the record before the commit, so the commit carries when it was sent;
    # what git made of it is added after.
    entry = Dict{String,Any}("k" => k, "at" => wb_now())
    push!(rec["stages"], entry)
    wb_save_record(P.record, rec)
    paths = [p for p in (P.script, P.mine, P.claude, P.record) if isfile(p)]
    entry["files"] = [basename(p) for p in paths]
    label = wb_title(item, q)
    g = isempty(W) ? nothing : Git.submit(W, [slash(relpath(p, W)) for p in paths]; message = "$label: stage $k")
    sentok = g === nothing || g.ok
    entry["commit"] = g === nothing ? "" : g.commit
    entry["pushed"] = g !== nothing && g.pushed
    entry["kind"] = g === nothing ? "not_a_repo" : String(g.kind)
    wb_save_record(P.record, rec)
    rel = !sentok ? (files = String[], how = "held") : try
        wb_release!(t, W, P, item, q, k)
    catch e
        println("Workbench: the release of $item $q stage $k failed: ", sprint(showerror, e))
        (files = String[], how = "failed")
    end
    up = (!isempty(W) && rel.how == "github") ? Git.update(W) : nothing
    arrived = [f for f in rel.files if isfile(joinpath(P.released, f))]
    return (ok = sentok, stage = k, at = Dates.format(now(), "HH:MM"), released = arrived, release = rel.how,
            repo = !isempty(W), git = gitpart(g), update = gitpart(up),
            reason = sentok ? "" : g.error)
end

# ---------- the checks: a prediction saved first, then the run, then the verdict ----------
function wb_predict(t::Tool, item, q, k::Int, text)
    wb_valid(item, q) && 1 <= k <= WB_CHECKS || return (ok = false, reason = "No such check.")
    P = wb_paths(t, item, q)
    s = oneline(text)
    lowercase(rstrip(s, '.')) in WB_PLACEHOLDERS && return (ok = false, reason = "Write the prediction itself: what the check will show, before it runs.")
    rec = wb_record(P.record)
    wb_ran(rec, k) && return (ok = false, reason = "Check $k has run: its prediction stays as it was saved before the run.")
    st = wb_read_mine(P.mine)
    st["checks"][k]["prediction"] = s
    wb_write_mine(P.mine, st, item, q)
    rec["checks"][string(k)] = Dict{String,Any}("prediction" => s, "predicted_at" => wb_now())
    wb_save_record(P.record, rec)
    return (ok = true, k = k, predicted_at = rec["checks"][string(k)]["predicted_at"])
end

errline(e) = e === nothing ? nothing : string(hasproperty(e, :line) && e.line > 0 ? "line $(e.line): " : "", hasproperty(e, :simple) ? e.simple : string(e))
geterr(r) = r isa NamedTuple && hasproperty(r, :error) ? r.error : nothing

function wb_run_check(t::Tool, item, q, k::Int)
    wb_valid(item, q) && 1 <= k <= WB_CHECKS || return (ok = false, reason = "No such check.")
    P = wb_paths(t, item, q)
    rec = wb_record(P.record)
    c = get(rec["checks"], string(k), nothing)
    (c === nothing || isempty(strip(string(get(c, "prediction", ""))))) &&
        return (ok = false, reason = "Save check $k's prediction first: its result is shown only after the prediction is saved.")
    if wb_settled(rec, k)
        return (ok = true, k = k, again = true, result = c["result"], error = nothing, ran_at = c["ran_at"], predicted_at = c["predicted_at"])
    end
    st = wb_read_mine(P.mine)
    code = strip(st["checks"][k]["run"])
    isempty(code) && return (ok = false, reason = "Write what check $k runs: a Julia expression evaluated after the script runs, such as ct(5).")
    isfile(P.script) || return (ok = false, reason = "The question's script is not there.")
    s = session!(t, P.script)
    text = read(P.script, String)
    r = ask(s, (:run, text, s.path, 0, 0, true, named(s, text, "blocks")))
    e = geterr(r.result)
    result, err = nothing, nothing
    if e !== nothing
        err = "The script stops at " * errline(e)
    else
        v = ask(s, (:eval, String(code), text, named(s, text, "blocks")))
        ev = geterr(v.result)
        ev === nothing ? (result = string(something(get(v.result, :value, nothing), "nothing"))) :
                         (err = "The check's expression stops: " * errline(ev))
    end
    c["run"] = String(code)
    c["ran_at"] = wb_now()
    c["result"] = result
    c["error"] = err
    wb_save_record(P.record, rec)
    return (ok = true, k = k, again = false, result = result, error = err, ran_at = c["ran_at"], predicted_at = c["predicted_at"])
end

# The student's sections, saved as typed. A prediction is set only by wb_predict; once a check
# has run, its name, what it tests and what it runs stay as they ran, and its verdict may be set.
function wb_save(t::Tool, item, q, f)
    wb_valid(item, q) || return (ok = false, reason = "Not an agent question.")
    P = wb_paths(t, item, q)
    old = wb_read_mine(P.mine)
    rec = wb_record(P.record)
    st = wb_blank()
    for key in ("name", "base", "kind", "relation", "concept")
        st[key] = String(something(get(f, Symbol(key), nothing), old[key]))
    end
    st["kind"] in WB_KINDS || (st["kind"] = "")
    fcs = get(f, :checks, nothing)
    for k in 1:WB_CHECKS
        o, n = old["checks"][k], (fcs !== nothing && length(fcs) >= k ? fcs[k] : nothing)
        c = st["checks"][k]
        c["prediction"] = o["prediction"]
        for key in ("name", "tests", "run")
            c[key] = wb_settled(rec, k) || n === nothing ? o[key] : String(something(get(n, Symbol(key), nothing), o[key]))
        end
        v = n === nothing ? o["verdict"] : String(something(get(n, :verdict, nothing), o["verdict"]))
        c["verdict"] = wb_settled(rec, k) && v in WB_VERDICTS ? v : ""
    end
    wb_write_mine(P.mine, st, item, q)
    return (ok = true, concept = wb_concept(st["concept"]), missing1 = wb_stage1_missing(st))
end

# Everything the workbench page shows; with update, first a fast-forward that brings a release.
function wb_state(t::Tool, item, q; update::Bool = false)
    wb_valid(item, q) || return (ok = false, reason = "Not an agent question.")
    d = wb_qdef(item, q)
    d === nothing && return (ok = false, reason = "$item $q is not an agent question.")
    P = wb_paths(t, item, q)
    W = wb_work_root(t)
    up = update && !isempty(W) ? Git.update(W) : nothing
    rec = wb_record(P.record)
    st = wb_read_mine(P.mine)
    concept = wb_concept(st["concept"])
    stext = isfile(P.script) ? read(P.script, String) : ""
    cells = wb_claudes(wb_cells(stext))
    rf(p) = relp(t, p)
    nine = WB_NINE
    if isdefined(@__MODULE__, :Homework)
        try
            x = Homework.nine_checks(lecture_root())
            x === nothing || (nine = x)
        catch
        end
    end
    return (ok = true, item = item, q = q, title = String(get(d, :title, q)), short = String(get(d, :short, q)),
            label = wb_title(item, q), started = isfile(P.script),
            files = (mine = rf(P.mine), claude = rf(P.claude), script = rf(P.script), record = rf(P.record)),
            mine = st, has_mine = isfile(P.mine), concept = concept, missing1 = wb_stage1_missing(st),
            claude = isfile(P.claude) ? (text = read(P.claude, String), mtime = mtime(P.claude)) : nothing,
            impl = (cells = cells, mtime = isfile(P.script) ? mtime(P.script) : 0.0, links = wb_links(concept, cells)),
            record = rec, released = wb_released(P, q), stage = wb_stage(P, q, Int(get(d, :stages, 1)), rec),
            repo = !isempty(W), update = gitpart(up), kinds = WB_KINDS, verdicts = WB_VERDICTS, nine = nine)
end

# Scenario mode only: the use-case scripts stand in for Claude Code, writing what the
# agent-question skill writes (Claude's file, and the script with its Claude's-draft cell),
# straight to disk as Claude Code does.
function wb_stand_in(t::Tool, item, q, body)
    isempty(SCENARIOS) && return (ok = false, reason = "Only in scenario mode.")
    wb_valid(item, q) || return (ok = false, reason = "Not an agent question.")
    P = wb_paths(t, item, q)
    c = get(body, :claude, nothing)
    c === nothing || write(P.claude, String(c))
    s = get(body, :script, nothing)
    s === nothing || write(P.script, String(s))
    return (ok = true,)
end

bstr(body, k, d = "") = body === nothing ? d : String(string(something(get(body, k, nothing), d)))
bint(body, k) = (v = body === nothing ? nothing : get(body, k, nothing); v isa Integer ? Int(v) : something(tryparse(Int, string(something(v, ""))), 0))

route!("/api/workbench/state", (t, req, body) -> wb_state(t, bstr(body, :item), bstr(body, :q); update = body !== nothing && get(body, :update, false) === true))
route!("/api/workbench/save", (t, req, body) -> wb_save(t, bstr(body, :item), bstr(body, :q), something(get(body, :fields, nothing), Dict())))
route!("/api/workbench/predict", (t, req, body) -> wb_predict(t, bstr(body, :item), bstr(body, :q), bint(body, :k), bstr(body, :text)))
route!("/api/workbench/run-check", (t, req, body) -> wb_run_check(t, bstr(body, :item), bstr(body, :q), bint(body, :k)))
route!("/api/workbench/submit", (t, req, body) -> wb_submit(t, bstr(body, :item), bstr(body, :q), bint(body, :stage)))
route!("/api/workbench/stand-in", (t, req, body) -> wb_stand_in(t, bstr(body, :item), bstr(body, :q), body))
# The script's own "Submit stage k" (the Problem panel's agent question) goes the same way, so
# both Submits send the workbench's files and read the release the same way; it keeps
# /api/stage's answer (ok, released, at) and adds git. The same gates hold here (the TA's trial:
# three one-line submits through this route released every stage); the page shows a refusal's
# reason. Only the question's own script submits it.
route!("/api/stage", (t, req, body) -> begin
    s = tab(t, body)
    s === nothing && return json((ok = false,); status = 404)
    item, q = bstr(body, :item), bstr(body, :q)
    wb_valid(item, q) && normpath(s.path) == normpath(wb_paths(t, item, q).script) ||
        return (ok = false, reason = "Submit a stage from the question's own script, $(item_shown(t, item, "$item-$q.jl")).")
    save_text(s, bstr(body, :text); force = true)
    return wb_submit(t, item, q, bint(body, :stage))
end)

# ---------- the link: one tool for Claude Code at the workbench ----------
# What the agent-question skill reads first: which files are whose, the stage released, the
# student's concept with its constraint names and assumption letters to keep, and what Claude
# may write. Reading only. The registry refuses it below reach 2 and answers "closed" once every
# stage is submitted (the page's T453.link.setClosed); an agent question's script is reach 5.
# The workbench reports its script as the one in front (assets/features/workbench.js), so the
# reach and this tool follow the question while the workbench is shown.
function wb_link_tool(ctx::Link.Ctx, args)
    out = Link.base_answer("workbench", ctx)
    p = isempty(ctx.script) ? "" : Link.resolve(ctx.root, ctx.script)
    m = isempty(p) ? nothing : match(r"[\\/]work[\\/]([a-z0-9]+)[\\/]\1-([a-z0-9]+)\.jl$", p)
    (m === nothing || wb_qdef(String(m[1]), String(m[2])) === nothing) &&
        return Link.failure("workbench", ctx, "The script open in the dashboard is not an agent question's. Ask the student to open the agent question (its workbench or its script) in the dashboard.")
    item, q = String(m[1]), String(m[2])
    dir = dirname(p)
    P = (dir = dir, stem = "$item-$q", script = p, mine = joinpath(dir, "$item-$q.md"), claude = joinpath(dir, "$item-$q-claude.md"),
         record = joinpath(dir, "$item-$q-checks.json"), released = joinpath(dir, "released"))
    d = wb_qdef(item, q)
    rec = wb_record(P.record)
    st = wb_read_mine(P.mine)
    c = wb_concept(st["concept"])
    sg = wb_stage(P, q, Int(get(d, :stages, 1)), rec)
    rp(x) = Link.relpath_shown(ctx, x)
    io = IOBuffer()
    println(io, "Agent question: ", wb_title(item, q), ", ", get(d, :title, ""), ". Stage ", sg.done ? "all $(sg.n) submitted" : "$(sg.next) of $(sg.n)", ".")
    println(io, "The student's own words (read only; never edit): ", rp(P.mine))
    println(io, "Claude's draft, formulation and questions (write here): ", rp(P.claude))
    println(io, "The script (write the implementation only in cells titled \"... (Claude's draft)\"): ", rp(P.script))
    println(io, "The dashboard's record (never edit): ", rp(P.record))
    println(io, "\nKeep these names and letters in the formulation and the implementation:")
    for x in c.constraints
        println(io, "- constraint ($(x.letter)) ", isempty(x.name) ? "(unnamed: ask the student to name it)" : x.name)
    end
    for a in c.assumptions
        println(io, "- assumption ($(a.letter)): tag the line that checks it with a comment `# assumption ($(a.letter))`")
    end
    isempty(c.problems) || println(io, "\nThe concept is not complete yet: ", join(c.problems, " "), " Ask the student; do not complete it.")
    println(io, "\nThe concept, as the student wrote it:\n", isempty(st["concept"]) ? "(not written yet)" : st["concept"])
    println(io, "\nReleased so far:")
    for r in wb_released(P, q)
        println(io, "\n--- ", r.ref ? "Reference for stage $(r.k)" : "Stage $(r.k)", " ---\n", strip(r.md))
    end
    out["message"] = "The agent question's workbench in the ISE 453 dashboard."
    out["text"] = String(take!(io))
    return out
end
Link.register_tool!("workbench",
    "The agent question's workbench in the ISE 453 course dashboard: which files are the student's (never edit) and which are " *
    "Claude's to write, the stage released, the student's concept with the constraint names and assumption letters the " *
    "formulation and implementation must keep, and the released stages' text. Call it before drafting. Refused where the " *
    "AI reach is below 2; closed once every stage is submitted.",
    Link.obj(Dict{String,Any}()), wb_link_tool; needs = 2)
