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
wb_now() = Dates.format(now(), "yyyy-mm-ddTHH:MM:SS")
oneline(s) = strip(replace(String(s), r"\s*\r?\n\s*" => " "))

# The files of a workbench, laid out beside its script: <stem>.md (the student's), <stem>-claude.md,
# <stem>-checks.json, released/. The prefix names the released files (<prefix>-stage-<k>.md).
function wb_layout(script, prefix)
    dir = dirname(script)
    stem = splitext(basename(script))[1]
    return (dir = dir, stem = stem, prefix = String(prefix), script = script, mine = joinpath(dir, stem * ".md"),
            claude = joinpath(dir, stem * "-claude.md"), record = joinpath(dir, stem * "-checks.json"),
            released = joinpath(dir, "released"))
end

# ---------- hosts: what differs between the workbench's uses (docs/workbench.md, "Adding a host") ----------
# A workbench is (host, key). The core below takes a host and a key and never names a use. A host
# supplies, by dispatch on its type:
#   wb_key_valid(h, key)           whether the key is well formed
#   wb_name(h)                     the host's name on the wire ("hw")
#   wb_def(t, h, key)              nothing, or (title, short, label, stages, checks, bases)
#   wb_paths(t, h, key)            the files (wb_layout), with the released files' prefix
#   wb_prefix(t, h, key)           that prefix, from the key alone
#   wb_open!(t, h, key)            what is released when the workbench is first opened (default: none)
#   wb_claim(h, opts)              nothing, or (members, refused): the group a submission is sent for
#   wb_start_script(t, h, key)     stage 2's baseline script, or ""
#   wb_release_file(t, h, key, f)  the source of a released file, or ""
#   wb_release_mode(h)             :staff (the release arrives after the push) or :local
#   wb_where(h, def)               the refusal's "Do it in ..." clause
#   wb_unstarted(t, h, key)        the refusal when the script is not there yet
#   wb_noun(h), wb_what(h)         "question" / "activity", and the link tool's name for the use
#   wb_nodef(h, key)               the refusal when the key has no workbench
#   wb_group(t, h, key)            the group's size the activity allows (1: an individual's)
#   wb_headline(h, d)              the link tool's first words
#   wb_match_script(t, h, path)    the key, when the path is this host's script, else nothing
#   wb_submit_extra(t, h, key, P, k, claim, stamp)   extra paths sent with a submission
#   wb_answer(h, key)              extra fields the wire answers carry (beyond host and key)
abstract type WbHost end
struct HwHost <: WbHost end
struct IcaHost <: WbHost end
const WB_HOSTS = Dict{String,WbHost}("hw" => HwHost(), "ica" => IcaHost())
const WB_ORDER = ["hw", "ica"]          # the order hosts are tried in, where a script is matched
wb_open!(t, ::WbHost, key) = nothing
wb_claim(::WbHost, opts) = nothing
wb_answer(::WbHost, key) = NamedTuple()

# The host and key a request body names; no host with an item and q means homework.
function wb_ident(body)
    name, key = bstr(body, :host), bstr(body, :key)
    isempty(name) && (name = "hw"; isempty(key) && (key = bstr(body, :item) * "/" * bstr(body, :q)))
    return get(WB_HOSTS, name, nothing), key
end
wb_ok(h, key) = h isa WbHost && wb_key_valid(h, key)
wb_tag(h, key, r) = r isa NamedTuple ? merge(r, wb_answer(h, key), (host = wb_name(h), key = key)) : r

# ---------- the homework host (hw): key "<item>/<q>", an agent question of work.json ----------
wb_name(::HwHost) = "hw"
function wb_hw_key(key)
    m = match(r"^([a-z0-9]+)/([a-z0-9]+)$", key)
    return m === nothing ? nothing : (String(m[1]), String(m[2]))
end
wb_key_valid(::HwHost, key) = wb_hw_key(key) !== nothing
wb_answer(::HwHost, key) = (k = wb_hw_key(key); k === nothing ? NamedTuple() : (item = k[1], q = k[2]))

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

function wb_title(item, q)
    d = wb_qdef(item, q)
    short = d === nothing ? uppercase(q) : String(get(d, :short, uppercase(q)))
    label = replace(uppercase(item), r"^([A-Z]+)(\d+)$" => s"\1 \2")
    return "$label, $short"
end

