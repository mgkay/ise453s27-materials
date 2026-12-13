#=
The local server, prototype 1: serves the page on this machine only (127.0.0.1), with a random
token on every request, and passes the student's scripts to worker processes. Iteration 7 (round
15, card 11): every open script is a tab with its own Julia session, a worker started the first
time that script runs and stopped when its tab closes. Adapted from
JuliaNotebook's server (github.com/compleathorseplayer/JuliaNotebook, MIT; see
LICENSE-JuliaNotebook): the worker plumbing and the token are its; the requests are new.
=#
module Server

using HTTP, JSON3, Base64, Serialization, Sockets, Random, Dates
import REPL

include(joinpath(@__DIR__, "Kit.jl"))     # the server reads activities with it; it runs nothing
include(joinpath(@__DIR__, "Lectures.jl"))  # the site view: lecture pages, and what a block needs (round 24)
include(joinpath(@__DIR__, "Git.jl"))       # the work repository: Submit pushes, Update pulls (docs/work-pages.md)
include(joinpath(@__DIR__, "Link.jl"))      # the link to the student's Claude Code (round 15, Q6); uses Lectures
# The advertisement of this dashboard to the course plugin's relay: written on start, removed on stop.
const LINK = Ref{Union{Nothing,Link.Advert}}(nothing)

const ASSETS = normpath(joinpath(@__DIR__, "..", "assets"))
const WORKER_SCRIPT = joinpath(@__DIR__, "worker.jl")
const FRAME = codeunits("\x1eJNB:")
const SIGKILL = 9

# ---------- the worker process ----------
mutable struct Worker
    proc::Base.Process
    stdin::Pipe
    events::Channel{Any}    # (:out, text) | (:done, result) | (:died, why)
end

function utf8_complete(buf, n)
    for back in 0:min(3, n - 1)
        b = buf[n - back]
        b & 0xC0 == 0x80 && continue
        b < 0xC0 && return n
        len = b >= 0xF0 ? 4 : b >= 0xE0 ? 3 : 2
        return back + 1 >= len ? n : n - back - 1
    end
    return n
end

function find_frame(buf)
    n = length(FRAME)
    for i in 1:length(buf)
        buf[i] == FRAME[1] || continue
        k = min(n, length(buf) - i + 1)
        view(buf, i:i+k-1) == view(FRAME, 1:k) && return i
    end
    return nothing
end

function pump(w::Worker, out::Pipe)
    buf = UInt8[]
    while !eof(out)
        append!(buf, readavailable(out))
        while !isempty(buf)
            i = find_frame(buf)
            if i === nothing
                k = utf8_complete(buf, length(buf))
                k > 0 && put!(w.events, (:out, String(buf[1:k])))
                deleteat!(buf, 1:k)
                break
            end
            i > 1 && put!(w.events, (:out, String(buf[1:i-1])))
            deleteat!(buf, 1:i-1)
            j = findfirst(==(UInt8('\n')), buf)
            (j === nothing || length(buf) < length(FRAME)) && break
            msg = deserialize(IOBuffer(base64decode(String(buf[length(FRAME)+1:j-1]))))
            deleteat!(buf, 1:j)
            put!(w.events, msg)
        end
    end
    isempty(buf) || put!(w.events, (:out, String(buf)))
    wait(w.proc)
    put!(w.events, (:died, "exit"))
end

# The environment scripts run in: always the course's pinned one (the review's environment
# rule, his ruling of 2026-12-02 on its question 9), never the prototype's own and never the
# user's default. Where it is: PROTO_COURSE_ENV, else the first line of course-environment.txt
# beside this prototype. For students it will be the environment the materials ship. A relative
# line is read from this prototype's folder ("../materials" in a copy laid out as ISE453/), so the
# same file works on any machine.
function course_env()
    p = get(ENV, "PROTO_COURSE_ENV", "")
    f = joinpath(dirname(ASSETS), "course-environment.txt")
    if isempty(p) && isfile(f)
        # The whole file read and closed at once: eachline(f) left the file open when the loop
        # broke off, until garbage collection, and the panel asks this every second through
        # link_ctx; Windows refused the next open after about 500 ("Too many open files", 12/08).
        for l in split(read(f, String), '\n')
            l = strip(l)
            (isempty(l) || startswith(l, "#")) && continue
            p = isabspath(l) ? String(l) : joinpath(dirname(ASSETS), l)
            break
        end
    end
    return !isempty(p) && isfile(joinpath(p, "Project.toml")) ? normpath(p) : ""
end

function start_worker(dir, env = course_env())
    julia = joinpath(Sys.BINDIR, Base.julia_exename())
    proj = isempty(env) ? "@." : env
    cmd = `$julia --startup-file=no --project=$proj --color=no
           -e "include($(repr(WORKER_SCRIPT))); ProtoWorker.main()"`
    # Only that environment and the standard library: a package missing from the course
    # environment fails here as it would for a student, rather than loading from elsewhere.
    sep = Sys.iswindows() ? ";" : ":"
    cmd = addenv(Cmd(cmd; dir), "JULIA_LOAD_PATH" => "@$(sep)@stdlib")
    inp, out = Pipe(), Pipe()
    # windows_hide: a worker never opens a console window of its own, even when the tool itself
    # runs with no window (start.js, iteration 8b).
    proc = run(pipeline(Cmd(cmd; windows_hide = true), stdin = inp, stdout = out, stderr = out); wait = false)
    close(out.in)
    close(inp.out)
    w = Worker(proc, inp, Channel{Any}(Inf))
    errormonitor(@async pump(w, out))
    return w
end

stop_worker(w::Worker) = process_running(w.proc) && kill(w.proc, SIGKILL)
stop_worker(::Nothing) = nothing

# ---------- sessions: one per open script ----------
# A Session is one tab: its script, and the Julia process that runs it, started the first time
# the script runs (each holds about 400 MB with the course's packages loaded, so a tab that is
# only read costs nothing). The Tool holds them all, by path.
mutable struct Session
    path::String
    mtime::Float64
    worker::Union{Worker,Nothing}
    runlock::ReentrantLock
    stopped::Bool
    progress::Any       # while Julia works: (kind, line, loading, since); otherwise nothing
    waiting::Int        # requests queued behind the one running (a console line during a run)
    envroot::String     # a Personal or project folder with its own environment; "" for the course's
    printed::IOBuffer   # what the request running now has printed so far, for the page to stream
    wlock::ReentrantLock
    lasterr::Any        # the last run's error as Kit gives it, (line, simple, julia), or nothing (the link reads it)
end
Session(path, envroot = "") = Session(path, mtime(path), nothing, ReentrantLock(), false, nothing, 0, envroot,
                                      IOBuffer(), ReentrantLock(), nothing)

mutable struct Tool
    token::String
    root::String        # the course folder: the page opens and lists files under it only
    first::String       # the script the tool was started with
    generation::Int
    sessions::Dict{String,Session}
end

# ---------- folders with their own environment (round 16, card 3; iteration 8a) ----------
# Course scripts run in the course's pinned environment, which stays fixed. The Personal folder
# and each project folder get their own environment instead: a copy of the course's Project.toml
# and Manifest.toml made the first time it is needed, at the folder's top, as any Julia project
# keeps one. Packages added there stay there. The copy names the same package versions, which
# are already installed, so nothing is downloaded or compiled to make it.
const PERSONAL = "personal"
# More folders with an environment of their own, from a feature: env_root!((t, rel) -> folder or "")
# (src/features/Posted.jl: an Other-work folder that keeps its packages).
const ENV_ROOTS = Function[]
env_root!(f::Function) = (push!(ENV_ROOTS, f); nothing)
function own_env_root(t::Tool, path)
    rel = relp(t, path)
    (rel == PERSONAL || startswith(rel, PERSONAL * "/")) && return joinpath(t.root, PERSONAL)
    ir = item_rel(t, rel)
    m = ir === nothing ? nothing : match(r"^(proj[^/]*)(/|$)", ir)
    m === nothing || return item_path(t, m[1])
    for f in ENV_ROOTS
        r = f(t, rel)
        isempty(r) || return r
    end
    return ""
end
function ensure_own_env(root)
    isfile(joinpath(root, "Project.toml")) && return root
    env = course_env()
    isempty(env) && return ""
    mkpath(root)
    for f in ENV_FILES
        src = joinpath(env, f)
        isfile(src) && cp(src, joinpath(root, f))
    end
    return root
end
envkind(t::Tool, root) = isempty(root) ? "course" : relp(t, root) == PERSONAL ? "personal" : isother(relp(t, root)) ? "folder" : "project"
session_env(s::Session) = isempty(s.envroot) ? course_env() : ensure_own_env(s.envroot)

session!(t::Tool, path) = get!(() -> Session(path, own_env_root(t, path)), t.sessions, path)

function ensure_worker!(s::Session)
    (s.worker === nothing || !process_running(s.worker.proc)) && (s.worker = start_worker(dirname(s.path), session_env(s)))
    return s.worker
end

# ---------- the course environment's guard (round 16, cards 3 and 15) ----------
# Course scripts run in the course's pinned environment, and nothing the tool runs may change it:
# `using Pkg; Pkg.add(...)` typed in the console, or a lecture's install cell inserted and run,
# would rewrite its Project.toml and Manifest.toml. The two files are read before each request to
# a worker and compared after it; a file changed during the request is put back, the session is
# restarted (its loaded packages may no longer match), and the student is told why. A change made
# between requests (a re-pin, a pull) is someone else's and becomes the new state.
const ENV_FILES = ("Project.toml", "Manifest.toml")

function env_state()
    env = course_env()
    isempty(env) && return Dict{String,Vector{UInt8}}()
    return Dict(joinpath(env, f) => read(joinpath(env, f)) for f in ENV_FILES if isfile(joinpath(env, f)))
end

function restore_env!(before)
    restored = String[]
    for (p, bytes) in before
        isfile(p) && read(p) == bytes && continue
        write(p, bytes)
        push!(restored, basename(p))
    end
    return restored
end

function guarded(s::Session, before, r)
    restored = restore_env!(before)
    isempty(restored) && return r
    stop_worker(s.worker)
    s.worker = nothing
    note = "This code changed the course's Julia environment (" * join(restored, " and ") * "), so the tool " *
           "put it back as it was and restarted Julia. The course's packages stay fixed, so every script " *
           "runs as the lectures do. Packages for a project or for other work go in the Personal folder or the " *
           "project's folder, each with its own environment: use Open Julia here in that folder, where ] works."
    return (result = merge(r.result, (envnote = note,)), out = r.out)
end

# A run that stopped on a name a course package exports says which package, and where its
# `using` goes (his test of S2d: colorant"..." in a figure's code pasted under `using Logjam`).
function pkg_hint(s::AbstractString)
    m = match(r"^`([^`]+)` (?:has no value yet|is not defined)", s)
    m === nothing && return s
    n = m[1]
    q = match(r"^(\w+)\"…\"$", n)
    sym = Symbol(q === nothing ? n : "@" * q[1] * "_str")
    p = try
        Lectures.package_for(lecture_root(), cache_dir(), sym)
    catch
        nothing
    end
    p === nothing && return s
    todo = "add `using $p` to the Setup cell at the top of the script, and run that cell."
    gen = ": it comes from a package this script has not loaded, or is misspelled."
    endswith(s, gen) && return s[1:end-length(gen)] * ": it comes from the $p package, which this script has not loaded: " * todo
    return s * " It comes from the $p package: " * todo
end
hinted(x) = x
hinted(x::AbstractString) = x
hinted(x::AbstractVector) = map(hinted, x)
hinted(x::NamedTuple) = NamedTuple{keys(x)}(map(k -> k === :simple && x[k] isa AbstractString ? pkg_hint(x[k]) : hinted(x[k]), keys(x)))

# Send one request to the worker; collect what it prints until its result arrives. One at a
# time: a request that arrives during another waits, counted in `waiting` so the page can say so.
function ask(s::Session, msg)
    s.waiting += 1
    lock(s.runlock) do
        s.waiting -= 1
        s.progress = (kind = String(msg[1]), line = 0, loading = String[], since = time())
        before = env_state()
        try
            w = ensure_worker!(s)
            while isready(w.events)
                take!(w.events)
            end
            s.stopped = false
            lock(s.wlock) do
                serialize(w.stdin, msg)
                flush(w.stdin)
            end
            printed = s.printed = IOBuffer()     # read by /api/status, so the page shows output as it comes
            while true
                ev = take!(w.events)
                if ev[1] === :out
                    print(printed, ev[2])
                elseif ev[1] === :status
                    s.progress = merge(s.progress, (line = ev[2].line, loading = ev[2].loading))
                elseif ev[1] === :done
                    res = hinted(ev[2])
                    msg[1] in (:run, :eval) && (s.lasterr = get(res, :error, nothing))   # the link's explain_error
                    return guarded(s, before, (result = res, out = String(take!(printed))))
                else
                    why = s.stopped ? "Stopped. Julia was computing without pausing, so it could not be interrupted and was restarted: the next run starts fresh." :
                                      "Julia stopped unexpectedly. The next run starts a fresh one."
                    s.lasterr = (line = 0, simple = why, julia = "")
                    return guarded(s, before, (result = (error = s.lasterr,), out = String(take!(printed))))
                end
            end
        finally
            s.progress = nothing
        end
    end
