#=
Homework: the mechanical checks a student runs before submitting a homework (use case W5, the
Check button, nb.check). In ISE 754 the /homework skill ran these checks in a Claude Code
conversation (skills/homework/SKILL.md v2, Step 5). Here the dashboard runs the deterministic ones
itself, on ISE 453's layout of a work item (the files Server.jl writes):

  (in the folder the work items are in: work/ in the sample, the repository's root in the course)
  work/<item>/<item>-<q>.jl            each question's script (start_work)
  work/<item>/<item>-<q>.md            the question's notes, when the student keeps any (optional)
  work/<item>/hand/<item>-<q>-<n>.*    photos of the hand work (add_photo)
  work/<item>/<item>-<q>-match.json    each hand step tied to a script line (/api/match)
  work/<item>/released/                what has been released (an agent question's stages)

A finding is (question, check, ok, says). `ok` is true, false, or nothing when the check was not
run or only names something. `says` is plain words: what is there and what is missing. Findings
never grade and never teach: they never say whether the work is right, never which check to
report, and never what a check should have found. The nine check names are read from Lecture 1.2,
Sec. 3.2, never from memory (754's rule). The checks that need judgment are `judgment_checks`, a
hook for the Claude link.

Each script runs in its own `julia --project=<env>` process, never in the dashboard's workers, so
a check cannot disturb a session the student has open. The course environment's two files are put
back if a script changes them, as the server's own guard does.
=#
module Homework

import JSON3, Dates

export check, judgment_checks, nine_checks

const Finding = NamedTuple{(:question, :check, :ok, :says),Tuple{String,String,Union{Bool,Nothing},String}}
finding(q, c, ok, says) = Finding((String(q), String(c), ok, String(says)))

const NOT_RUN = "not run (needs the assistant in the AI panel)"
# Words a finding never carries: it never says whether the work is right, and never teaches. The test
# holds every finding to them, and the assistant's reports are refused when they contain one.
const GRADING_WORDS = r"\b(?:correct|incorrect|right|wrong|good|great|well done|nice|should)\b"i
# Each script the Check ran, for the assistant's judgment checks (src/features/HomeworkJudge.jl): the
# time, the run's output (the folder's path taken out, the last ~20 kB), and the hash of the script's
# bytes when the run was made, so a later edit shows as stale. In memory only.
const LAST_RUN = Dict{String,NamedTuple}()
const RUN_TEXT_MAX = 20_000
const CHECKS_ASKED = 2                    # "Report two validation checks per question" (754 HOMEWORK.md)
const PHOTO_LIMIT = 2 * 1024^2            # "under about 2 MB" (754 HOMEWORK.md, Submitting hand work)
const TIMEOUT = 120                       # seconds a script is given before it is stopped
const PHOTO_TYPES = (".png", ".jpg", ".jpeg", ".gif", ".webp", ".pdf")   # the page's own (Server.PHOTO_TYPES)
const ENV_FILES = ("Project.toml", "Manifest.toml")

# ---------- the course's definitions (course/work.json) ----------
field(x::AbstractDict{Symbol}, k::Symbol, d = nothing) = get(x, k, d)
field(x::AbstractDict, k::Symbol, d = nothing) = get(x, String(k), d)
field(x, k::Symbol, d = nothing) = d

# The item's questions, from work.json whole or from the item's own entry.
function item_questions(defs, item)
    d = field(defs, Symbol(item))
    d === nothing && (d = defs)
    qs = field(d, :questions)
    qs === nothing && return NamedTuple[]
    out = NamedTuple[]
    for q in qs
        id = string(field(q, :id, ""))
        occursin(r"^[a-z0-9]+$", id) || continue
        c = field(q, :checks)
        push!(out, (id = id, kind = string(field(q, :kind, "foundation")),
                    short = string(field(q, :short, uppercase(id))),
                    steps = field(q, :steps), stages = field(q, :stages),
                    asked = c isa Integer ? Int(c) : CHECKS_ASKED))
    end
    return out
end

# ---------- the nine names, from Lecture 1.2, Sec. 3.2 ----------
# The reading twin (what students receive) first, then the lecture's source. Returns the names in
# the table's Check column, or nothing when the lecture or its table cannot be found.
function lecture12(lectures)
    (isempty(lectures) || !isdir(lectures)) && return nothing
    dirs = vcat([lectures], [joinpath(lectures, d) for d in readdir(lectures)
                             if !startswith(d, ".") && isdir(joinpath(lectures, d))])
    for ext in (".reading.md", ".qmd"), d in dirs
        p = joinpath(d, "1-intr-2" * ext)
        isfile(p) && return p
    end
    return nothing
end

function nine_checks(lectures)
    p = lecture12(lectures)
    p === nothing && return nothing
    lines = readlines(p)
    i = findfirst(l -> occursin(r"^#{2,6}\s*3\.2\b", l), lines)
    i === nothing && return nothing
    col, names, started = 0, String[], false
    for l in lines[i+1:end]
        s = strip(l)
        if !startswith(s, "|")
            started && break
            occursin(r"^#{2,3}\s", s) && break
            continue
        end
        started = true
        cells = [strip(replace(c, "*" => "")) for c in split(chopsuffix(chopprefix(s, "|"), "|"), '|')]
        if col == 0
            col = something(findfirst(==("Check"), cells), 0)
            col == 0 && break
        elseif all(c -> occursin(r"^:?-+:?$", c), cells)
            continue
        elseif col <= length(cells) && !isempty(cells[col])
            push!(names, String(cells[col]))
        end
    end
    return isempty(names) ? nothing : names
end

isnine(w, nine) = nine !== nothing && any(n -> lowercase(n) == lowercase(w), nine)

# ---------- reported checks, read from the script and the notes ----------
# Where a check is read (docs/homework-check.md, "Reading a reported check"):
#   - in the script's Checks cell (a cell titled Checks, Check or Validation) or the notes'
#     Checks section: a line that begins with a name and a colon or dash, or "Check:", or a
#     bullet, starts a check; the lines after it, to the next check, are its text;
#   - elsewhere: a line that begins "Check:", or that begins with a name and a colon or dash
#     and carries a verdict.
# A name is one or two words; when its first word is one of the nine, that word is the name.
mutable struct Reported
    name::String
    file::String
    line::Int
    text::String
end

const DASH = "(?::|(?!-)\\p{Pd}|--?(?=\\s))"      # a colon, an em or en dash (any but a hyphen), or " - "
const BULLET = r"^(?:[-*+]|\d+[.)])\s+"
const CHECKPFX = Regex("^[*_]*check(?:s|ed)?[*_]*\\s*$DASH\\s*(.*)\$", "i")
const LABEL = Regex("^[*_]*([A-Za-z][A-Za-z'’-]*(?:\\s+[A-Za-z][A-Za-z'’-]*)?)[*_]*\\s*$DASH\\s*(.*)\$")
const VERDICT = r"\b(?:accept(?:s|ed)?|reject(?:s|ed)?|escalat(?:e|es|ed))\b"i
const NOT_A_NAME = r"^(?:verdict|accept(?:ed)?|reject(?:ed)?|escalat(?:e|ed))$"i
const CHECKS_TITLE = r"^\W*(?:checks?|validation)\b"i
const CELL = r"^##(?!#)\s?(.*)$"          # Kit.CELL
const TEMPLATE_HINT = "Two of the nine checks, each with its verdict."   # Server.template's skeleton

function leadname(rest, nine)
    w = match(r"^[*_]*([A-Za-z]+)", rest)
    w !== nothing && isnine(w[1], nine) && return String(w[1])
    m = match(LABEL, rest)
    m !== nothing && return String(m[1])
    p = match(r"^[*_]*((?:[^,.;:()*_\p{Pd}]|-)+)", rest)
    p === nothing && return ""
    ws = split(strip(p[1]))
    return join(ws[1:min(3, length(ws))], " ")
end

function check_start(t, nine, incell)
    bulleted = occursin(BULLET, t)
    s = replace(t, BULLET => ""; count = 1)
    (m = match(CHECKPFX, s)) !== nothing && return (name = leadname(m[1], nine), prefixed = true)
    m = match(LABEL, s)
    if m !== nothing && !occursin(NOT_A_NAME, m[1])
        w = split(m[1])[1]
        return (name = isnine(w, nine) ? String(w) : String(m[1]), prefixed = false)
    end
    incell && bulleted && m === nothing && return (name = "", prefixed = false)
    return nothing
end

# One logical line, in or out of a Checks cell or section: a new check, a continuation, or neither.
function take_line!(out, cur, t, incell, nine, file, i)
    (isempty(t) || t == TEMPLATE_HINT) && return cur
    st = check_start(t, nine, incell)
    if st !== nothing && (incell || st.prefixed || occursin(VERDICT, t))
        r = Reported(st.name, file, i, t)
        push!(out, r)
        return incell ? r : nothing
    end
    incell && cur !== nothing && (cur.text *= " " * t)
    return incell ? cur : nothing
end

# Logical lines: a run of comment lines (script) or of non-blank lines (notes) is one line, split
# where a line starts a check or a list item, so a check wrapped over lines keeps its verdict.
# Each is (line number, text, in a Checks cell or section, a code line's trailing comment).
starts_item(t, nine) = occursin(BULLET, t) || check_start(t, nine, false) !== nothing
function add_line!(out, run, i, t, incell, nine)
    if run && !isempty(out) && !starts_item(t, nine)
        j, u, c, tr = out[end]
        out[end] = (j, u * " " * t, c, tr)
    else
        push!(out, (i, t, incell, false))
    end
end

function script_lines(path, nine)
    out, incell, run = Tuple{Int,String,Bool,Bool}[], false, false
    for (i, l) in enumerate(eachline(path))
        if (m = match(CELL, l)) !== nothing
            incell, run = occursin(CHECKS_TITLE, m[1]), false
            continue
        end
        s = lstrip(l)
        if startswith(s, "#!") || startswith(s, "#?") || startswith(s, "##")
            run = false
        elseif startswith(s, "#")
            t = String(strip(s[2:end]))
            isempty(t) ? (run = false) : (add_line!(out, run, i, t, incell, nine); run = true)
        else
            run = false
            # A verdict may sit in a code line's trailing comment, in a Checks cell.
            incell && (k = findfirst('#', s)) !== nothing && push!(out, (i, String(strip(s[k+1:end])), true, true))
        end
    end
    return out
end

function notes_lines(path, nine)
    out, incell, run = Tuple{Int,String,Bool,Bool}[], false, false
    for (i, l) in enumerate(eachline(path))
        if (m = match(r"^\s{0,3}#{1,6}\s+(.*)$", l)) !== nothing
            incell, run = occursin(CHECKS_TITLE, m[1]), false
            continue
        end
        t = String(strip(replace(l, r"^\s*>\s?" => "")))
        isempty(t) ? (run = false) : (add_line!(out, run, i, t, incell, nine); run = true)
    end
    return out
end

function reported_checks(lines, nine, file)
    out, cur = Reported[], nothing
    for (i, t, incell, trail) in lines
        if trail
            cur === nothing || (cur.text *= " " * t)
        else
            cur = take_line!(out, cur, t, incell, nine, file, i)
        end
    end
    return out
end
script_checks(path, nine) = reported_checks(script_lines(path, nine), nine, basename(path))
notes_checks(path, nine) = reported_checks(notes_lines(path, nine), nine, basename(path))

"""
    reported_names(items, item, q, nine) -> Vector{String}

The check names question `q` of `item` reports, as the Check reads them (the script's, then the
notes'), each once, as written; the course log's `checks_named` for the question. Empty when the
question reports none or has no script.
"""
function reported_names(items, item, q, nine)
    dir = joinpath(items, item)
    s, notes = joinpath(dir, "$item-$q.jl"), joinpath(dir, "$item-$q.md")
    r = vcat(isfile(s) ? script_checks(s, nine) : Reported[], isfile(notes) ? notes_checks(notes, nine) : Reported[])
    return unique([x.name for x in r if !isempty(x.name)])
end

# ---------- running a script ----------
function run_script(path, env, timeout)
    t0 = time()
    try
        julia = joinpath(Sys.BINDIR, Base.julia_exename())
        sep = Sys.iswindows() ? ";" : ":"
        cmd = addenv(`$julia --startup-file=no --color=no --project=$env $path`, "JULIA_LOAD_PATH" => "@$(sep)@stdlib")
        cmd = Cmd(cmd; dir = dirname(path), windows_hide = true)
        out = Pipe()
        proc = run(pipeline(cmd; stdin = devnull, stdout = out, stderr = out); wait = false)
        close(out.in)
        reader = @async read(out, String)
        timedout = timedwait(() -> !process_running(proc), Float64(timeout); pollint = 0.1) === :timed_out
        timedout && kill(proc)
        wait(proc)
        text = fetch(reader)
        return (ok = !timedout && success(proc), timedout = timedout, secs = time() - t0,
                code = proc.exitcode, text = text, limit = timeout)
    catch e
        return (ok = false, timedout = false, secs = time() - t0, code = -1,
                text = "ERROR: " * sprint(showerror, e), limit = timeout)
    end
end

snapshot(env) = Dict(joinpath(env, f) => read(joinpath(env, f)) for f in ENV_FILES if isfile(joinpath(env, f)))
function restore!(before)
    back = String[]
    for (p, bytes) in before
        isfile(p) && read(p) == bytes && continue
        write(p, bytes)
        push!(back, basename(p))
    end
    return sort!(back)
end

# The scripts run side by side (each is its own process); the environment is compared once after.
function run_all(paths, env, timeout)
    res = Dict{String,Any}()
    (isempty(env) || !isfile(joinpath(env, "Project.toml"))) && return (results = res, back = String[], noenv = true)
    before = snapshot(env)
    for (p, r) in asyncmap(p -> p => run_script(p, env, timeout), paths; ntasks = 4)
        res[p] = r
    end
    return (results = res, back = restore!(before), noenv = false)
end

# The error's first lines, and the script's line it stops at, with the folder's path taken out.
function first_error(text, script)
    lines = split(replace(text, "\r\n" => "\n"), '\n')
    hide(s) = replace(String(s), dirname(script) * "\\" => "", dirname(script) * "/" => "", homedir() => "~")
    i = findfirst(l -> startswith(l, "ERROR:"), lines)
    if i === nothing
        tail = filter(!isempty, strip.(lines))
        return (line = nothing, msg = join(hide.(tail[max(1, end - 2):end]), "\n"))
    end
    msg = String[]
    for l in lines[i:end]
        (startswith(l, "Stacktrace:") || startswith(l, "in expression starting at")) && break
        push!(msg, hide(rstrip(l)))
        length(msg) == 3 && break
    end
    msg[1] = replace(msg[1], r"^ERROR:\s*(?:LoadError:\s*)?" => "")
    m = match(Regex("\\Q" * basename(script) * "\\E:(\\d+)"), join(lines[i:end], "\n"))
    return (line = m === nothing ? nothing : parse(Int, m[1]), msg = join(filter(!isempty, msg), "\n"))
end

# A run's output with the folder's path taken out (as first_error does), the last ~20 kB of it.
function run_text(text, script)
    t = replace(String(text), "\r\n" => "\n", dirname(script) * "\\" => "", dirname(script) * "/" => "", homedir() => "~")
    length(t) <= RUN_TEXT_MAX && return t
    return "(the start is cut; the last $RUN_TEXT_MAX characters)\n" * last(t, RUN_TEXT_MAX)
end

# ---------- the findings for one question ----------
plural(n, w) = "$n $(w)$(n == 1 ? "" : "s")"
names_list(v) = length(v) <= 2 ? join(v, " and ") : join(v[1:end-1], ", ") * " and " * v[end]
mb(bytes) = string(round(bytes / 1024^2; digits = 1))
where_(r) = "$(r.file), line $(r.line)"

function hand_files(dir, stem)
    hd = joinpath(dir, "hand")
    isdir(hd) || return String[]
    return sort([f for f in readdir(hd) if startswith(f, stem * "-") && isfile(joinpath(hd, f))])
end
isphoto(f) = lowercase(splitext(f)[2]) in PHOTO_TYPES

# Readable: the bytes are an image or a PDF the page can show, whatever the name says.
function readable(p)
    b = open(io -> read(io, 16), p)
    n = length(b)
    n >= 8 && b[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] && return true   # PNG
    n >= 3 && b[1:3] == UInt8[0xff, 0xd8, 0xff] && return true                               # JPEG
    n >= 4 && b[1:4] == codeunits("GIF8") && return true
    n >= 12 && b[1:4] == codeunits("RIFF") && b[9:12] == codeunits("WEBP") && return true
    n >= 5 && b[1:5] == codeunits("%PDF-") && return true
    return false
end

const SIZE_WHY = "A repository keeps every version of a file, so a large photo stays in its history even " *
                 "after it is replaced; a phone's document scanner, or Resize in Photos or Preview, gives " *
                 "a file of a few hundred kilobytes."

function files_finding(q, item, dir, script, photos, matchf)
    name = basename(script)
    isfile(script) || return finding(q.id, "Files", false, "$name is not there: $(q.short) is not started.")
    if q.kind == "by-hand"
        missing = String[]
        isempty(photos) && push!(missing, "a photo of the hand work (Add a photo, in the By hand tab)")
        isfile(matchf) || push!(missing, "the match of each hand step to its line (the By hand tab)")
        isempty(missing) && return finding(q.id, "Files", true, "The script, $(plural(length(photos), "photo")) and the match are there.")
        return finding(q.id, "Files", false, "Missing: " * join(missing, "; ") * ".")
    elseif q.kind == "agent" && q.stages isa Integer
        rd = joinpath(dir, "released")
        ks = isdir(rd) ? [parse(Int, m[1]) for m in (match(Regex("^\\Q$(q.id)\\E-stage-(\\d+)\\.md\$"), f) for f in readdir(rd)) if m !== nothing] : Int[]
        k = isempty(ks) ? 0 : maximum(ks)
        return finding(q.id, "Files", true, "$name is there; " * (k == 0 ? "no stage is released yet." : "stage $k of $(q.stages) is released."))
    end
    return finding(q.id, "Files", true, "$name is there.")
end

function photo_finding(q, dir, files)
    isempty(files) && return nothing
    problems, big = String[], false
    for f in files
        p = joinpath(dir, "hand", f)
        if !isphoto(f)
            push!(problems, "hand/$f is not a type the page shows (PNG, JPEG, GIF, WebP or PDF)")
        elseif filesize(p) == 0
            push!(problems, "hand/$f is empty")
        elseif !readable(p)
            push!(problems, "hand/$f does not read as an image or a PDF")
        elseif filesize(p) > PHOTO_LIMIT
            push!(problems, "hand/$f is $(mb(filesize(p))) MB, over about 2 MB")
            big = true
        end
    end
    n = count(isphoto, files)
    isempty(problems) && return finding(q.id, "Photos", true, (n == 1 ? "The photo reads" : "$n photos, each reads") * " and is under about 2 MB.")
    return finding(q.id, "Photos", false, join(problems, "; ") * "." * (big ? " " * SIZE_WHY : ""))
end

function match_finding(q, script, matchf)
    isfile(matchf) || return nothing
    name = basename(matchf)
    rows = try
        JSON3.read(read(matchf, String))
    catch
        nothing
    end
    rows isa AbstractVector || return finding(q.id, "Match", false, "$name does not read as a match.")
    isempty(rows) && return finding(q.id, "Match", false, "The match has no steps yet (the By hand tab).")
    lines = isfile(script) ? readlines(script) : String[]
    problems = String[]
    for (i, r) in enumerate(rows)
        lab = string(field(r, :lab, "Row $i"))
        line, val = field(r, :line), field(r, :val)
        ln = line isa Integer ? Int(line) : line isa Real && isinteger(line) ? Int(line) :
             line isa AbstractString ? tryparse(Int, strip(line)) : nothing
        if ln === nothing || val === nothing || isempty(strip(string(val)))
            push!(problems, "$lab has no line or no hand value")
        elseif !(1 <= ln <= length(lines))
            push!(problems, "$lab points at line $ln, past the script's $(length(lines)) lines")
        elseif (s = strip(lines[ln]); isempty(s) || startswith(s, "#"))
            push!(problems, "$lab points at line $ln, which holds no code")
        end
    end
    q.steps isa Integer && length(rows) < q.steps && push!(problems, "the match has $(plural(length(rows), "step")) and the question $(q.steps)")
    isempty(problems) && return finding(q.id, "Match", true, "The match ties $(plural(length(rows), "step")), each to a line of code with a hand value.")
    return finding(q.id, "Match", false, "In the match: " * join(problems, "; ") * ".")
end

function links_finding(q, notes)
    isfile(notes) || return nothing
    links = [String(m[1]) for m in eachmatch(r"!\[[^\]]*\]\(\s*<?([^)\s>]+)>?(?:\s+\"[^\"]*\")?\s*\)", read(notes, String))]
    filter!(l -> !occursin(r"^[a-z][a-z0-9+.-]*:"i, l), links)
    isempty(links) && return nothing
    bad, big = String[], false
    for l in links
        p = normpath(joinpath(dirname(notes), replace(l, "%20" => " ")))
        if !isfile(p)
            push!(bad, "$l does not resolve")
        elseif filesize(p) > PHOTO_LIMIT
            push!(bad, "$l is $(mb(filesize(p))) MB, over about 2 MB")
            big = true
        end
    end
    name = basename(notes)
    isempty(bad) && return finding(q.id, "Image links", true, "$(plural(length(links), "image link")) in $name, each resolving.")
    return finding(q.id, "Image links", false, "In $name: " * join(bad, "; ") * ". A link that does not resolve shows as nothing at all." * (big ? " " * SIZE_WHY : ""))
end

function runs_finding(q, script, ran)
    isfile(script) || return nothing
    name = basename(script)
    ran.noenv && return finding(q.id, "Runs", nothing, "Not run: the course environment could not be found.")
    r = ran.results[script]
    r.ok && return finding(q.id, "Runs", true, "$name runs to the end in the course environment ($(round(r.secs; digits = 1)) s).")
    r.timedout && return finding(q.id, "Runs", false, "$name was still running after $(r.limit) s and was stopped; the check gives a script $(r.limit) s.")
    e = first_error(r.text, script)
    at = e.line === nothing ? "$name stops" : "$name stops at line $(e.line)"
    return finding(q.id, "Runs", false, isempty(e.msg) ? "$at (exit code $(r.code))." : "$at:\n$(e.msg)")
end

const READ_RULE = "Checks are read from the script's Checks cell and the notes' Checks section; elsewhere, " *
                  "from a line that begins “Check:”, or begins with the check's name and a colon " *
                  "and carries its verdict."

function check_findings(q, reported, nine)
    out = Finding[]
    n = length(reported)
    if n > 0 && nine !== nothing
        bad = [r for r in reported if !isnine(r.name, nine)]
        if isempty(bad)
            push!(out, finding(q.id, "Check names", true, names_list(unique([r.name for r in reported])) * (n == 1 ? " is" : " are") * " among the nine."))
        else
            says = [isempty(r.name) ? "The check at $(where_(r)) names none of the nine." :
                    "“$(r.name)” ($(where_(r))) is not one of the nine names." for r in bad]
            push!(out, finding(q.id, "Check names", false, join(says, " ") * " The nine are in Lecture 1.2, Sec. 3.2."))
        end
    end
    if n >= q.asked
        push!(out, finding(q.id, "Checks reported", true, plural(n, "check") * " reported" * (n > q.asked ? "; the homework asks for $(q.asked)." : ".")))
    elseif q.kind == "by-hand"
        push!(out, finding(q.id, "Checks reported", nothing, (n == 0 ? "No checks" : plural(n, "check")) *
            " in the script or notes; checks written on the paper are not read here. The homework asks for $(q.asked)."))
    else
        push!(out, finding(q.id, "Checks reported", false, (n == 0 ? "No checks found" : "$(plural(n, "check")) found") * "; the homework asks for $(q.asked). " * READ_RULE))
    end
    if n > 0
        nov = [r for r in reported if !occursin(VERDICT, r.text)]
        push!(out, isempty(nov) ?
            finding(q.id, "Verdicts", true, n == 1 ? "The check carries a verdict." : "Each check carries a verdict.") :
            finding(q.id, "Verdicts", false, "No verdict on " * names_list([(isempty(r.name) ? "the check" : "“$(r.name)”") * " ($(where_(r)))" for r in nov]) *
                                             ": a check ends in accept, reject or escalate."))
    end
    for r in reported
        lowercase(r.name) == "prior" || continue
        push!(out, finding(q.id, "Prior", nothing, q.kind == "agent" ?
            "“$(r.name)” is reported ($(where_(r))). Named only." :
            "“$(r.name)” is reported ($(where_(r))). A prior is formed before the run; on a solve-first " *
            "question the answer was already in hand when it was written. Named only."))
    end
    return out
end

# ---------- the Check ----------
"""
    check(root, item, defs; env, lectures = env, only = "", timeout = 120, judgment = true, nine = nothing)

The mechanical checks of homework `item` in the course folder `root`, from `defs` (course/work.json,
whole or the item's entry). `items` is the folder the work items are in: `root/work` as in the sample, or `root` itself when it is
the student's repository (Server's items_dir). `env` is the course environment each script runs in, `lectures` the
folder Lecture 1.2 is read from for the nine names (or pass `nine` directly); `only` names one
question ("q1") to check alone. Returns a vector of findings `(question, check, ok, says)`;
`question` is "" for a finding about the whole item.
"""
function check(root, item, defs; env = "", lectures = env, only = "", timeout = TIMEOUT, judgment = true, nine = nothing,
               items = joinpath(root, "work"))
    occursin(r"^[a-z0-9]+$", item) || return [finding("", "Files", false, "“$(item)” is not a work item.")]
    qs = filter(q -> isempty(only) || q.id == only, item_questions(defs, item))
    isempty(qs) && return [finding("", "Files", false, "The course lists no " * (isempty(only) ? "questions" : "question $only") * " for $item.")]
    out = Finding[]
    names = nine === nothing ? nine_checks(lectures) : nine
    names === nothing && push!(out, finding("", "Check names", nothing,
        "Not checked: the nine names could not be read from Lecture 1.2, Sec. 3.2. Names are kept as written."))
    dir = joinpath(items, item)
    script(q) = joinpath(dir, "$item-$(q.id).jl")
    scripts = [script(q) for q in qs if isfile(script(q))]
    hashes = Dict(p => hash(read(p)) for p in scripts)
    ran = run_all(scripts, env, timeout)
    if !ran.noenv
        at = Dates.format(Dates.now(), "HH:MM")
        for (p, r) in ran.results
            LAST_RUN[normpath(abspath(p))] = (at = at, text = run_text(r.text, p), ok = r.ok, timedout = r.timedout, hash = hashes[p])
        end
    end
    for q in qs
        stem = "$item-$(q.id)"
        s, matchf, notes = script(q), joinpath(dir, stem * "-match.json"), joinpath(dir, stem * ".md")
        files = hand_files(dir, stem)
        push!(out, files_finding(q, item, dir, s, filter(isphoto, files), matchf))
        isfile(s) || continue
        for f in (photo_finding(q, dir, files), q.kind == "by-hand" ? match_finding(q, s, matchf) : nothing,
                  links_finding(q, notes), runs_finding(q, s, ran))
            f === nothing || push!(out, f)
        end
        reported = vcat(script_checks(s, names), isfile(notes) ? notes_checks(notes, names) : Reported[])
        append!(out, check_findings(q, reported, names))
    end
    isempty(ran.back) || push!(out, finding("", "Runs", false,
        "A script changed the course environment's $(join(ran.back, " and ")) while it ran; the file was put back as it was."))
    judgment && append!(out, judgment_checks(root, item, defs; only = only))
    return out
end

"""
    judgment_checks(root, item, defs; kwargs...)

The hook for the checks that need judgment, left to the Claude link: for a by-hand question,
whether its work and checks are on the paper (754's mode match); for a computational question,
whether the numbers it reports match what its script computes (754's item 9, scoped to
computational questions). Each is "not run (needs the assistant in the AI panel)" until the student asks
the assistant (src/features/HomeworkJudge.jl).
"""
function judgment_checks(root, item, defs; only = "", kwargs...)
    out = Finding[]
    for q in item_questions(defs, item)
        isempty(only) || q.id == only || continue
        push!(out, q.kind == "by-hand" ?
            finding(q.id, "Mode", nothing, "$NOT_RUN: whether the hand work and its checks are on the paper.") :
            finding(q.id, "Numbers", nothing, "$NOT_RUN: whether the numbers reported match what the script computes."))
    end
    return out
end

end # module