function wb_def(t, h::HwHost, key)
    k = wb_hw_key(key)
    k === nothing && return nothing
    d = wb_qdef(k...)
    d === nothing && return nothing
    return (title = String(get(d, :title, k[2])), short = String(get(d, :short, k[2])), label = wb_title(k...),
            stages = Int(get(d, :stages, 1)), checks = WB_CHECKS, bases = nothing)
end
function wb_paths(t::Tool, h::HwHost, key)
    item, q = wb_hw_key(key)
    return wb_layout(item_path(t, item, "$item-$q.jl"), q)
end
wb_prefix(t, ::HwHost, key) = wb_hw_key(key)[2]
wb_start_script(t::Tool, ::HwHost, key) = course_script(t, wb_hw_key(key)...)
wb_release_file(t, ::HwHost, key, f) = release_file(wb_hw_key(key)[1], f)
wb_release_mode(::HwHost) = :staff
wb_where(::HwHost, def) = "Do it in $(def.short) workbench (in the assignment's top bar)"
wb_unstarted(t, ::HwHost, key) = "Start the question first: its script is not in $(item_shown(t, wb_hw_key(key)[1], "")) yet."
function wb_match_script(t, ::HwHost, path)
    m = match(r"[\\/]work[\\/]([a-z0-9]+)[\\/]\1-([a-z0-9]+)\.jl$", path)
    (m === nothing || wb_qdef(String(m[1]), String(m[2])) === nothing) && return nothing
    return String(m[1]) * "/" * String(m[2])
end
wb_submit_extra(t, ::HwHost, key, P, k, claim, stamp) = String[]
wb_noun(::HwHost) = "question"
wb_what(::HwHost) = "agent question"
wb_nodef(::HwHost, key) = "$(replace(key, "/" => " ")) is not an agent question."
wb_group(t, ::HwHost, key) = 1
wb_ai(t, ::HwHost, key) = ""
wb_headline(::HwHost, d) = "Agent question: $(d.label), $(d.title)."

# ---------- the in-class host (ica): key = the student's activity script, relative to the course root ----------
# An activity whose course copy's header has "#! workbench: <n>" (n stages) is a workbench: its files
# sit in the script's own folder, its stages come from the course copy's folder, and a stage opens
# when the one before is submitted (:local; no staff release, no clock).
wb_name(::IcaHost) = "ica"
wb_key_valid(::IcaHost, key) = endswith(key, ".jl") && !occursin("..", key) && !startswith(key, "/") &&
                               !occursin('\\', key) && !occursin(':', key)
wb_ica_script(t, key) = joinpath(t.root, split(key, '/')...)
wb_ica_copy(t, key) = link_course_copy(t, wb_ica_script(t, key))

# The course copy's header, or nothing where the key is no activity with a workbench.
function wb_ica_header(t, key)
    src = wb_ica_copy(t, key)
    isempty(src) && return nothing
    h = Link.header(read(src, String))
    n = tryparse(Int, get(h, "workbench", ""))
    return n !== nothing && 1 <= n <= 9 ? (src = src, h = h, n = n) : nothing
end
function wb_def(t, ::IcaHost, key)
    x = wb_ica_header(t, key)
    x === nothing && return nothing
    title = get(x.h, "title", ""); title = isempty(title) ? splitext(basename(key))[1] : title
    checks = clamp(something(tryparse(Int, get(x.h, "checks", "")), 3), 1, 3)
    return (title = title, short = title, label = title, stages = x.n, checks = checks,
            bases = String[m.match for m in eachmatch(r"\d+\.\d+", get(x.h, "lecture", ""))])
end
# The released files are named after the script, not after its header's `#! id:`: the course's
# release names an activity's files together from course.json's path (ica12.jl, ica12-stage-1.md),
# so a header id that differs from the file's name must not hide the stages.
wb_prefix(t, ::IcaHost, key) = splitext(basename(key))[1]
wb_paths(t::Tool, h::IcaHost, key) = wb_layout(wb_ica_script(t, key), wb_prefix(t, h, key))
wb_start_script(t::Tool, ::IcaHost, key) = wb_ica_copy(t, key)
function wb_release_file(t, ::IcaHost, key, f)
    src = wb_ica_copy(t, key)
    isempty(src) && return ""
    p = joinpath(dirname(src), f)
    return isfile(p) ? p : ""