end

function progress_report(s::Session)
    pr = s.progress
    pr === nothing && return (busy = false, waiting = s.waiting, started = s.worker !== nothing && process_running(s.worker.proc))
    # What the request has printed so far (its last 20,000 characters), so output shows as it comes.
    out = String(take!(copy(s.printed)))
    length(out) > 20_000 && (out = "…" * last(out, 20_000))
    return (busy = true, kind = pr.kind, line = pr.line, loading = pr.loading,
            seconds = round(time() - pr.since; digits = 1), waiting = s.waiting, out = out)
end

# Stop (iteration 8a): ask the running request to stop, as Ctrl+C does in the REPL; the session
# keeps its variables. Code that never pauses cannot be reached that way, so after a short grace
# the worker is restarted, as before.
function stop!(s::Session; grace = 2.5)
    w = s.worker
    (w === nothing || !process_running(w.proc) || s.progress === nothing) && return (ok = true, how = "idle")
    s.stopped = true
    try
        lock(s.wlock) do
            serialize(w.stdin, (:interrupt,))
            flush(w.stdin)
        end
    catch
    end
    t0 = time()
    while s.progress !== nothing && time() - t0 < grace
        sleep(0.05)
    end
    s.progress === nothing && return (ok = true, how = "interrupted")
    stop_worker(w)
    return (ok = true, how = "restarted")
end

# The top-level expression a line belongs to (VS Code's Ctrl+Enter runs "the line, the block the
# cursor is in"): the lines from where it starts to where it ends. On a blank or comment line, the
# next expression, as VS Code moves on to it.
function block_at(text, line)
    lines = split(text, '\n')
    ast = try
        Meta.parseall(text)
    catch
        return nothing
    end
    starts = [a.line for a in ast.args if a isa LineNumberNode]
    spans = [(st, Kit.lastline(lines, st, k < length(starts) ? starts[k+1] : length(lines) + 1)) for (k, st) in enumerate(starts)]
    for (a, b) in spans
        a <= line <= b && return (a, b)
    end
    for (a, b) in spans
        a > line && return (a, b)
    end
    return nothing
end

# Is the console's input a complete expression? Enter runs it if so, and continues it on a new line
# if not, as in the REPL.
incomplete(code) = (ex = Meta.parseall(String(code)); any(a -> Meta.isexpr(a, :incomplete), ex.args))

# ---------- files: the course folder, browsed like a file explorer ----------
# Everything the page opens, lists or creates is under the course folder (here the folder the
# tool was started in: ISE453/work for a student, the sample's course folder in a checkout); a
# path that leads out of it is refused.
slash(p) = replace(p, '\\' => '/')

# Other work (round 22): one folder the student picks outside the course, for their own Julia.
# The page reaches it by paths under "~other/". Its scripts run in the course environment, which
# nothing done there can change; nothing of the course is shown there.
const OTHER = "~other"
const OTHER_ROOT = Ref("")
isother(rel) = (r = String(rel); r == OTHER || startswith(r, OTHER * "/"))
under(q, base) = !isempty(base) && (q == base || startswith(q, joinpath(base, "")))
function relp(t::Tool, p)
    q = rstrip(normpath(p), ['\\', '/'])
    under(q, t.root) && return q == t.root ? "" : slash(relpath(q, t.root))
    under(q, OTHER_ROOT[]) && return q == OTHER_ROOT[] ? OTHER : OTHER * "/" * slash(relpath(q, OTHER_ROOT[]))
    return slash(relpath(p, t.root))
end
function inside(t::Tool, rel)
    r = String(rel)
    base, sub = isother(r) ? (OTHER_ROOT[], r == OTHER ? "" : r[length(OTHER)+2:end]) : (t.root, r)
    isempty(base) && return ""
    p = rstrip(normpath(joinpath(base, sub)), ['\\', '/'])
    under(p, base) || return ""
    # A link (a symbolic link, a Windows junction) along the way is followed: a path that only
    # reads as inside but leads out of the folder is refused (docs/security.md, finding 5).
    rb, rp = realpart(base), realpart(p)
    return !isempty(rb) && !isempty(rp) && (rp == rb || under(rp, rb)) ? p : ""
end
# The real path of p: its longest part that exists, every link in it followed, with the rest (not
# there yet: a file about to be made) joined on as written. "" when a link there cannot be
# followed (one that leads nowhere), so such a path is refused rather than guessed at.
function realpart(p)
    q, rest = String(p), String[]
    while !(islink(q) || ispath(q))
        d = dirname(q)
        d == q && return rstrip(String(p), ['\\', '/'])
        pushfirst!(rest, basename(q))
        q = d
    end
    r = try
        realpath(q)
    catch
        return ""
    end
    return rstrip(isempty(rest) ? r : joinpath(r, rest...), ['\\', '/'])
end
# How a folder is named to the student: the course folder, a path in it, or Other work's folder.
where_shown(t::Tool, dir) = (r = relp(t, dir); isempty(r) ? "the course folder" : isother(r) ? "Other work, " * slash(rstrip(normpath(dir), ['\\', '/'])) : r)

# The folder browser for Other work: folders only, starting at Documents (in scenario mode, a
# stand-in in the run's folder); the choice must be a folder outside the course folder.
const HOME = Ref("")      # scenario mode: the run's stand-in for the student's home folder
browse_start() = (h = isempty(HOME[]) ? homedir() : HOME[]; d = joinpath(h, "Documents"); isdir(d) ? d : h)
other_scripts() = isempty(OTHER_ROOT[]) || !isdir(OTHER_ROOT[]) ? String[] :
    sort([f for f in readdir(OTHER_ROOT[]) if endswith(f, ".jl") && isfile(joinpath(OTHER_ROOT[], f))])
# In scenario mode the browser never leaves the run's stand-in home, so a random action (W15)
# cannot pick, or write into, a real folder.
fenced(d) = isempty(SCENARIOS) || isempty(HOME[]) || under(d, rstrip(normpath(HOME[]), ['\\', '/']))
function browse(path)
    d = rstrip(normpath(isempty(String(path)) ? browse_start() : String(path)), ['\\', '/'])
    fenced(d) || (d = rstrip(normpath(browse_start()), ['\\', '/']))
    isdir(d * (endswith(d, ':') ? "\\" : "")) || return (ok = false, reason = "No such folder.")
    names = try readdir(d * (endswith(d, ':') ? "\\" : "")) catch; String[] end
    full(f) = joinpath(d * (endswith(d, ':') ? "\\" : ""), f)
    folders = sort([f for f in names if !startswith(f, ".") && !startswith(f, "\$") && isdir(full(f))]; by = lowercase)
    up = dirname(d)
    (fenced(up) && up != d) || (up = d)
    return (ok = true, path = slash(d), name = basename(d), parent = (up == d || isempty(up)) ? "" : slash(up),
            folders = folders, scripts = count(f -> endswith(f, ".jl") && isfile(full(f)), names))
end
# The dashboard's own folder (this prototype's; materials/tool in the course) is never Other work,
# nor is a folder that holds it: its files (in a trial copy, the course's stand-ins under course/)
# would list and open as the student's own. Compared as the file system names it (case on Windows,
# links and junctions followed).
const TOOL_DIR = rstrip(normpath(dirname(ASSETS)), ['\\', '/'])
function holds_tool(d)
    key(p) = (q = rstrip(normpath(p), ['\\', '/']); Sys.iswindows() ? lowercase(q) : q)
    within(a, b) = a == b || startswith(a, joinpath(b, ""))
    real(p) = try realpath(p) catch; p end
    for x in unique(key.((d, real(d)))), tool in unique(key.((TOOL_DIR, real(TOOL_DIR))))
        (within(x, tool) || within(tool, x)) && return true
    end
    return false
end
function choose_other(t::Tool, path)
    d = rstrip(normpath(String(path)), ['\\', '/'])
    isdir(d) || return (ok = false, reason = "No such folder.")
    fenced(d) || return (ok = false, reason = "In the use-case scripts, a folder is picked from the run's own home folder.")
    under(d, t.root) && return (ok = false, reason = "That folder is in the course: pick one outside it.")
    holds_tool(d) && return (ok = false, reason = "That folder is the ISE 453 dashboard's own, or holds it: " *
                                                   "pick a folder of other work outside the dashboard's folder.")
    OTHER_ROOT[] = d
    return (ok = true, root = slash(d), name = basename(d), scripts = other_scripts())
end

const KINDS = Dict(".jl" => "script", ".md" => "text", ".txt" => "text", ".toml" => "text",
                   ".json" => "text", ".jsonl" => "text", ".csv" => "text")

function folder(s::Tool, rel)
    dir = inside(s, rel)
    (isempty(dir) || !isdir(dir)) && return nothing
    entries = []
    for f in readdir(dir)
        startswith(f, ".") && continue
        p = joinpath(dir, f)
        if isdir(p)
            push!(entries, (name = f, dir = true, kind = "folder", size = 0))
        elseif isfile(p)
            push!(entries, (name = f, dir = false, kind = get(KINDS, lowercase(splitext(f)[2]), "other"),
                            size = filesize(p)))
        end
    end
    sort!(entries; by = e -> (!e.dir, lowercase(e.name)))
    return (rel = relp(s, dir), entries = entries)
end

# A new script, as the review's progression has it (its question 10, accepted): "new" writes
# the header, a Setup cell and an empty Data cell; "skeleton" names the cells for the steps.
# A script started from a lecture names it ("#! lecture: 1.3"), so its Lectures tab opens there.
function template(form, title, lecture = "")
    title = replace(strip(title), r"[\r\n]" => " ")
    lec = occursin(r"^\d+\.\d+$", lecture) ? "#! lecture: $lecture\n" : ""
    head = "#! title: $title\n$(lec)#! errors: simple\n# What this script is for, in a line or two.\n\n## Setup\nusing Logjam\n\n## Data\n\n"
    form == "skeleton" || return head
    return head * "## Model\n\n## Solve\n\n## Checks\n# Two of the nine checks, each with its verdict.\n\n## Answer\n\n"
end