end
wb_release_mode(::IcaHost) = :local
wb_where(::IcaHost, def) = "Do it in the activity's workbench (In class)"
wb_noun(::IcaHost) = "activity"
wb_what(::IcaHost) = "in-class activity"
wb_nodef(::IcaHost, key) = "$key has no workbench."
wb_headline(::IcaHost, d) = "In-class activity: $(d.title)."
wb_ai(t, ::IcaHost, key) = (x = wb_ica_header(t, key); x === nothing ? "" : lowercase(get(x.h, "ai", "")))
function wb_group(t, ::IcaHost, key)
    x = wb_ica_header(t, key)
    return x === nothing ? 1 : max(1, something(tryparse(Int, get(x.h, "group", "")), 1))
end
wb_unstarted(t, ::IcaHost, key) = "The activity is not released yet: its script is not in the course folder."
function wb_match_script(t, ::IcaHost, path)
    t === nothing && return nothing
    r = relpath(normpath(path), normpath(t.root))
    (startswith(r, "..") || isabspath(r)) && return nothing
    key = replace(r, '\\' => '/')
    return wb_key_valid(IcaHost(), key) && wb_def(t, IcaHost(), key) !== nothing ? key : nothing
end

# Stage 1 is released when the workbench is first opened: copied beside the student's script, once.
function wb_open!(t::Tool, h::IcaHost, key)
    P = wb_paths(t, h, key)
    isfile(P.script) || return nothing
    f = "$(P.prefix)-stage-1.md"
    to = joinpath(P.released, f)
    src = wb_release_file(t, h, key, f)
    (isfile(to) || isempty(src)) && return nothing
    mkpath(P.released)
    cp(src, to)
    return nothing
end

# A group's claim, as /api/submit reads it: each account normalized, a refused one kept apart.
function wb_claim(::IcaHost, opts)
    c = opts === nothing ? nothing : get(opts, :claim, nothing)
    c === nothing && return nothing
    members, refused = String[], String[]
    for x in c
        a = account(x)
        isempty(strip(String(x))) && continue
        isempty(a) ? push!(refused, String(x)) : (a in members || push!(members, a))
    end
    return (members = members, refused = refused)
end

wb_results_file(P, stamp, k) = joinpath(P.dir, "submitted", "$stamp-$(P.prefix)-stage$k-results.json")
# The one note a Submit shows for a results name the script never defined ("" when none, or no file).
function wb_results_note(P, stamp, k)
    f = wb_results_file(P, stamp, k)
    isfile(f) || return ""
    return try results_note(collect(String, JSON3.read(read(f, String)).missing)) catch; "" end
end

# What Submit sends beyond the files: the script run fresh (its figures as PNGs, the AI conversation,
# as /api/submit does), and the claim file when the group is named.
function wb_submit_extra(t, ::IcaHost, key, P, k, claim, stamp)
    out = String[]
    try
        s = session!(t, P.script)
        text = read(P.script, String)
        r = ask(s, (:run, text, s.path, 0, 0, true, named(s, text, "blocks")))
        write_figures!(s, r.result)
        record_figures!(s.path, r.result)
        write_ai!(t, s)
        fd = figures_dir(s)
        isdir(fd) && any(f -> endswith(f, ".png"), readdir(fd)) && push!(out, fd)
        push!(out, ai_file(s))
        # The Live view's values, from this same fresh run (only when the header has `#! results:`).
        mkpath(joinpath(P.dir, "submitted"))
        rf = write_results!(wb_results_file(P, stamp, k), P.prefix, k, r.result)
        rf === nothing || push!(out, rf)
    catch e
        println("Workbench: the fresh run of $key for stage $k failed: ", sprint(showerror, e))
    end
    if claim !== nothing
        f = joinpath(P.dir, "submitted", "$stamp-$(P.prefix)-stage$k-claim.json")
        open(f, "w") do io
            JSON3.write(io, (activity = P.prefix, stage = k, members = claim.members, at = wb_now()))
        end
        push!(out, f)
    end
    return out
end

# ---------- the student's file: written from fields, read back by its fixed layout ----------
wb_blank_check() = Dict{String,Any}("name" => "", "tests" => "", "run" => "", "prediction" => "", "verdict" => "")
wb_blank(n::Int = WB_CHECKS) = Dict{String,Any}("name" => "", "base" => "", "kind" => "", "relation" => "", "concept" => "",
                                                "checks" => [wb_blank_check() for _ in 1:n])

function wb_write_mine(path, st, label)
    io = IOBuffer()
    stem = splitext(basename(path))[1]
    println(io, "# ", label, ": the student's own words\n")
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

function wb_read_mine(path, n::Int = WB_CHECKS)
    st = wb_blank(n)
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
            k > n && break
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
function wb_stage_missing(t::Tool, h, key, def, P, k, rec)
    st = wb_read_mine(P.mine, def.checks)
    k == 1 && return wb_stage1_missing(st)
    out = String[]
    m1 = wb_stage1_missing(st)
    isempty(m1) || push!(out, "The model sent with stage 1 is no longer whole: " * join(m1, " "))
    script = isfile(P.script) ? read(P.script, String) : ""
    prev = wb_stage_copy(P, k - 1)
    start = wb_start_script(t, h, key)
    before = prev !== nothing ? read(prev, String) : isempty(start) ? "" : read(start, String)
    code_lines(script) == code_lines(before) &&
        push!(out, "The script's code is as it was sent with stage $(k - 1): stage $k's own work goes into it first " *
                   "(what the stage asks, computed and run).")
    s1 = [string(get(s, "at", "")) for s in rec["stages"] if get(s, "k", 0) == 1]
    since = isempty(s1) ? "" : minimum(s1)
    done = Int[]
    for j in 1:def.checks
        wb_settled(rec, j) || continue
        c = rec["checks"][string(j)]
        p, r = string(something(get(c, "predicted_at", ""), "")), string(something(get(c, "ran_at", ""), ""))
        (!isempty(p) && p <= r && r >= since && strip(st["checks"][j]["verdict"]) in WB_VERDICTS) && push!(done, j)
    end
    need = min(k, def.checks)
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
function wb_released(P)
    isdir(P.released) || return Any[]
    out = Any[]
    for f in readdir(P.released)
        m = match(Regex("^" * P.prefix * "-(stage|reference)-(\\d+)\\.md\$"), f)
        m === nothing && continue
        push!(out, (name = f, ref = m[1] == "reference", k = parse(Int, m[2]), md = read(joinpath(P.released, f), String)))
    end
    return sort!(out; by = x -> 2x.k + (x.ref ? 1 : 0))