function new_script(s::Tool, dirrel, name, form, title, lecture = "")
    dir = inside(s, dirrel)
    isempty(dir) && return (ok = false, reason = "That folder is outside the course folder.")
    occursin(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.jl$", name) ||
        return (ok = false, reason = "A script's name uses letters, digits, dots, dashes or underscores, and ends in .jl.")
    p = joinpath(dir, name)
    isfile(p) && return (ok = false, reason = "$name already exists there.")
    mkpath(dir)
    write(p, template(form, isempty(title) ? splitext(name)[1] : title, lecture))
    return (ok = true, rel = relp(s, p))
end

# ---------- the course: the sample course.json, with what this machine knows about it ----------
const COURSE = normpath(joinpath(dirname(ASSETS), "course"))
# Course mode (W2): the course is the parent of the student root (ISE453/ when the root is
# ISE453/work), and the tool is in course mode when <course>/handouts/course.json exists. Then
# course.json and work.json are read from handouts/, and a release is a file's arrival (below),
# never a date opened on the student's machine. Otherwise it is in sample mode, as before: the
# tool's own course/ folder is the course. The root is set where the tool starts (make_tool) and
# where a use-case run resets it, because course_file() and work_file() take no argument; with no
# root set (a test's own Tool, the ship check's) the tool is in sample mode.
const STUDENT_ROOT = Ref("")
course_parent() = isempty(STUDENT_ROOT[]) ? "" : dirname(rstrip(normpath(STUDENT_ROOT[]), ['\\', '/']))
course_mode() = (p = course_parent(); !isempty(p) && isfile(joinpath(p, "handouts", "course.json")))
course_file() = course_mode() ? joinpath(course_parent(), "handouts", "course.json") : joinpath(COURSE, "course.json")
# The homework questions and study-guide problems (iteration 7): what each item holds, by kind.
# Sample mode: course/work.json, its files in course/release/<item>/ standing in for the course's
# own, from which they are released into the student's work/<item>/ folder. Course mode:
# handouts/work.json, with no fallback to the sample's.
work_file() = course_mode() ? joinpath(course_parent(), "handouts", "work.json") : joinpath(COURSE, "work.json")
# ---------- where the student's work items live (contract 1) ----------
# The student root is the student's repository, and in it each work item is at the repository's
# root as 754 had it: hw1/hw1-q1.jl, proj1/, with reviews/, study-guide/, feedback/ and project/
# beside them. That holds in course mode, and wherever the root is itself a repository with no
# work/ folder in it, outside a use-case run. The sample's own folder keeps its items under work/
# (a use-case run makes a copy of it a repository too, and its scripts name work/hw1/...), so
# sample mode is as it always was.
# This is the one rule: every page and tool forms an item's folder with items_dir, and reads a
# relative path (relp's) as an item's with item_rel, so no second copy of it can drift.
repo_root(root) = course_mode() || Git.is_repo(root)       # the root is the student's repository itself
items_at_root(root) = course_mode() || (isempty(SCENARIOS) && Git.is_repo(root) && !isdir(joinpath(String(root), "work")))
items_dir(root) = items_at_root(root) ? String(root) : joinpath(String(root), "work")
items_prefix(root) = items_at_root(root) ? "" : "work/"      # what a relative path of an item starts with
item_path(t::Tool, item, parts...) = joinpath(items_dir(t.root), item, parts...)
# A relative path as the item folder's own ("hw1/hw1-q1.jl"), or nothing when it is not under the
# items folder: in sample mode "work/hw1/hw1-q1.jl" gives "hw1/hw1-q1.jl", and "hw1/..." or
# "personal/work/hw1/..." gives nothing; in course mode a nested work/ is an ordinary folder.
function item_rel(root, rel)
    r, p = String(rel), items_prefix(root)
    isempty(p) && return r
    return startswith(r, p) ? r[length(p)+1:end] : nothing
end
item_rel(t::Tool, rel) = item_rel(t.root, rel)
# A relative path of the item's file, as the pages show it: work/hw1/hw1-q1.jl, or hw1/hw1-q1.jl.
item_shown(t::Tool, parts...) = items_prefix(t.root) * join(parts, "/")
# Folders of a repository's root that are not work items (a name the items folder cannot hold
# when it is the root itself); every folder of the sample's work/ is one.
const NOT_ITEM_DIRS = Set(["personal", "lectures", "reviews", "feedback", "project", "sources", "study-guide",
                           "materials", "handouts", "originals", "released", "submitted", "data", "run"])
item_dir_name(root, name) = !items_at_root(root) ||
    (occursin(r"^[a-z0-9]+$", String(name)) && !(String(name) in NOT_ITEM_DIRS))

# The sample's release stand-in for an item: sample mode's only source, never read in course mode.
release_dir(item) = joinpath(COURSE, "release", item)
# Where a release can be, first folder first (D4): course mode, the student's own releases
# (work/feedback/<item>/: an earned answer, a homework solution, an agent question's next stage and
# its reference), then the shared ones (handouts/released/<item>/: an in-class answer, a posted
# solution with its problem text); sample mode, the stand-in, with its date gates.
function release_dirs(item)
    course_mode() || return [release_dir(item)]
    c = course_parent()
    return [joinpath(c, "work", "feedback", item), joinpath(c, "handouts", "released", item)]
end
# The file `name` of an item's release: the first folder holding it, "" when none does. In course
# mode no date opens a file: one not yet arrived is "not released yet".
function release_file(item, name)
    for d in release_dirs(item)
        p = joinpath(d, name)
        isfile(p) && return p
    end
    return ""
end
# The SHARED release alone, never the student's own repository: what a reach is decided by must be
# the course's copy (LinkUI.jl: "nothing the student writes"), and work/feedback/ is in the
# student's own clone, where a file can be made by hand. Course mode reads handouts/released/<item>/
# only; sample mode, the stand-in. An in-class activity's answer (its release lifts the activity's
# reach after class) and a work item's course copy (its header sets the item's reach) are read here.
function shared_release_file(item, name)
    d = course_mode() ? joinpath(course_parent(), "handouts", "released", item) : release_dir(item)
    p = joinpath(d, name)
    return isfile(p) ? p : ""
end
# The items that have a release folder anywhere release_dirs looks.
function release_items()
    bases = course_mode() ? [joinpath(course_parent(), "work", "feedback"), joinpath(course_parent(), "handouts", "released")] :
                            [joinpath(COURSE, "release")]
    return sort(unique([d for b in bases if isdir(b) for d in readdir(b) if isdir(joinpath(b, d))]))
end
# The course's own copy of a work item's starting script <item>/<q>.jl, which the student cannot
# edit: handouts/ beside the student root (staff-released, pulled read only), then materials/,
# then the shared release (sample mode: the stand-in), never work/feedback/; "" when none has it.
function course_script(t::Tool, item, q)
    up = dirname(rstrip(normpath(t.root), ['\\', '/']))
    for p in (joinpath(up, "handouts", item, "$q.jl"), joinpath(up, "materials", item, "$q.jl"), shared_release_file(item, "$q.jl"))
        !isempty(p) && isfile(p) && return p
    end
    return ""
end

# A submission is a file submitted/<stamp>-<stem>.jl beside the script.
function submissions(path; stage = 0)       # stage k: a workbench's copy sent with that stage
    dir = joinpath(dirname(path), "submitted")
    stem = splitext(basename(path))[1]
    isdir(dir) || return String[]
    tail = stage > 0 ? "-stage$stage" : ""
    return sort([m[1] for m in (match(Regex("^(\\d{4}-\\d\\d-\\d\\d_\\d{6})-" * replace(stem, "." => "\\.") * tail * "\\.jl\$"), f)
                                for f in readdir(dir)) if m !== nothing])
end

# Today's meeting: a sample calendar's own day (its dates are another term's), else the real
# date. PROTO_TODAY overrides both: "yyyy-mm-dd", or with a time ("yyyy-mm-ddTHH:MM"), of which only
# the date is the day (the page appends its own time; the review's clock rule takes the real clock's).
function today_for(c)
    haskey(ENV, "PROTO_TODAY") && return (date = String(first(strip(ENV["PROTO_TODAY"]), 10)), sample = false)
    sample = get(c, :sample, nothing)
    sample === nothing || return (date = String(sample.today), sample = true)
    return (date = string(Dates.today()), sample = false)
end

# What has been released to the student for one work item: the files in <item>/released/ of the items folder.
released(t::Tool, item) = (d = item_path(t, item, "released"); isdir(d) ? sort(readdir(d)) : String[])

# My scripts (his test of S2d: a script started under 2.2 holding 2.5's code could be found only
# by remembering it): every script of the student's in the course folder, most recently changed
# first, with where it belongs (a lecture, an assignment, Personal, else other) and the lectures
# whose code it uses. Not the starting copies (originals, released) nor the lectures' sources.
const NOT_MINE = Set(["originals", "sources", "released", "submitted", "run", "data"])
const USES = Dict{String,Tuple{Float64,Vector{String}}}()
function lectures_in(p)
    mt = mtime(p)
    hit = get(USES, p, nothing)
    hit !== nothing && hit[1] == mt && return hit[2]
    r = try
        isempty(lecture_root()) ? String[] : Lectures.lectures_used(lecture_root(), read(p, String))
    catch
        String[]
    end
    USES[p] = (mt, r)
    return r
end
function my_scripts(t::Tool)
    bystem = Dict{String,String}()
    try
        if !isempty(lecture_root())
            for L in Lectures.registry(lecture_root()).lectures
                bystem[L.stem] = L.id
            end
        end
    catch
    end
    out = Any[]
    for (dir, dirs, files) in walkdir(t.root)
        filter!(d -> !startswith(d, ".") && !(d in NOT_MINE), dirs)
        for f in files
            endswith(f, ".jl") || continue
            p = joinpath(dir, f)
            rel = relp(t, p)
            ps = split(rel, '/')
            home, id = if ps[1] == "lectures" && length(ps) == 2
                "lecture", get(bystem, replace(f, r"(\.student)?\.jl$" => ""), "")
            elseif ps[1] == "lectures" && length(ps) == 3 && occursin(r"^\d+\.\d+$", ps[2])
                "lecture", String(ps[2])
            elseif (ir = item_rel(t, rel); ir !== nothing && length(split(ir, '/')) == 2 && item_dir_name(t.root, split(ir, '/')[1]))
                "work", String(split(ir, '/')[1])
            elseif ps[1] == PERSONAL
                "personal", ""
            else
                "other", ""
            end
            push!(out, (rel = rel, name = f, home = home, id = id, mtime = mtime(p), uses = lectures_in(p)))
        end
    end
    return sort!(out; by = x -> -x.mtime)
end

# /api/course's result: the course's own fields, then any a feature adds (course_field!).
course_state(t::Tool) = with_course_fields(t, course_state_core(t))

# An in-class activity's course copy, course mode: the staff release puts the activity's whole folder
# in handouts/released/<activity id>/, and the script there, <basename of the activity's path>, is
# the copy the student cannot edit. "" outside course mode, with no id, or before it has arrived.
function ica_course_copy(a)
    course_mode() || return ""
    id, path = String(get(a, :id, "")), String(get(a, :path, ""))
    (occursin(r"^[A-Za-z0-9][A-Za-z0-9._-]*$", id) && !isempty(path)) || return ""
    p = joinpath(course_parent(), "handouts", "released", id, basename(path))
    return isfile(p) ? p : ""
end
# The activity of course.json whose work file is `full`: nothing when none is.
function ica_activity_at(t::Tool, full)
    course_mode() || return nothing
    c = try JSON3.read(read(course_file(), String)) catch; return nothing end
    for m in get(c, :meetings, [])
        a = get(m, :activity, nothing)
        (a === nothing || get(a, :path, nothing) === nothing) && continue
        normpath(joinpath(dirname(t.root), String(a.path))) == normpath(full) && return a
    end
    return nothing
end
function ica_course_copy_of(t::Tool, full)
    a = ica_activity_at(t, full)
    return a === nothing ? "" : ica_course_copy(a)
end

# First open of an activity, course mode: its script and every companion in the released folder
# except the stage and reference files (the workbench releases those) are copied into the script's
# own folder in work/. A file already there is the student's and is never overwritten.
function ica_start(t::Tool, path)
    a = nothing
    for m in (course_mode() ? JSON3.read(read(course_file(), String)).meetings : [])
        x = get(m, :activity, nothing)
        x !== nothing && get(x, :path, nothing) !== nothing && String(x.path) == String(path) && (a = x)
    end
    a === nothing && return (ok = false, reason = "No such activity.")
    full = normpath(joinpath(dirname(t.root), String(a.path)))
    startswith(full, joinpath(t.root, "")) || return (ok = false, reason = "No such activity.")
    src = ica_course_copy(a)
    isempty(src) && return (ok = false, reason = "The activity is not released yet: its script is not in the course folder.")
    made = String[]
    for f in sort(readdir(dirname(src)))
        (isfile(joinpath(dirname(src), f)) && !occursin(r"-(stage|reference)-\d+\.md$", f)) || continue
        to = joinpath(dirname(full), f)
        isfile(to) && continue
        mkpath(dirname(to))
        cp(joinpath(dirname(src), f), to)
        push!(made, f)
    end
    return (ok = isfile(full), rel = relp(t, full), made = made)
end

# An activity's facts (mode, group, ai, minutes): course.json's value where it gives one, else the
# `#! mode:` (group, ai, minutes) line of the script's own header, read from the course copy where
# there is one. A fact neither gives is absent. `full` is the activity's file; none, no header.
function activity_facts(t::Tool, a, full)
    h = Dict{String,String}()
    src = isfile(full) ? link_course_copy(t, full) : ica_course_copy(a)    # the copy alone, before the student's file is there
    if isfile(full) || !isempty(src)
        try
            h = Link.header(read(isempty(src) ? full : src, String))
        catch
        end
    end
    out = Pair{Symbol,Any}[]
    for k in (:mode, :group, :ai, :minutes)
        v = get(a, k, nothing)
        if v === nothing || isempty(strip(string(v)))
            hv = get(h, String(k), "")
            isempty(hv) && continue
            v = k in (:group, :minutes) ? tryparse(Int, hv) : hv
            v === nothing && continue
        end
        push!(out, k => v)
    end
    return (; out...)
end
function course_state_core(t::Tool)
    f = course_file()
    isfile(f) || return (course = nothing,)
    c = JSON3.read(read(f, String))
    acts = Dict{String,Any}()
    for m in c.meetings
        a = get(m, :activity, nothing)
        (a === nothing || get(a, :path, nothing) === nothing) && continue
        # The activity's path is written from the folder above the course folder (the prototype's
        # own folder, or a scenario run's), so a scenario's copy finds its own activity.
        full = normpath(joinpath(dirname(t.root), String(a.path)))
        ok = isfile(full) && startswith(full, joinpath(t.root, ""))
        file = ok ? relp(t, full) : ""
        # Course mode: the file is not there yet but its course copy has arrived, so the page offers the activity.
        avail = !ok && startswith(full, joinpath(t.root, "")) && !isempty(ica_course_copy(a))
        wb = isempty(file) ? nothing : wb_def(t, WB_HOSTS["ica"], file)     # a workbench activity names its stages and its key
        # A workbench activity is submitted once its last stage is sent: its stage copies count, not a plain Submit's.
        acts[String(a.path)] = merge((file = file, submitted = ok ? (wb === nothing ? submissions(full) : submissions(full; stage = wb.stages)) : String[],
                                      workbench = wb === nothing ? 0 : wb.stages, key = wb === nothing ? "" : file, available = avail),
                                     ok || avail ? activity_facts(t, a, full) : (;))
    end
    work = Dict{String,Any}()
    rel = Dict{String,Any}()
    subs = Dict{String,Any}()
    wdir = items_dir(t.root)
    if isdir(wdir)
        for d in readdir(wdir)
            (isdir(joinpath(wdir, d)) && item_dir_name(t.root, d)) || continue
            scripts = sort([f for f in readdir(joinpath(wdir, d)) if endswith(f, ".jl")])
            work[d] = scripts
            rel[d] = released(t, d)
            subs[d] = Dict(s => submissions(joinpath(wdir, d, s)) for s in scripts)
        end
    end
    itemsprefix = items_prefix(t.root)
    defs = isfile(work_file()) ? JSON3.read(read(work_file(), String)) : nothing
    lectures = isdir(joinpath(t.root, "sources")) ? sort(readdir(joinpath(t.root, "sources"))) : String[]
    # The student's own scripts (iteration 8b): the Personal folder's, and the lecture-script
    # copies opened from a class, so the page can tell what is started.
    jls(d) = isdir(d) ? sort([f for f in readdir(d) if endswith(f, ".jl") && isfile(joinpath(d, f))]) : String[]
    # A lecture's own scripts, started from it (his note after S2b): lectures/<id>/*.jl.
    ldir = joinpath(t.root, "lectures")
    lscripts = Dict{String,Any}(d => jls(joinpath(ldir, d)) for d in (isdir(ldir) ? readdir(ldir) : String[])
                                if occursin(r"^\d+\.\d+$", d) && isdir(joinpath(ldir, d)))
    return (course = c, activities = acts, work = work, released = rel, submitted = subs, itemsprefix = itemsprefix,
            workdefs = defs, lecturesources = lectures, today = today_for(c),
            personal = jls(joinpath(t.root, PERSONAL)), lectures = jls(joinpath(t.root, "lectures")), lecturescripts = lscripts,
            myscripts = my_scripts(t),
            other = isempty(OTHER_ROOT[]) ? nothing : (root = slash(OTHER_ROOT[]), name = basename(OTHER_ROOT[]), scripts = other_scripts()))
end

# A homework question or a study-guide problem, opened for the first time: its starting script
# and its problem text are released into work/<item>/ (in the course, from the instructor
# repository), and an agent question's first stage with them. Never overwrites what is there.
function start_work(t::Tool, item, q)
    occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", q) || return (ok = false, reason = "Not a work item.")
    # Sample mode: the stand-in's folder. Course mode: what has arrived (the starting script is the
    # course's own copy, handouts/<item>/<q>.jl, or a shared release), and nothing before.
    start = course_mode() ? course_script(t, item, q) : release_file(item, "$q.jl")
    if !any(isdir, release_dirs(item)) && isempty(start)
        return (ok = false, reason = course_mode() ? "$item is not released yet." : "Nothing is released for $item in this sample.")
    end
    dir = item_path(t, item)
    mkpath(dir)
    script = joinpath(dir, "$item-$q.jl")
    for (from, to) in ((start, script),
                       (release_file(item, "$q-problem.md"), joinpath(dir, "$item-$q-problem.md")))
        !isempty(from) && isfile(from) && !isfile(to) && cp(from, to)
    end
    isfile(script) || return (ok = false, reason = course_mode() ? "$item $q is not released yet." : "This sample has no starting script for $item $q.")
    first = release_file(item, "$q-stage-1.md")
    if !isempty(first)
        mkpath(joinpath(dir, "released"))
        to = joinpath(dir, "released", "$q-stage-1.md")
        isfile(to) || cp(first, to)
    end
    return (ok = true, rel = relp(t, script))
end

# An agent question's stage, submitted: the script as it stands is kept in submitted/, and the
# next stage is released with the reference for the one just submitted (round 15, card 13). In
# the course the release comes from the instructor repository; here from course/release/.
function submit_stage(t::Tool, s::Session, item, q, stage, text)
    save_text(s, text; force = true)
    dir = joinpath(dirname(s.path), "submitted")
    mkpath(dir)
    stamp = Dates.format(now(), "yyyy-mm-dd_HHMMSS")
    write(joinpath(dir, "$(stamp)-$(splitext(basename(s.path))[1])-stage$(stage).jl"), text)
    rdir = item_path(t, item, "released")
    mkpath(rdir)
    out = String[]
    for f in ("$q-reference-$stage.md", "$q-stage-$(stage + 1).md")
        from = release_file(item, f)
        isempty(from) && continue
        to = joinpath(rdir, f)
        isfile(to) || cp(from, to)
        push!(out, f)
    end
    return (ok = true, released = out, at = Dates.format(now(), "HH:MM"))
end

# The lines of a script that are code: not blank, not a comment, not a header line.
code_lines(text) = [String(strip(l)) for l in split(replace(String(text), "\r\n" => "\n"), '\n')
                    if !isempty(strip(l)) && !startswith(strip(l), "#")]
# Does `text` hold a code line of its own, one its starting copy `start` lacks?
function new_code(text, start)
    have = Dict{String,Int}()
    foreach(l -> (have[l] = get(have, l, 0) + 1), code_lines(start))
    for l in code_lines(text)
        get(have, l, 0) > 0 || return true
        have[l] -= 1
    end
    return false
end
# A file a photo's bytes begin like: JPEG, PNG, GIF, WebP or PDF, as PHOTO_TYPES names them.
function photo_bytes(path)
    b = try open(io -> read(io, 12), path) catch; UInt8[] end
    length(b) >= 4 || return false
    return b[1:3] == [0xff, 0xd8, 0xff] || b[1:4] == [0x89, 0x50, 0x4e, 0x47] || b[1:4] == codeunits("GIF8") ||
           b[1:4] == codeunits("%PDF") || (length(b) >= 12 && b[1:4] == codeunits("RIFF") && b[9:12] == codeunits("WEBP"))
end

# A real attempt, before anything is kept or released (754's rule: answer_status.jl's EMPTY_ATTEMPT
# and PHOTO_NOT_LINKED earn no answer). Script first: the problem's own script, holding a code line
# of the student's beyond its starting script. On paper: a photo of the work, there under By hand
# (hand/<item>-<p>-N.<ext>), which the attempt then names. "" when it is one, else why not.
function attempt_refusal(t::Tool, s::Union{Session,Nothing}, item, p, text, paper)
    (occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", p)) || return "Not a study-guide problem."
    if paper
        hd = item_path(t, item, "hand")
        ph = isdir(hd) ? [f for f in readdir(hd) if startswith(f, "$item-$p-") && haskey(PHOTO_TYPES, lowercase(splitext(f)[2])) &&
                                                     photo_bytes(joinpath(hd, f))] : String[]
        return isempty(ph) ? "An attempt on paper is a photo of the work: add one under By hand (a photo or a PDF of the " *
                             "worked page), then send the attempt. With no photo there is no attempt, and no answer comes back." : ""
    end
    (s === nothing || text === nothing) && return "Open the problem's script, work it, then send the attempt from it."
    own = item_shown(t, item, "$item-$p.jl")
    relp(t, s.path) == own || return "Send the attempt from the problem's own script, $own."
    start = course_script(t, item, p)
    new_code(String(text), isempty(start) ? "" : read(start, String)) ||
        return "The script holds no work of its own yet, so it is no attempt and earns no answer: write the problem's " *
               "steps in it (at least one line of code of its own) and run it, or work it on paper and send a photo."
    return ""
end
# The problem's answer, from the release folders (sample mode: the stand-in) into
# work/<item>/released/; true when it is there.
function release_answer(t::Tool, item, p)
    from = release_file(item, "$p-answer.md")
    rdir = item_path(t, item, "released")
    to = joinpath(rdir, "$p-answer.md")
    !isempty(from) && !isfile(to) && (mkpath(rdir); cp(from, to))
    return isfile(to)
end

# A study-guide attempt: a real one only (attempt_refusal), kept in submitted/, then the problem's
# answer is released (754's study guide held its answers on the server until a committed attempt).
# `release = false` keeps the answer back for the caller to release once the attempt is recorded.
function submit_attempt(t::Tool, s::Union{Session,Nothing}, item, p, text, paper; release::Bool = true)
    why = attempt_refusal(t, s, item, p, text, paper)
    isempty(why) || return (ok = false, reason = why, released = false, at = Dates.format(now(), "HH:MM"))
    dir = item_path(t, item)
    sdir = joinpath(dir, "submitted")
    mkpath(sdir)
    stamp = Dates.format(now(), "yyyy-mm-dd_HHMMSS")
    if s !== nothing && text !== nothing
        save_text(s, text; force = true)
        write(joinpath(sdir, "$(stamp)-$(splitext(basename(s.path))[1]).jl"), text)
    else
        write(joinpath(sdir, "$(stamp)-$item-$p-paper.txt"), "An attempt on paper, $(Dates.format(now(), "yyyy-mm-dd HH:MM")).\n")
    end
    return (ok = true, released = release && release_answer(t, item, p), at = Dates.format(now(), "HH:MM"))
end

# ---------- the site view (iteration S1, round 24): the lectures, from the course site ----------
# Where the lectures and their twins are: PROTO_LECTURES, else the course environment's folder,
# which on this machine is ISE453-dev (for students, the materials repository). Read only.
lecture_root() = (p = get(ENV, "PROTO_LECTURES", ""); isempty(p) ? course_env() : normpath(p))
cache_dir() = joinpath(dirname(ASSETS), "run")

# The site's sidebar, each lecture with what the course says of it: released (posted), its page on
# the site, its class day, and whether it has code (a student script).
function lecture_list(t = nothing)
    root = lecture_root()
    reg = Lectures.registry(root)
    c = isfile(course_file()) ? JSON3.read(read(course_file(), String)) : nothing
    bym = Dict{String,Any}()
    if c !== nothing
        for m in c.meetings
            L = get(m, :lecture, nothing)
            L === nothing && continue
            haskey(bym, String(L.id)) || (bym[String(L.id)] = (posted = get(L, :posted, false), url = get(L, :url, ""), date = String(m.date)))
        end
    end
    # Released: posted on the course site (round 24, card 4); the tool shows the posted page itself
    # (round 1 of the site view, cards 2 and 3), so a reading twin is no longer needed.
    lecs = [begin
                k = get(bym, L.id, (posted = false, url = "", date = ""))
                (id = L.id, short = L.short, topic = L.topic, stem = L.stem,
                 released = k.posted && !isempty(k.url),
                 code = isfile(Lectures.script_path(root, L)), url = k.url, date = k.date)
            end for L in reg.lectures]
    return (topics = [(name = tp.name, lectures = tp.lectures) for tp in reg.topics], lectures = lecs,
            xref = Lectures.xindex(root))
end

lecture_entry(id) = (l = filter(x -> x.id == id, lecture_list(nothing).lectures); isempty(l) ? nothing : l[1])
site_url(id) = (l = lecture_entry(id); l === nothing ? "" : String(l.url))

# A lecture's blocks, for the posted page's listings: each listing's first line names its block
# ("# Code block 13: ...", "# Model: ..."), as in the student script.
function lecture_info(t::Tool, id)
    root = lecture_root()
    L = Lectures.lec(root, id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    bs = Lectures.blocks(root, L)
    blocks = [(id = b.id, kind = String(b.kind), n = b.n, title = b.title, cell = b.cell, sec = b.sec,
               example = b.example, first = String(first(split(b.code, '\n'))))
              for b in bs if b.kind !== :setup]
    return (ok = true, id = id, title = L.id * ": " * L.short, url = site_url(id), stem = L.stem,
            blocks = blocks, code = isfile(Lectures.script_path(root, L)))
end

# ---------- the posted lecture page (round 1, cards 2 and 3) ----------
# The page as the course site serves it, fetched when a lecture is opened, kept in run/lecture-pages/,
# and checked again at most every five minutes (a conditional request: unchanged costs nothing).
# Served from the student's own tool, so the tool can add Run and Copy to its code blocks. Offline,
# the copy kept serves; with no copy yet, the course folder's own rendered site (_site/) if it has
# one (on the instructor's machine). PROTO_SITE_OFFLINE skips the site, for test runs.
const PAGE_CHECKED = Dict{String,Float64}()
const PAGE_STYLE = """
<style id="t453-site">
/* In the tool, the site's own navigation gives way to the tool's sidebar: the page is the lecture. */
#quarto-header, #quarto-sidebar, #quarto-sidebar-glass, .quarto-secondary-nav, #quarto-search-results { display: none !important; }
body { padding-top: 0 !important; }
#quarto-content { margin-top: 0 !important; }
</style>
"""
function lecture_page(id)
    root = lecture_root()
    L = Lectures.lec(root, id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    e = lecture_entry(id)
    (e === nothing || !e.released) && return (ok = false, reason = "Lecture $id is not posted yet.")
    url = String(e.url)
    dir = joinpath(cache_dir(), "lecture-pages")
    mkpath(dir)
    f = joinpath(dir, L.stem * ".html")
    mf = f * ".json"
    loc = joinpath(root, "_site", L.dir, L.stem * ".html")
    # In scenario mode (the instructor's machine), with PROTO_SITE=local, or in a course folder that
    # ships its own render and says so (a _site/.pages-first file: the Mac trial copy, whose
    # lectures are not posted yet), the course folder's own render comes first: the lecture as last
    # rendered, before it is posted.
    (!isempty(SCENARIOS) || get(ENV, "PROTO_SITE", "") == "local" || isfile(joinpath(root, "_site", ".pages-first"))) && isfile(loc) &&
        return (ok = true, html = read(loc, String), source = "local")
    if isempty(get(ENV, "PROTO_SITE_OFFLINE", "")) && time() - get(PAGE_CHECKED, id, 0.0) > 300
        hdr = Pair{String,String}[]
        if isfile(f) && isfile(mf)
            m = try JSON3.read(read(mf, String)) catch; nothing end
            if m !== nothing && get(m, :url, "") == url
                et, lm = String(get(m, :etag, "")), String(get(m, :modified, ""))
                isempty(et) || push!(hdr, "If-None-Match" => et)
                isempty(lm) || push!(hdr, "If-Modified-Since" => lm)
            end
        end
        try
            r = HTTP.get(url, hdr; status_exception = false, retry = false, connect_timeout = 10, readtimeout = 90)
            if r.status == 200 && occursin("<html", lowercase(String(r.body[1:min(end, 2000)])))
                tmp = f * ".part"
                write(tmp, r.body)
                mv(tmp, f; force = true)
                write(mf, JSON3.write((url = url, etag = HTTP.header(r, "ETag"), modified = HTTP.header(r, "Last-Modified"),
                                       fetched = Dates.format(now(), "yyyy-mm-dd HH:MM"))))
            end
            r.status in (200, 304) && (PAGE_CHECKED[id] = time())
        catch
        end
    end
    isfile(f) && return (ok = true, html = read(f, String), source = "site")
    isfile(loc) && return (ok = true, html = read(loc, String), source = "local")
    return (ok = false, reason = "Lecture $id could not be read from the course site, and no copy is kept here yet. Check the connection, then open it again.")
end
# The frame shares the dashboard's origin (the dashboard adds Run and Copy inside it), so nothing
# from outside may run there (docs/security.md, finding 2): the pages' KaTeX, which they load from
# jsDelivr, is pointed at the copy bundled in assets/katex/ as the page is served (the page itself,
# kept or in the course folder, is never changed), and the policy below lets scripts, styles and
# fonts come only from the dashboard itself. Inline code stays allowed: the page's own scripts are
# the course's render, inline by design (Quarto's embed-resources). A cross-origin frame (an
# embedded video) cannot reach the dashboard, so frames may come from https.
const LECTURE_CSP = join(["default-src 'none'",
                          "script-src 'self' 'unsafe-inline' 'unsafe-eval' data:",
                          "style-src 'self' 'unsafe-inline' data:",
                          "font-src 'self' data:",
                          "img-src 'self' data: blob: https:",
                          "media-src 'self' data: blob:",
                          "connect-src 'self'",
                          "frame-src https:",
                          "object-src 'none'", "base-uri 'none'", "form-action 'none'", "frame-ancestors 'self'"], "; ")
const KATEX_CDN = r"https://cdn\.jsdelivr\.net/npm/katex@[0-9A-Za-z.\-]+/dist/"
local_katex(html) = replace(html, KATEX_CDN => "/assets/katex/")
function lecture_page_response(id)
    p = lecture_page(id)
    hdrs = ["Content-Type" => "text/html; charset=utf-8", "Cache-Control" => "no-store",
            "Content-Security-Policy" => LECTURE_CSP, "Referrer-Policy" => "no-referrer", "X-Content-Type-Options" => "nosniff"]
    if !p.ok
        msg = replace(p.reason, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;")
        return HTTP.Response(200, hdrs, "<!doctype html><html><body style=\"font:15px system-ui;padding:24px;color:#39414b\"><p>$msg</p></body></html>")
    end
    html = local_katex(p.html)
    k = findfirst("</head>", html)
    html = k === nothing ? PAGE_STYLE * html : html[1:prevind(html, first(k))] * PAGE_STYLE * html[first(k):end]
    return HTTP.Response(200, hdrs, html)
end

# The lecture's script (the top bar's Script): its student script, copied once into lectures/ as
# the student's own to run and change; the lecture page's Run uses the same session. A newer
# lecture script replaces the copy only while the copy is as it was copied: a changed copy is the
# student's work and is kept (S2d; before, any newer lecture script overwrote it). A hidden file
# beside the copy holds the hash of what was copied.
copyhash(f) = string(hash(read(f)); base = 16)
function lecture_copy(t::Tool, L)
    src = Lectures.script_path(lecture_root(), L)
    isfile(src) || return ""
    dir = joinpath(t.root, "lectures")
    mkpath(dir)
    copy = joinpath(dir, L.stem * ".student.jl")
    mark = joinpath(dir, "." * L.stem * ".copied")
    asCopied = isfile(copy) && isfile(mark) && strip(read(mark, String)) == copyhash(copy)
    if !isfile(copy) || (asCopied && mtime(copy) < mtime(src))
        cp(src, copy; force = true)
        write(mark, copyhash(copy))
    end
    return copy
end
function lecture_script(t::Tool, id)
    L = Lectures.lec(lecture_root(), id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    c = lecture_copy(t, L)
    isempty(c) && return (ok = false, reason = "Lecture $id has no code of its own.")
    return (ok = true, rel = relp(t, c))
end

function lecture_snippet(id, ids)
    root = lecture_root()
    L = Lectures.lec(root, id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    return Lectures.snippet(root, L, String.(ids); env = course_env(), cachedir = cache_dir())
end

# A lecture page's Run: in the lecture's own session (a copy of its student script under
# lectures/, as the class's Script item made), running first whatever the block needs that the
# session has not run yet.
function lecture_run(t::Tool, id, ids, ran)
    root = lecture_root()
    L = Lectures.lec(root, id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    copy = lecture_copy(t, L)
    isempty(copy) && return (ok = false, reason = "Lecture $id has no code.")
    s = session!(t, copy)
    a = Lectures.assemble(root, L, String.(ids); ran = String.(ran), env = course_env(), cachedir = cache_dir())
    a.ok || return a
    isempty(strip(a.code)) && return (ok = true, ran = a.ran, value = nothing, error = nothing, outputs = [], out = "")
    r = ask(s, (:eval, a.code, "", ""))
    return merge(r.result, (ok = true, ran = a.ran, out = r.out, rel = relp(t, copy)))
end

# Packages' exported names are asked of the course environment once and cached in run/, so the
# first Copy is quick; done in the background when the tool starts.
function warm_exports()
    root = lecture_root()
    isempty(root) && return
    pk = Symbol[]
    for L in Lectures.registry(root).lectures
        try
            append!(pk, Lectures.lecture_packages(root, L))
        catch
        end
    end
    Lectures.ensure_exports!(pk, course_env(), cache_dir())
end

# Photos of hand work, kept beside the script in hand/ (W14, sketch E).
const PHOTO_TYPES = Dict(".png" => "image/png", ".jpg" => "image/jpeg", ".jpeg" => "image/jpeg",
                         ".gif" => "image/gif", ".webp" => "image/webp", ".pdf" => "application/pdf")
hand_dir(s::Session) = joinpath(dirname(s.path), "hand")
function photos(t::Tool, s::Session)
    stem = splitext(basename(s.path))[1]
    d = hand_dir(s)
    isdir(d) || return String[]
    return [relp(t, joinpath(d, f)) for f in sort(readdir(d)) if startswith(f, stem * "-") && haskey(PHOTO_TYPES, lowercase(splitext(f)[2]))]
end
function add_photo(t::Tool, s::Session, name, data)
    ext = lowercase(splitext(String(name))[2])
    haskey(PHOTO_TYPES, ext) || return (ok = false, reason = "A photo (PNG, JPEG, GIF, WebP) or a PDF, please.")
    bytes = base64decode(String(data))
    length(bytes) > 15_000_000 && return (ok = false, reason = "That file is over 15 MB.")
    d = hand_dir(s)
    mkpath(d)
    stem = splitext(basename(s.path))[1]
    n = length(photos(t, s)) + 1
    p = joinpath(d, "$stem-$n$ext")
    while isfile(p)
        n += 1
        p = joinpath(d, "$stem-$n$ext")
    end
    write(p, bytes)
    return (ok = true, rel = relp(t, p), photos = photos(t, s))
end
# The match of hand steps to script lines, kept beside the script as <stem>-match.json.
match_file(s::Session) = joinpath(dirname(s.path), splitext(basename(s.path))[1] * "-match.json")
read_match(s::Session) = isfile(match_file(s)) ? JSON3.read(read(match_file(s), String)) : nothing

# A file the activity's header names, beside the activity.
function named(s::Session, src, key)
    h = Kit.header(src)
    haskey(h, key) || return ""
    p = normpath(joinpath(dirname(s.path), h[key]))
    return isfile(p) ? p : ""
end

function load_file(t::Tool, s::Session)
    t.generation += 1
    s.mtime = mtime(s.path)
    src = read(s.path, String)
    h = Kit.header(src)
    bp, lp, pp = named(s, src, "blocks"), named(s, src, "lecture"), named(s, src, "problem")
    blocks = [(id = id, prompt = b.prompt, options = [(label = string(o.label), code = o.code) for o in b.options])
              for (id, b) in (isempty(bp) ? Dict() : Kit.blocksfile(bp))]
    return (path = s.path, name = basename(s.path), folder = dirname(s.path), text = src,
            rel = relp(t, s.path), header = h, title = get(h, "title", basename(s.path)),
            errors = get(h, "errors", "simple"),
            blocks = blocks, blocksfile = isempty(bp) ? "" : basename(bp),
            lecture = isempty(lp) ? [] : Kit.lectureblocks(lp), lecturefile = isempty(lp) ? "" : basename(lp),
            problem = isempty(pp) ? "" : read(pp, String),
            environment = isempty(s.envroot) ? course_env() : s.envroot, envkind = envkind(t, s.envroot),
            envfolder = isempty(s.envroot) ? "" : isother(relp(t, s.envroot)) ? slash(s.envroot) : relp(t, s.envroot),
            photos = photos(t, s), match = read_match(s))
end

# ---------- Open Julia here (round 17, card 1): the real REPL, in its own window ----------
# Julia's own REPL, started in a folder of the course folder, in that folder's environment: a
# Personal or project folder's own (packages added with ] stay there), or else a copy of the
# course environment made for that window alone, so the course's stays fixed (packages added in
# it last only for that window). In scenario mode nothing is opened: the command is returned.
#
# The window's command, by system (`os` is :windows, :mac or :other). On a Mac, Terminal is told
# through osascript to run a line that goes to the folder and starts Julia with the project and the
# banner, as Link.open_claude does: `open -a Terminal julia --args …` handed the arguments to
# Terminal, so a bare Julia opened in the home folder (the TA's Mac trial, 12/07). `exec` lets
# Julia's exit end the window's shell. Every path is quoted for the shell, then for AppleScript.
function repl_command(os::Symbol, julia, proj, banner, dir)
    if os === :windows
        # start's first quoted argument is the window's title; a title with a space is quoted.
        return `cmd /c start "ISE 453 Julia" $julia --project=$proj -L $banner`
    elseif os === :mac
        q = Link.shellquote
        line = "cd " * q(dir) * " && exec " * q(julia) * " --project=" * q(proj) * " -L " * q(banner)
        return Cmd(["osascript", "-e", "tell application \"Terminal\" to do script " * Link.applescript(line),
                                 "-e", "tell application \"Terminal\" to activate"])
    end
    return `x-terminal-emulator -e $julia --project=$proj -L $banner`
end
# A Julia window's own folder: the banner, and the copy of the course environment when the folder
# has no environment of its own. In scenario mode (nothing opens) it is made inside the scenario's
# folder and goes with it. Otherwise it is in the system's temporary folder, since the window can
# outlive the tool; a window's folder a week old is removed the next time one opens.
const REPL_PREFIX = "ise453-repl-"
function repl_dir(prefix)
    if !isempty(SCENARIOS)
        mkpath(SCENARIOS)
        return mktempdir(SCENARIOS; prefix = prefix, cleanup = false)
    end
    prune_repl_dirs()
    return mktempdir(; prefix = prefix, cleanup = false)
end
function prune_repl_dirs(; days = 7)
    for n in readdir(tempdir())
        startswith(n, REPL_PREFIX) || continue
        p = joinpath(tempdir(), n)
        try
            isdir(p) && time() - mtime(p) > days * 86400 && rm(p; recursive = true, force = true)
        catch
        end
    end
end
function open_repl(t::Tool, rel)
    p = inside(t, rel)
    isempty(p) && return (ok = false, reason = "That folder is outside the course folder and Other work.")
    dir = isdir(p) ? p : dirname(p)
    root = own_env_root(t, joinpath(dir, "x.jl"))
    kind = envkind(t, root)
    if !isempty(root)
        proj = ensure_own_env(root)
        isempty(proj) && return (ok = false, reason = "The course environment could not be found to copy.")
        whose = kind == "personal" ? "Personal folder" : kind == "folder" ? "folder" : "project"
        note = "This is the $(whose)'s own environment ($(kind == "folder" ? slash(root) : relp(t, root))/Project.toml): packages added here with ] stay here, and its scripts in the tool can use them."
    else
        env = course_env()
        isempty(env) && return (ok = false, reason = "The course environment could not be found.")
        proj = repl_dir(REPL_PREFIX * "env-")
        foreach(f -> isfile(joinpath(env, f)) && cp(joinpath(env, f), joinpath(proj, f)), ENV_FILES)
        note = "This window uses a copy of the course environment, so the course's stays as it is: a package added here with ] lasts only for this window. " *
               (isother(relp(t, dir)) ? "To keep packages with this folder, use Packages ▾ in the top bar." : "To keep a package, open Julia in a project folder.")
    end
    # One folder per window: the banner goes beside the environment's copy when there is one.
    banner = joinpath(isempty(root) ? proj : repl_dir(REPL_PREFIX), "banner.jl")
    write(banner, """
        println("ISE 453: Julia in ", $(repr(where_shown(t, dir))), ".")
        println($(repr(note)))
        println("pwd() is this folder; ? gives help, ] the packages, Backspace returns to julia>.")
        println($(repr("The dashboard is still open in your browser: " * (Sys.isapple() ? "Cmd+Tab or the Dock goes back to it; exit() ends Julia, and Cmd+W closes this window." : "Alt+Tab or the taskbar goes back to it; exit() closes this window."))))
        """)
    julia = joinpath(Sys.BINDIR, Base.julia_exename())
    # The REPL is a plain Julia: none of the tool's own settings reach it.
    env = filter(kv -> !(kv[1] in ("JULIA_LOAD_PATH", "JULIA_PROJECT")), collect(ENV))
    shown = "julia --project=$(slash(proj)) (in $(where_shown(t, dir)))"
    if !isempty(SCENARIOS)
        return (ok = true, dry = true, kind = kind, project = slash(proj), dir = relp(t, dir), command = shown, note = note)
    end
    try
        os = Sys.iswindows() ? :windows : Sys.isapple() ? :mac : :other
        run(setenv(Cmd(repl_command(os, julia, proj, banner, dir); dir = dir), env); wait = false)
    catch e
        return (ok = false, reason = "Julia's window could not be opened: " * sprint(showerror, e))
    end
    return (ok = true, dry = false, kind = kind, project = slash(proj), dir = relp(t, dir), command = shown, note = note)
end

function save_text(s::Session, text; force = false)
    !force && isfile(s.path) && mtime(s.path) != s.mtime && return false
    write(s.path, text)
    s.mtime = mtime(s.path)
    return true
end

# A GitHub account as a claim gives it: trimmed, a leading @ dropped, lowercased; GitHub's own
# rule (letters, digits, single inner dashes, at most 39) or it is refused (ICA-02's guards).
function account(x)
    a = lowercase(replace(strip(String(x)), r"^@" => ""))
    return occursin(r"^[a-z0-9](?:[a-z0-9]|-(?=[a-z0-9])){0,38}$", a) ? a : ""
end

# The Live view's values (staff/live.jl): the values a `#! results:` header names, from the fresh run Submit
# makes, in <stamp>-<stem>-results.json beside the submitted script, and sent with it. Without the header
# line there is no file. `missing` lists a name the script never defined; the student's Submit shows one note.
function results_note(miss)
    isempty(miss) && return ""
    return "Missing from the results: " * join(miss, ", ") * " (the script does not define " * (length(miss) == 1 ? "it" : "them") * ")."
end
function write_results!(path, activity, stage, result)
    rs = get(result, :results, nothing)
    rs === nothing && return nothing
    doc = (activity = String(activity), values = rs.values, missing = collect(String, rs.missing))
    stage === nothing || (doc = (activity = doc.activity, stage = Int(stage), values = doc.values, missing = doc.missing))
    open(io -> JSON3.write(io, doc), path, "w")
    return path
end
results_missing(result) = (rs = get(result, :results, nothing); rs === nothing ? String[] : collect(String, rs.missing))

function submit(s::Session, text, result; claim = nothing)
    dir = joinpath(dirname(s.path), "submitted")
    mkpath(dir)
    stamp = Dates.format(now(), "yyyy-mm-dd_HHMMSS")
    stem = splitext(basename(s.path))[1]
    script = joinpath(dir, "$(stamp)-$(stem).jl")
    write(script, text)
    if claim !== nothing
        # The group, as the one who submits names it: who, and when. In the course this goes
        # to GitHub with the submission and lands in each member's repository.
        open(joinpath(dir, "$(stamp)-$(stem)-claim.json"), "w") do io
            JSON3.write(io, (activity = stem, members = claim, at = Dates.format(now(), "yyyy-mm-ddTHH:MM:SS")))
        end
    end
    write_results!(joinpath(dir, "$(stamp)-$(stem)-results.json"), stem, nothing, result)
    lines = split(text, '\n')
    open(joinpath(dir, "$(stamp)-$(stem)-values.txt"), "w") do io
        println(io, "Submitted ", Dates.format(now(), "yyyy-mm-dd HH:MM:SS"), "  ", basename(s.path))
        for st in get(result, :steps, [])
            println(io, lpad(st.line, 4), " | ", strip(lines[st.line]), "  =>  ", st.short)
        end
        err = get(result, :error, nothing)
        err === nothing || println(io, "\nStopped at line ", err.line, ": ", err.simple)
    end
    # A marked by-hand question carries its photos and its match with it (W14).
    isfile(match_file(s)) && cp(match_file(s), joinpath(dir, "$(stamp)-$(stem)-match.json"))
    fd = figures_dir(s)
    isdir(fd) && cp(fd, joinpath(dir, "$(stamp)-$(stem)-figures"); force = true)
    return script
end

# ---------- Submit with push, and Update (the work pages, docs/work-pages.md) ----------
# The student root is the work repository, the course folder (t.root). Submit keeps its copies in
# submitted/ as before, then sends to GitHub by name (Git.submit): the script, its match, its hand
# photos and a group's claim, with a message the dashboard writes ("Submit hw1 q2"). Update
# fast-forwards work/ and the two read-only folders beside it, materials/ and handouts/ (ISE453/'s
# layout); it runs once at start and from the page's control. Git's own text goes to git.log.
const LAST_UPDATE = Ref{Any}(nothing)
git_log_dir() = isempty(SCENARIOS) ? joinpath(dirname(ASSETS), "run") : (isempty(RUNBASE[]) ? SCENARIOS : RUNBASE[])
function git_log(what, text)
    isempty(strip(text)) && return
    try
        d = git_log_dir()
        mkpath(d)
        open(joinpath(d, "git.log"), "a") do io
            println(io, "---- ", Dates.format(now(), "yyyy-mm-dd HH:MM:SS"), "  ", what)
            println(io, rstrip(Git.redact(text)))     # no remote's sign-in in the log (finding 4)
        end
    catch
    end
end
# The figures of a Submit's fresh run, as PNGs beside the script (his ruling of 12/12, card 2): in
# <stem>-figures/figure-<k>.png, in run order, the folder's old PNGs removed first. A PNG the
# script writes with save() is not part of this and is not sent. `submit` copies the folder.
figures_dir(s::Session) = joinpath(dirname(s.path), splitext(basename(s.path))[1] * "-figures")
ai_file(s::Session) = joinpath(dirname(s.path), splitext(basename(s.path))[1] * "-ai.md")
function write_figures!(s::Session, result)
    fd = figures_dir(s)
    isdir(fd) && for f in readdir(fd)
        endswith(f, ".png") && rm(joinpath(fd, f); force = true)
    end
    k = 0
    for o in get(result, :outputs, [])
        get(o, :kind, "") == "plot" || continue
        k == 0 && mkpath(fd)
        k += 1
        write(joinpath(fd, "figure-$k.png"), Base64.base64decode(String(get(o, :png, ""))))
    end
    return k
end
function submit_paths(t::Tool, s::Session, claimfile; results = nothing)
    rel = relp(t, s.path)
    (isother(rel) || startswith(rel, "..")) && return String[]
    paths = [rel]
    isfile(match_file(s)) && push!(paths, relp(t, match_file(s)))
    append!(paths, photos(t, s))
    claimfile !== nothing && isfile(claimfile) && push!(paths, relp(t, claimfile))
    results !== nothing && isfile(results) && push!(paths, relp(t, results))                 # the Live view's values
    fd = figures_dir(s)
    isdir(fd) && any(f -> endswith(f, ".png"), readdir(fd)) && push!(paths, relp(t, fd))   # card 2 (12/12)
    isfile(ai_file(s)) && push!(paths, relp(t, ai_file(s)))                                # card 8 (12/12)
    return paths
end
function submit_message(t::Tool, rel; group = false)
    ir = item_rel(t, rel)
    m = ir === nothing ? nothing : match(r"^([a-z0-9]+)/\1-([a-z0-9]+)\.jl$", ir)
    m === nothing || return "Submit $(m[1]) $(m[2])"
    return "Submit " * splitext(basename(rel))[1] * (group ? " for the group" : "")
end
function push_submission(t::Tool, s::Session, claimfile; group = false, body = nothing, results = nothing)
    paths = submit_paths(t, s, claimfile; results)
    isempty(paths) && return nothing
    # The course log's line (src/features/CourseLog.jl) goes with the submission, staged by name.
    logged = courselog_submit!(t, paths[1], body, copy(paths))
    append!(paths, logged)
    isempty(logged) || append!(paths, courselog_profile(t.root))      # the profile (Profile.jl), rebuilt from the log
    r = Git.submit(t.root, paths; message = submit_message(t, paths[1]; group))
    git_log("Submit " * join(paths, ", "), r.git)
    return r
end
function update_all(t::Tool)
    base = dirname(t.root)
    w = Git.update(t.root)
    m = Git.update(joinpath(base, "materials"); readonly = true)
    h = Git.update(joinpath(base, "handouts"); readonly = true)
    for (k, r) in (("work", w), ("materials", m), ("handouts", h))
        git_log("Update $k", r.git)
    end
    r = (at = Dates.format(now(), "HH:MM"), root = t.root, work = w, materials = m, handouts = h)
    LAST_UPDATE[] = r
    return r
end

# ---------- HTTP ----------
json(x; status = 200) = HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(x))

const CONTENT_TYPES = Dict(".js" => "text/javascript", ".css" => "text/css", ".woff2" => "font/woff2",
                           ".html" => "text/html; charset=utf-8", ".png" => "image/png", ".ico" => "image/x-icon")

function asset(name)
    path = normpath(joinpath(ASSETS, name))
    startswith(path, joinpath(ASSETS, "")) && isfile(path) || return HTTP.Response(404, "not found")
    ctype = get(CONTENT_TYPES, splitext(path)[2], "application/octet-stream")
    return HTTP.Response(200, ["Content-Type" => ctype], read(path))
end

# The page's key (the token): 64 hex digits from the system's random source, as the link's own, and
# compared in time independent of where the strings differ (docs/security.md, finding 5).
token_ok(t::Tool, s) = Link.secure_eq(String(s), t.token)
# The lecture frame's key (finding 2): it opens lecture pages (/lecpage) and nothing else, so the
# page's own key never sits in the frame's address. Made once, when first asked for.
const FRAME_TOKEN = Ref("")
frame_token() = (isempty(FRAME_TOKEN[]) && (FRAME_TOKEN[] = Link.new_token()); FRAME_TOKEN[])

# Each open page checks in with an id of its own (the X-Page header): every request it makes, and
# at least once a minute even while hidden. Closing one page (its /api/bye) stops the tool only
# when no other page has checked in lately, none has been opened since and none was reloaded
# (finding 6: before, a second window's check-ins did not count, and closing the first stopped it).
const PAGES = Dict{String,Float64}()
const PAGES_GONE = Set{String}()      # pages that said goodbye: what they send after it does not count
const PAGE_SERVED = Ref(0.0)          # when the page itself was last served (a reload, another window)
const PAGE_LIVE = 300.0               # seconds: a page seen this recently is open
const PAGES_LOCK = ReentrantLock()
function page_seen!(id)
    id = String(id)
    isempty(id) && return
    lock(PAGES_LOCK) do
        id in PAGES_GONE || (PAGES[id] = time())
    end
    return
end
pages_open(since) = lock(PAGES_LOCK) do
    PAGE_SERVED[] >= since || any(v -> time() - v < PAGE_LIVE, values(PAGES))
end
function schedule_exit(t::Tool, page = ""; grace = 3)
    haskey(ENV, "PROTO_STAY") && return
    page = String(page)
    isempty(page) || lock(PAGES_LOCK) do
        push!(PAGES_GONE, page)
        delete!(PAGES, page)
    end
    g, t0 = t.generation, time()
    @async begin
        sleep(grace)
        if t.generation == g && !pages_open(t0)
            println("Prototype: browser window closed, stopping.")
            foreach(s -> stop_worker(s.worker), values(t.sessions))
            exit(0)
        end
    end
end

# ---------- the hidden start (iteration 8b, round 18 card 4) ----------
# start.js starts the tool with no window. The tool says where it is in run/tool.url (the page's
# address with its token), removed when it stops, so a second start opens the running tool's page
# rather than starting another. A hidden tool cannot be closed by hand, so it also stops itself
# when no page has talked to it for PROTO_IDLE_MIN minutes (15; the page checks in each minute),
# unless a run is under way; never in scenario mode or with PROTO_STAY.
const LAST_SEEN = Ref(time())
runfile() = get(ENV, "PROTO_RUNFILE", joinpath(dirname(ASSETS), "run", "tool.url"))
# The address holds the page's key, so the file is the owner's alone where the system allows it
# (0600 on macOS and Linux, made so before the key is written; on Windows the tool's folder keeps
# the user profile's own permissions). docs/security.md, finding 3.
function write_runfile(url)
    f = runfile()
    mkpath(dirname(f))
    owner_only(f)
    write(f, url)
    atexit(() -> remove_runfile(url))
end
owner_only(f) = Sys.iswindows() || (touch(f); chmod(f, 0o600))
function remove_runfile(url)
    f = runfile()
    try
        isfile(f) && strip(read(f, String)) == url && rm(f)    # never another tool's file
    catch
    end
end
idle_minutes() = something(tryparse(Float64, get(ENV, "PROTO_IDLE_MIN", "15")), 15.0)
busy(t::Tool) = any(s -> s.progress !== nothing, values(t.sessions))
function watch_idle(t::Tool)
    (!isempty(SCENARIOS) || haskey(ENV, "PROTO_STAY")) && return
    limit = idle_minutes() * 60
    every = clamp(limit / 4, 1.0, 60.0)
    errormonitor(@async while true
        sleep(every)
        if time() - LAST_SEEN[] > limit && !busy(t)
            println("Prototype: no page for $(idle_minutes()) minutes, stopping.")
            flush(stdout)
            foreach(s -> stop_worker(s.worker), values(t.sessions))
            exit(0)
        end
    end)
end

latex_table() = Dict(k => v for (k, v) in REPL.REPLCompletions.latex_symbols)

# ---------- scenario mode: the use-case scripts (his note 37, 2026-12-04) ----------
# PROTO_SCENARIOS names a folder for the runs (scenarios.cmd sets it). Each scenario starts in a
# fresh copy of the student's starting course folder (the sample's originals folder), made in a new
# run folder there; the prototype's own course folder is never written, and nothing is ever deleted:
# a reset makes a new folder rather than clearing the old one.
const SCENARIOS = get(ENV, "PROTO_SCENARIOS", "")
const FIXTURE = normpath(joinpath(dirname(ASSETS), "activities", "originals"))
const RUNS = Ref(0)
const RUNBASE = Ref("")
const SCENARIO_RESET = Function[]     # (t, run) -> ..., each run after a fresh copy is made
scenario_log() = get(ENV, "PROTO_SCENARIO_LOG", joinpath(dirname(ASSETS), "logs"))

function scenario_reset!(t::Tool, today)
    isempty(RUNBASE[]) && (RUNBASE[] = joinpath(SCENARIOS, Dates.format(now(), "yyyy-mm-dd_HHMMSS")))
    RUNS[] += 1
    run = joinpath(RUNBASE[], "run-$(RUNS[])")
    mkpath(run)
    cp(FIXTURE, joinpath(run, "activities"))
    # Other work's stand-ins: the run's own home folder, with Documents and a folder for another
    # class, so a scenario picks a folder without touching the real one; no folder picked yet.
    HOME[] = joinpath(run, "home")
    mkpath(joinpath(HOME[], "Documents", "CE 305"))
    OTHER_ROOT[] = ""
    foreach(s -> stop_worker(s.worker), values(t.sessions))
    empty!(t.sessions)
    t.root = normpath(joinpath(run, "activities"))
    STUDENT_ROOT[] = t.root
    t.first = joinpath(t.root, "1-3-cycle-time.jl")
    session!(t, t.first)
    foreach(f -> f(t, run), SCENARIO_RESET)      # a feature's part of the fresh copy (the work pages: its git)
    if isempty(today)
        delete!(ENV, "PROTO_TODAY")
    else
        occursin(r"^\d{4}-\d\d-\d\d$", today) || return (ok = false, reason = "A date as yyyy-mm-dd.")
        ENV["PROTO_TODAY"] = today
    end
    return (ok = true, run = run, today = today)
end

# One line per judgment the instructor makes while watching, and the report of a full check.
function scenario_write(kind, body)
    dir = scenario_log()
    mkpath(dir)
    if kind == "verdict"
        open(joinpath(dir, "scenario-verdicts.jsonl"), "a") do io
            println(io, JSON3.write(body))
        end
        return (ok = true,)
    end
    f = joinpath(dir, "scenario-report-$(Dates.format(now(), "yyyy-mm-dd_HHMMSS")).json")
    write(f, JSON3.write(body))
    return (ok = true, file = f)
end

# ---------- features: the seams later work fills from files of its own (Phase 0) ----------
# A feature's server half is src/features/<Name>.jl, included at the end of this module (in file
# name order), so it sees everything here. It registers what it adds, and the handler's chain and
# course_state stay as they are:
#   route!("/api/name", (t, req, body) -> result)   an endpoint, looked up before the handler's own
#       chain; the token is checked first, body is the request's JSON (or nothing), and a result
#       that is not an HTTP.Response goes back as JSON.
#   course_field!(:name, t -> value)   a field added to /api/course's result (cstate.name on the page).
# Its page half is assets/features/<name>.js and .css, and its use-case steps
# assets/scenarios/<name>.js (scenario mode only): the page is served with a tag for each.
# PROTO_FEATURES names one more folder laid out the same way (<f>.jl, <f>.js, <f>.css,
# scenarios/<f>.js), served under /xfeatures/; the tests load their example feature from it.
const ROUTES = Dict{String,Function}()
const COURSE_FIELDS = Pair{Symbol,Function}[]
function route!(path::AbstractString, f::Function)
    startswith(path, "/api/") || error("A feature's route starts with /api/: $path")
    ROUTES[String(path)] = f
    return nothing
end
function course_field!(name::Symbol, f::Function)
    filter!(p -> p.first != name, COURSE_FIELDS)
    push!(COURSE_FIELDS, name => f)
    return nothing
end
# One feature's field failing leaves it nothing and the others as they are.
function with_course_fields(t::Tool, base)
    isempty(COURSE_FIELDS) && return base
    extra = Dict{Symbol,Any}()
    for (k, f) in COURSE_FIELDS
        extra[k] = try
            f(t)
        catch e
            println("Feature field $k: ", sprint(showerror, e))
            nothing
        end
    end
    return merge(base, NamedTuple(extra))
end
const XFEATURES = let p = get(ENV, "PROTO_FEATURES", "")
    isempty(p) ? "" : normpath(abspath(p))
end
feature_files(dir, ext) = isdir(dir) ? sort([f for f in readdir(dir) if endswith(f, ext) && isfile(joinpath(dir, f))]) : String[]
# The tags the page is served with: each feature's stylesheet in the head; its script after the
# page's own; in scenario mode, the use-case scripts, each feature's steps, then the runner.
function feature_tags(scenarios::Bool)
    roots = [("/assets/features/", joinpath(ASSETS, "features"))]
    isempty(XFEATURES) || push!(roots, ("/xfeatures/", XFEATURES))
    css = String[]
    js = String[]
    for (url, dir) in roots
        append!(css, ["<link rel=\"stylesheet\" href=\"$url$f\">" for f in feature_files(dir, ".css")])
        append!(js, ["<script src=\"$url$f\"></script>" for f in feature_files(dir, ".js")])
    end
    if scenarios
        push!(js, "<script src=\"/assets/scenarios.js\"></script>")
        sroots = [("/assets/scenarios/", joinpath(ASSETS, "scenarios"))]
        isempty(XFEATURES) || push!(sroots, ("/xfeatures/scenarios/", joinpath(XFEATURES, "scenarios")))
        for (url, dir) in sroots
            append!(js, ["<script src=\"$url$f\"></script>" for f in feature_files(dir, ".js")])
        end
        push!(js, "<script src=\"/assets/runner.js\"></script>")
    end
    return (head = join(css, "\n"), body = join(js, "\n"))
end
function with_feature_tags(html, scenarios::Bool)
    tg = feature_tags(scenarios)
    isempty(tg.head) || (html = replace(html, "</head>" => tg.head * "\n</head>"; count = 1))
    isempty(tg.body) || (html = replace(html, "</body>" => tg.body * "\n</body>"; count = 1))
    return html
end
function xfeature(name)
    isempty(XFEATURES) && return HTTP.Response(404, "not found")
    path = normpath(joinpath(XFEATURES, name))
    startswith(path, joinpath(XFEATURES, "")) && isfile(path) || return HTTP.Response(404, "not found")
    ctype = get(CONTENT_TYPES, splitext(path)[2], "application/octet-stream")
    return HTTP.Response(200, ["Content-Type" => ctype], read(path))
end

# The tab a request is about: its script, by its path under the course folder.
function tab(t::Tool, body)
    rel = body === nothing ? nothing : get(body, :rel, nothing)
    rel === nothing && return session!(t, t.first)
    path = inside(t, rel)
    (!isempty(path) && isfile(path) && endswith(path, ".jl")) || return nothing
    return session!(t, path)
end

function handler(t::Tool, req::HTTP.Request)
    uri = HTTP.URI(req.target)
    p = uri.path
    startswith(p, "/assets/") && return asset(p[9:end])
    startswith(p, "/xfeatures/") && return xfeature(p[12:end])
    if p == "/"
        token_ok(t, get(HTTP.queryparams(uri), "t", "")) || return HTTP.Response(403, "bad token")
        LAST_SEEN[] = PAGE_SERVED[] = time()
        html = replace(read(joinpath(ASSETS, "index.html"), String), "__TOKEN__" => t.token, "__FRAMETOKEN__" => frame_token())
        # The features' files, and the use-case scripts only in scenario mode.
        html = with_feature_tags(html, !isempty(SCENARIOS))
        return HTTP.Response(200, ["Content-Type" => "text/html; charset=utf-8", "Cache-Control" => "no-store"], html)
    end
    if p == "/photo"                     # a photo of hand work, for an <img> (the token in the query)
        q = HTTP.queryparams(uri)
        token_ok(t, get(q, "t", "")) || return HTTP.Response(403, "bad token")
        path = inside(t, get(q, "rel", ""))
        ext = lowercase(splitext(path)[2])
        (!isempty(path) && isfile(path) && haskey(PHOTO_TYPES, ext)) || return HTTP.Response(404, "not found")
        return HTTP.Response(200, ["Content-Type" => PHOTO_TYPES[ext], "Cache-Control" => "no-store"], read(path))
    end
    if p == "/lecpage"                   # the posted lecture page, for the tool's frame (the frame's own key in the query)
        q = HTTP.queryparams(uri)
        Link.secure_eq(String(get(q, "t", "")), frame_token()) || return HTTP.Response(403, "bad token")
        return lecture_page_response(String(get(q, "id", "")))
    end
    if p == "/link"                      # the course plugin's relay (Claude Code): the link's own token, never the page's
        LINK[] === nothing && return HTTP.Response(503, ["Content-Type" => "application/json"], "")
        req.method == "POST" || return HTTP.Response(405, "")
        st, out = Link.http_reply(LINK[], String(copy(req.body)), HTTP.header(req, "Authorization"),
                                  HTTP.header(req, "Host"), () -> link_ctx(t); origin = HTTP.header(req, "Origin"),
                                  wait = HTTP.header(req, "X-ISE453-Wait"))
        return HTTP.Response(st, ["Content-Type" => "application/json"], out)
    end
    token_ok(t, HTTP.header(req, "X-Token")) || return HTTP.Response(403, "bad token")
    LAST_SEEN[] = time()
    page_seen!(HTTP.header(req, "X-Page"))
    body = isempty(req.body) ? nothing : JSON3.read(req.body)

    fr = get(ROUTES, p, nothing)          # a feature's endpoint (route!), before the chain below
    if fr !== nothing
        r = fr(t, req, body)
        return r isa HTTP.Response ? r : json(r)
    end
    if p == "/api/ping" || p == "/api/alive"   # a second start finding this tool; the page's heartbeat
        return json((ok = true,))
    elseif p == "/api/browse"            # Other work's folder browser: one folder's subfolders
        return json(browse(body === nothing ? "" : get(body, :path, "")))
    elseif p == "/api/other"             # Other work: the folder the student picked
        return json(choose_other(t, get(body, :path, "")))
    elseif p == "/api/load"
        return json(load_file(t, session!(t, t.first)))
    elseif p == "/api/open"              # any script under the course folder, by its path there: a tab
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        return json(load_file(t, s))
    elseif p == "/api/close"             # a tab closed: its Julia session ends with it
        s = tab(t, body)
        if s !== nothing
            stop_worker(s.worker)
            delete!(t.sessions, s.path)
        end
        return json((ok = true,))
    elseif p == "/api/files"             # one folder of the course folder
        f = folder(t, get(body, :rel, ""))
        f === nothing && return json((ok = false,); status = 404)
        return json(f)
    elseif p == "/api/view"              # a text file shown beside the list, not opened
        path = inside(t, get(body, :rel, ""))
        (!isempty(path) && isfile(path)) || return json((ok = false,); status = 404)
        filesize(path) > 400_000 && return json((ok = true, text = nothing, size = filesize(path)))
        return json((ok = true, text = read(path, String), size = filesize(path)))
    elseif p == "/api/new"
        return json(new_script(t, String(get(body, :dir, "")), String(get(body, :name, "")),
                               String(get(body, :form, "new")), String(get(body, :title, "")), String(get(body, :lecture, ""))))
    elseif p == "/api/course"
        return json(course_state(t))
    elseif p == "/api/work-start"
        return json(start_work(t, String(get(body, :item, "")), String(get(body, :q, ""))))
    elseif p == "/api/lectures"          # the site view: the sidebar's topics and lectures
        return json(lecture_list(t))
    elseif p == "/api/lecture"           # a lecture's blocks, to match the posted page's listings
        return json(lecture_info(t, String(get(body, :id, ""))))
    elseif p == "/api/lecture-script"    # the top bar's Script: the lecture's student script, the student's copy
        return json(lecture_script(t, String(get(body, :id, ""))))
    elseif p == "/api/activity/start"    # In class, first open (course mode): the activity's starting files into work/
        return json(ica_start(t, String(get(body, :path, ""))))
    elseif p == "/api/snippet"           # Copy and Insert: a block with what it needs (note 52)
        return json(lecture_snippet(String(get(body, :id, "")), get(body, :blocks, String[])))
    elseif p == "/api/lecture-run"       # Run on a lecture page, in the lecture's own session
        return json(lecture_run(t, String(get(body, :id, "")), get(body, :blocks, String[]), get(body, :ran, String[])))
    elseif p == "/api/stage"
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        return json(submit_stage(t, s, String(body.item), String(body.q), Int(body.stage), String(body.text)))
    elseif p == "/api/attempt"
        s = get(body, :paper, false) ? nothing : tab(t, body)
        return json(submit_attempt(t, s, String(body.item), String(body.p), get(body, :text, nothing), get(body, :paper, false)))
    elseif p == "/api/photo"
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        return json(add_photo(t, s, get(body, :name, ""), get(body, :data, "")))
    elseif p == "/api/match"             # the match of hand steps to lines, saved as it is edited
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        write(match_file(s), JSON3.write(get(body, :match, [])))
        return json((ok = true,))
    elseif p == "/api/save"
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        save_text(s, String(body.text); force = get(body, :force, false)) ||
            return json((ok = false, reason = "changed"); status = 409)
        return json((ok = true,))
    elseif p == "/api/poll"
        s = tab(t, body)
        s === nothing && return json((changed = false,))
        changed = isfile(s.path) && mtime(s.path) != s.mtime
        return json((changed = changed, text = changed ? read(s.path, String) : nothing,
                     mtime = changed ? mtime(s.path) : s.mtime))
    elseif p == "/api/accept"            # take the version on disk as the current one
        s = tab(t, body)
        s === nothing || (s.mtime = mtime(s.path))
        return json((ok = true,))
    elseif p == "/api/run"
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        text = String(body.text)
        save_text(s, text; force = true)
        first, last = Int(get(body, :first, 0)), Int(get(body, :last, 0))
        if get(body, :block, false)       # Ctrl+Enter: the line, or the block it belongs to
            span = block_at(text, Int(get(body, :at, first)))
            span === nothing && return json((steps = [], outputs = [], error = nothing, nothing_to_run = true, out = ""))
            first, last = span
        end
        r = ask(s, (:run, text, s.path, first, last, Bool(get(body, :fresh, first == 0)), named(s, text, "blocks")))
        record_figures!(s.path, r.result; full = first == 0)
        return json(merge(r.result, (out = r.out,)))
    elseif p == "/api/eval"
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        r = ask(s, (:eval, String(body.code), String(body.text), named(s, String(body.text), "blocks")))
        return json(merge(r.result, (out = r.out,)))
    elseif p == "/api/help"               # ?name in the console: the REPL's help, in the session
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        r = ask(s, (:help, String(get(body, :query, ""))))
        return json(merge(r.result, (out = r.out,)))
    elseif p == "/api/incomplete"
        return json((incomplete = incomplete(get(body, :code, "")),))
    elseif p == "/api/repl"               # Open Julia here
        return json(open_repl(t, String(get(body, :rel, ""))))
    elseif p == "/api/submit"
        s = tab(t, body)
        s === nothing && return json((ok = false,); status = 404)
        text = String(body.text)
        save_text(s, text; force = true)
        r = ask(s, (:run, text, s.path, 0, 0, true, named(s, text, "blocks")))
        write_figures!(s, r.result)
        record_figures!(s.path, r.result)
        write_ai!(t, s)
        claim = get(body, :claim, nothing)
        members, refused = String[], String[]
        if claim !== nothing
            for x in claim
                a = account(x)
                isempty(strip(String(x))) && continue
                isempty(a) ? push!(refused, String(x)) : (a in members || push!(members, a))
            end
        end
        file = submit(s, text, r.result; claim = claim === nothing ? nothing : members)
        # Then to GitHub (Submit with push): the local copies stay; `git` says what GitHub made of it.
        g = push_submission(t, s, claim === nothing ? nothing : replace(file, r"\.jl$" => "-claim.json"); group = claim !== nothing, body,
                            results = replace(file, r"\.jl$" => "-results.json"))
        return json(merge(r.result, (out = r.out, file = slash(relpath(file, dirname(s.path))),
                                     at = Dates.format(now(), "HH:MM"), members = members, refused = refused, git = g,
                                     results_note = results_note(results_missing(r.result)))))
    elseif p == "/api/status"            # asked every second while Julia works; takes no lock
        s = tab(t, body)
        s === nothing && return json((busy = false, waiting = 0))
        return json(progress_report(s))
    elseif p == "/api/stop"
        s = tab(t, body)
        s === nothing && return json((ok = true, how = "idle"))
        return json(stop!(s))
    elseif p == "/api/latex"
        return json(latex_table())
    elseif p == "/api/scenario/reset" && !isempty(SCENARIOS)
        return json(scenario_reset!(t, String(get(body, :today, ""))))
    elseif p == "/api/scenario/verdict" && !isempty(SCENARIOS)
        return json(scenario_write("verdict", body))
    elseif p == "/api/scenario/report" && !isempty(SCENARIOS)
        return json(scenario_write("report", body))
    elseif p == "/api/record"
        # The record of use, for reviewing the design: one JSON line per action, in logs/
        # beside the prototype (kept out of git). The page shows that it is on and can pause it.
        dir = get(ENV, "PROTO_RECORD_DIR", joinpath(dirname(ASSETS), "logs"))   # tests write elsewhere
        mkpath(dir)
        open(joinpath(dir, "record-$(Dates.format(today(), "yyyy-mm-dd")).jsonl"), "a") do io
            for ev in get(body, :events, [])
                println(io, JSON3.write(merge(Dict{Symbol,Any}(pairs(ev)), Dict(:activity => String(get(body, :file, ""))))))
            end
        end
        return json((ok = true,))
    elseif p == "/api/bye"
        # Every open tab with changes not yet saved; never overwrites a file changed elsewhere.
        for x in (body === nothing ? [] : get(body, :texts, []))
            s = tab(t, x)
            s === nothing || save_text(s, String(x.text))
        end
        schedule_exit(t, HTTP.header(req, "X-Page"))
        return json((ok = true,))
    end
    return HTTP.Response(404, "not found")
end

function open_in_browser(url)
    cmd = Sys.isapple()   ? `open $url` :
          Sys.iswindows() ? Cmd(`cmd /c start "" $url`; windows_hide = true) :
                            `xdg-open $url`
    try
        run(cmd; wait = false)
    catch
        println("Could not open a browser; open the address above yourself.")
    end
end

# The tool for what it was started with: a script (its folder is the student root, as in a
# checkout) or a folder (the student root itself: ISE453/work, from the shipped launchers). A folder
# opens on one of the student's own scripts in Personal, the first there, or a new scratch.jl.
function make_tool(path::AbstractString)
    path = abspath(path)
    if isdir(path)
        root = normpath(path)
        pdir = joinpath(root, PERSONAL)
        have = isdir(pdir) ? sort([f for f in readdir(pdir) if endswith(f, ".jl") && isfile(joinpath(pdir, f))]) : String[]
        first = joinpath(pdir, isempty(have) ? "scratch.jl" : have[1])
        isfile(first) || (mkpath(pdir); write(first, "# A script of my own.\n"))
    else
        isfile(path) || error("no such file: $path")
        root, first = normpath(dirname(path)), normpath(path)
    end
    STUDENT_ROOT[] = root
    return Tool(Link.new_token(), root, normpath(first), 0, Dict{String,Session}())
end

function serve(path::AbstractString; port::Integer = 8790, open_browser::Bool = true)
    t = make_tool(path)
    session!(t, t.first)
    if !isempty(SCENARIOS)
        scenario_reset!(t, "")
        println("Scenario mode: each use-case script runs in a fresh copy under $(RUNBASE[]); judgments go to $(scenario_log()).")
    end
    env = course_env()
    println(isempty(env) ? "Scripts run WITHOUT the course environment: set PROTO_COURSE_ENV or write its folder in course-environment.txt." :
                           "Scripts run in the course environment: $env")
    # The use-case scripts run on their own port range: a browser keeps one store per address, so a
    # test run on the student's own port would leave its state in the student's tool (found 12/05).
    # The site view runs on 8990 beside the current view's 8790, and its use-case scripts on 9090.
    !isempty(SCENARIOS) && port in (8790, 8990) && (port += 100)
    errormonitor(@async try
        warm_exports()
    catch e
        println("Could not read the packages' names: ", sprint(showerror, e))
    end)
    port, sock = listenany(ip"127.0.0.1", port)
    url = "http://127.0.0.1:$port/?t=$(t.token)"
    isempty(SCENARIOS) && write_runfile(url)
    # The link: where Claude Code's relay finds this dashboard (~/.ise453/dashboard.json). Scenario
    # mode advertises into its own folder, so a use-case run never takes the student's link.
    LINK[] = try
        isempty(SCENARIOS) ? Link.advertise(port) : Link.advertise(port; dir = joinpath(SCENARIOS, "link"))
    catch e
        println("Could not advertise the link to Claude Code: ", sprint(showerror, e))
        nothing
    end
    # The address with its key goes to a console only (and in scenario mode, whose check reads it
    # from its own log): the hidden start's tool.log, which testers send, never holds the key.
    shown = stdout isa Base.TTY || !isempty(SCENARIOS) ? url :
            "http://127.0.0.1:$port/ (the address with its key is in run/tool.url)"
    println("ISE 453 course dashboard, prototype:  $shown\n(close the browser tab, or press Ctrl-C here, to stop)")
    flush(stdout)
    LAST_SEEN[] = time()
    watch_idle(t)
    # Update on start (the work pages): work/, materials/ and handouts/ from GitHub, never blocking.
    errormonitor(@async try
        update_all(t)
    catch e
        println("Update: ", sprint(showerror, e))
    end)
    open_browser && open_in_browser(url)
    try
        HTTP.serve(req -> handler(t, req), ip"127.0.0.1", port; server = sock)
    finally
        foreach(s -> stop_worker(s.worker), values(t.sessions))
        remove_runfile(url)
        LINK[] === nothing || Link.withdraw(LINK[])
    end
end

# The features' server halves (see "features" above): src/features/*.jl, then PROTO_FEATURES's.
for dir in (joinpath(@__DIR__, "features"), XFEATURES), f in feature_files(dir, ".jl")
    isempty(dir) || include(joinpath(dir, f))
end

end # module