end
function wb_stage(h, P, n, rec)
    rel = wb_released(P)
    stages = count(x -> !x.ref, rel)
    refs = count(x -> x.ref, rel)
    sent = sort(unique([Int(s["k"]) for s in rec["stages"]]))
    if wb_release_mode(h) == :local
        # Progress is by what was sent: the release is local and never waits.
        i = findfirst(k -> !(k in sent), 1:n)
        return (n = n, stages = stages, refs = refs, next = i === nothing ? n : i, done = i === nothing,
                sent = sent, waiting = false)
    end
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
function wb_release!(t::Tool, h, key, W, P, k)
    src(f) = wb_release_file(t, h, key, f)
    files = [f for f in ("$(P.prefix)-reference-$k.md", "$(P.prefix)-stage-$(k + 1).md") if !isempty(src(f))]
    isempty(files) && return (files = String[], how = "none")
    if wb_release_mode(h) == :local         # copied beside the student's files, never over one there
        mkpath(P.released)
        for f in files
            to = joinpath(P.released, f)
            isfile(to) || cp(src(f), to)
        end
        return (files = files, how = "local")
    end
    wb_release_mode(h) == :staff || error("No release for the $(wb_release_mode(h)) mode.")
    staff = wb_staff(t, W)
    if !isempty(staff)
        isempty(SCENARIOS) && error("The staff stand-in is scenario mode's alone.")   # never a hard reset outside it
        rel = slash(relpath(joinpath(P.dir, "released"), W))
        wb_git!(staff, "fetch", "--quiet", "origin")
        wb_git!(staff, "reset", "--quiet", "--hard", "origin/main")    # the stand-in's own clone: GitHub as it is
        for f in files
            to = joinpath(staff, split(rel, '/')..., f)
            mkpath(dirname(to))
            cp(src(f), to; force = true)
            wb_git!(staff, "add", "--", rel * "/" * f)
        end
        wb_git!(staff, "commit", "--quiet", "-m", "Release $(replace(key, "/" => " ")): reference $k" * (length(files) > 1 ? ", stage $(k + 1)" : ""))
        wb_git!(staff, "push", "--quiet", "origin", "main")
        return (files = files, how = "github")
    end
    mkpath(P.released)
    for f in files
        to = joinpath(P.released, f)
        isfile(to) || cp(src(f), to)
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
function wb_submit(t::Tool, h, key, k::Int; opts = nothing)
    wb_ok(h, key) || return (ok = false, reason = "Not an agent question.")
    d = wb_def(t, h, key)
    d === nothing && return (ok = false, reason = wb_nodef(h, key))
    P = wb_paths(t, h, key)
    wb_open!(t, h, key)
    isfile(P.script) || return (ok = false, reason = wb_unstarted(t, h, key))
    rec = wb_record(P.record)
    st = wb_stage(h, P, d.stages, rec)
    st.done && return (ok = false, reason = "Every stage of this $(wb_noun(h)) has been submitted.")
    k == st.next || return (ok = false, reason = "Stage $(st.next) is the one to submit now.")
    st.waiting && return (ok = false, reason = "Stage $k is submitted; its release has not arrived yet.")
    miss = wb_stage_missing(t, h, key, d, P, k, rec)
    where_ = " $(wb_where(h, d)), then submit stage $k again."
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
    claim = wb_claim(h, opts)
    paths = [p for p in vcat([P.script, P.mine, P.claude, P.record], wb_submit_extra(t, h, key, P, k, claim, stamp)) if ispath(p)]
    entry["files"] = [basename(p) for p in paths]
    g = isempty(W) ? nothing : Git.submit(W, [slash(relpath(p, W)) for p in paths];
                                          message = "$(d.label): stage $k" * (claim === nothing ? "" : " for the group"))
    local_ = wb_release_mode(h) == :local
    # A local release opens the next stage once the work is committed, pushed or not: the push goes
    # with the next Submit.
    sentok = g === nothing || g.ok || (local_ && g.committed)
    entry["commit"] = g === nothing ? "" : g.commit
    entry["pushed"] = g !== nothing && g.pushed
    entry["kind"] = g === nothing ? "not_a_repo" : String(g.kind)
    # Progress here is by what was sent: a stage that was not committed is not recorded as sent.
    sentok || !local_ || filter!(s -> s !== entry, rec["stages"])
    wb_save_record(P.record, rec)
    rel = !sentok ? (files = String[], how = "held") : try
        wb_release!(t, h, key, W, P, k)
    catch e
        println("Workbench: the release of $(replace(key, "/" => " ")) stage $k failed: ", sprint(showerror, e))
        (files = String[], how = "failed")
    end
    up = (!isempty(W) && rel.how == "github") ? Git.update(W) : nothing
    arrived = [f for f in rel.files if isfile(joinpath(P.released, f))]
    ans = (ok = sentok, stage = k, at = Dates.format(now(), "HH:MM"), released = arrived, release = rel.how,
           repo = !isempty(W), git = gitpart(g), update = gitpart(up),
           reason = sentok ? "" : g.error, results_note = wb_results_note(P, stamp, k))
    return claim === nothing ? ans : merge(ans, claim)
end

# ---------- the checks: a prediction saved first, then the run, then the verdict ----------
function wb_predict(t::Tool, h, key, k::Int, text)
    d = wb_ok(h, key) ? wb_def(t, h, key) : nothing
    d !== nothing && 1 <= k <= d.checks || return (ok = false, reason = "No such check.")
    P = wb_paths(t, h, key)
    wb_open!(t, h, key)
    s = oneline(text)
    lowercase(rstrip(s, '.')) in WB_PLACEHOLDERS && return (ok = false, reason = "Write the prediction itself: what the check will show, before it runs.")
    rec = wb_record(P.record)
    wb_ran(rec, k) && return (ok = false, reason = "Check $k has run: its prediction stays as it was saved before the run.")
    st = wb_read_mine(P.mine, d.checks)
    st["checks"][k]["prediction"] = s
    wb_write_mine(P.mine, st, d.label)
    rec["checks"][string(k)] = Dict{String,Any}("prediction" => s, "predicted_at" => wb_now())
    wb_save_record(P.record, rec)
    return (ok = true, k = k, predicted_at = rec["checks"][string(k)]["predicted_at"])
end

errline(e) = e === nothing ? nothing : string(hasproperty(e, :line) && e.line > 0 ? "line $(e.line): " : "", hasproperty(e, :simple) ? e.simple : string(e))
geterr(r) = r isa NamedTuple && hasproperty(r, :error) ? r.error : nothing

function wb_run_check(t::Tool, h, key, k::Int)
    d = wb_ok(h, key) ? wb_def(t, h, key) : nothing
    d !== nothing && 1 <= k <= d.checks || return (ok = false, reason = "No such check.")
    P = wb_paths(t, h, key)
    wb_open!(t, h, key)
    rec = wb_record(P.record)
    c = get(rec["checks"], string(k), nothing)
    (c === nothing || isempty(strip(string(get(c, "prediction", ""))))) &&
        return (ok = false, reason = "Save check $k's prediction first: its result is shown only after the prediction is saved.")
    if wb_settled(rec, k)
        return (ok = true, k = k, again = true, result = c["result"], error = nothing, ran_at = c["ran_at"], predicted_at = c["predicted_at"])
    end
    st = wb_read_mine(P.mine, d.checks)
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
function wb_save(t::Tool, h, key, f)
    d = wb_ok(h, key) ? wb_def(t, h, key) : nothing
    d === nothing && return (ok = false, reason = "Not an agent question.")
    P = wb_paths(t, h, key)
    wb_open!(t, h, key)
    old = wb_read_mine(P.mine, d.checks)
    rec = wb_record(P.record)
    st = wb_blank(d.checks)
    for key in ("name", "base", "kind", "relation", "concept")
        st[key] = String(something(get(f, Symbol(key), nothing), old[key]))
    end
    st["kind"] in WB_KINDS || (st["kind"] = "")
    fcs = get(f, :checks, nothing)
    for k in 1:d.checks
        o, n = old["checks"][k], (fcs !== nothing && length(fcs) >= k ? fcs[k] : nothing)
        c = st["checks"][k]
        c["prediction"] = o["prediction"]
        for key in ("name", "tests", "run")
            c[key] = wb_settled(rec, k) || n === nothing ? o[key] : String(something(get(n, Symbol(key), nothing), o[key]))
        end
        v = n === nothing ? o["verdict"] : String(something(get(n, :verdict, nothing), o["verdict"]))
        c["verdict"] = wb_settled(rec, k) && v in WB_VERDICTS ? v : ""
    end
    wb_write_mine(P.mine, st, d.label)
    return (ok = true, concept = wb_concept(st["concept"]), missing1 = wb_stage1_missing(st))
end

# Everything the workbench page shows; with update, first a fast-forward that brings a release.
function wb_state(t::Tool, h, key; update::Bool = false)
    wb_ok(h, key) || return (ok = false, reason = "Not an agent question.")
    d = wb_def(t, h, key)
    d === nothing && return (ok = false, reason = wb_nodef(h, key))
    P = wb_paths(t, h, key)
    wb_open!(t, h, key)
    W = wb_work_root(t)
    up = update && !isempty(W) ? Git.update(W) : nothing
    rec = wb_record(P.record)
    st = wb_read_mine(P.mine, d.checks)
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
    return (ok = true, title = d.title, short = d.short,
            label = d.label, started = isfile(P.script),
            files = (mine = rf(P.mine), claude = rf(P.claude), script = rf(P.script), record = rf(P.record)),
            mine = st, has_mine = isfile(P.mine), concept = concept, missing1 = wb_stage1_missing(st),
            claude = isfile(P.claude) ? (text = read(P.claude, String), mtime = mtime(P.claude)) : nothing,
            impl = (cells = cells, mtime = isfile(P.script) ? mtime(P.script) : 0.0, links = wb_links(concept, cells)),
            record = rec, released = wb_released(P), stage = wb_stage(h, P, d.stages, rec),
            repo = !isempty(W), update = gitpart(up), kinds = WB_KINDS, verdicts = WB_VERDICTS, nine = nine,
            checks = d.checks, bases = d.bases, prefix = P.prefix, group = wb_group(t, h, key), ai = wb_ai(t, h, key),
            why = isfile(P.script) ? "" : wb_unstarted(t, h, key))
end

# Scenario mode only: the use-case scripts stand in for Claude Code, writing what the
# agent-question skill writes (Claude's file, and the script with its Claude's-draft cell),
# straight to disk as Claude Code does.
function wb_stand_in(t::Tool, h, key, body)
    isempty(SCENARIOS) && return (ok = false, reason = "Only in scenario mode.")
    wb_ok(h, key) || return (ok = false, reason = "Not an agent question.")
    P = wb_paths(t, h, key)
    c = get(body, :claude, nothing)
    c === nothing || write(P.claude, String(c))
    s = get(body, :script, nothing)
    s === nothing || write(P.script, String(s))
    return (ok = true,)
end

bstr(body, k, d = "") = body === nothing ? d : String(string(something(get(body, k, nothing), d)))
bint(body, k) = (v = body === nothing ? nothing : get(body, k, nothing); v isa Integer ? Int(v) : something(tryparse(Int, string(something(v, ""))), 0))

# Every body names its workbench by host and key; no host, with item and q, is homework's.
function wb_route(f)
    return (t, req, body) -> begin
        h, key = wb_ident(body)
        r = f(t, h, key, body)
        return h isa WbHost ? wb_tag(h, key, r) : r
    end
end
route!("/api/workbench/state", wb_route((t, h, key, body) -> wb_state(t, h, key; update = body !== nothing && get(body, :update, false) === true)))
route!("/api/workbench/save", wb_route((t, h, key, body) -> wb_save(t, h, key, something(get(body, :fields, nothing), Dict()))))
route!("/api/workbench/predict", wb_route((t, h, key, body) -> wb_predict(t, h, key, bint(body, :k), bstr(body, :text))))
route!("/api/workbench/run-check", wb_route((t, h, key, body) -> wb_run_check(t, h, key, bint(body, :k))))
route!("/api/workbench/submit", wb_route((t, h, key, body) -> wb_submit(t, h, key, bint(body, :stage); opts = body)))
route!("/api/workbench/stand-in", wb_route((t, h, key, body) -> wb_stand_in(t, h, key, body)))
# The script's own "Submit stage k" (the Problem panel's agent question) goes the same way, so
# both Submits send the workbench's files and read the release the same way; it keeps
# /api/stage's answer (ok, released, at) and adds git. The same gates hold here (the TA's trial:
# three one-line submits through this route released every stage); the page shows a refusal's
# reason. Only the question's own script submits it.
route!("/api/stage", (t, req, body) -> begin
    s = tab(t, body)
    s === nothing && return json((ok = false,); status = 404)
    item, q = bstr(body, :item), bstr(body, :q)
    h, key = WB_HOSTS["hw"], item * "/" * q
    wb_ok(h, key) && normpath(s.path) == normpath(wb_paths(t, h, key).script) ||
        return (ok = false, reason = "Submit a stage from the question's own script, $(item_shown(t, item, "$item-$q.jl")).")
    save_text(s, bstr(body, :text); force = true)
    return wb_submit(t, h, key, bint(body, :stage))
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
    t = LINK_TOOL[]
    h, key = nothing, nothing
    for name in WB_ORDER
        x = WB_HOSTS[name]
        k = isempty(p) ? nothing : wb_match_script(t, x, p)
        k === nothing || ((h, key) = (x, k); break)
    end
    d = h === nothing ? nothing : wb_def(t, h, key)
    d === nothing &&
        return Link.failure("workbench", ctx, "The script open in the dashboard is not an agent question's or a workbench activity's. Ask the student to open the agent question or the activity (its workbench or its script) in the dashboard.")
    P = wb_layout(p, wb_prefix(t, h, key))
    rec = wb_record(P.record)
    st = wb_read_mine(P.mine, d.checks)
    c = wb_concept(st["concept"])
    sg = wb_stage(h, P, d.stages, rec)
    rp(x) = Link.relpath_shown(ctx, x)
    io = IOBuffer()
    println(io, wb_headline(h, d), " Stage ", sg.done ? "all $(sg.n) submitted" : "$(sg.next) of $(sg.n)", ".")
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
    for r in wb_released(P)
        println(io, "\n--- ", r.ref ? "Reference for stage $(r.k)" : "Stage $(r.k)", " ---\n", strip(r.md))
    end
    out["message"] = "The $(wb_what(h))'s workbench in the ISE 453 dashboard."
    out["text"] = String(take!(io))
    return out
end
Link.register_tool!("workbench",
    "The workbench of an agent question or an in-class activity in the ISE 453 course dashboard: which files are the student's (never edit) and which are " *
    "Claude's to write, the stage released, the student's concept with the constraint names and assumption letters the " *
    "formulation and implementation must keep, and the released stages' text. Call it before drafting. Refused where the " *
    "AI reach is below 2; closed once every stage is submitted.",
    Link.obj(Dict{String,Any}()), wb_link_tool; needs = 2)
