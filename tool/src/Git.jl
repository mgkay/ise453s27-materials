#=
Git: the student's work repository, driven by the dashboard with no assistant in the loop.

ISE 754 ran these steps through Claude Code skills (/submit v8 and _course/update_course.jl);
the dashboard runs them deterministically, so the rules those skills carried are kept here once:

- Submit stages what is being submitted BY NAME, one path at a time, never `-A` and never `.`,
  and commits only the named paths (`git commit -- <paths>`): work in progress beside them, and
  anything already staged by hand, stays out of the commit. In 754 a stage-everything step once
  submitted unfinished homework during an unrelated review; the pathspec was the fault.
- It brings the branch up to date from GitHub BEFORE staging, by fast-forward (submit's Step 2:
  feedback arrives as commits, and an unpulled one makes the push fail halfway). When this
  computer also holds a commit GitHub lacks, the two are combined with a plain merge, as 754's
  `pull --no-rebase` did; a conflict is undone at once and reported, never resolved here.
- It pushes, never with force, then confirms each named path on the remote with
  `git ls-tree origin/<branch>`: a push that worked can still have put a file in the wrong place.
- Update is fast-forward only (update_course.jl's ff_pull): it never merges, never touches an
  uncommitted file, and says which of the four things stopped it: no network, the sign-in,
  local changes in the way, or a history that has diverged.

Every result carries plain words a student can act on (`error`, `note`) and git's own text for
the log (`git`). The root, the student's work/ folder, is always an argument: nothing here knows
where it lives. Standard library only; git is run as a program.
=#
module Git

const REMOTE = "origin"

# git's own stalled-transfer abort, about five seconds (update_course.jl's NET), on every command
# that talks to GitHub.
const NET = ["-c", "http.lowSpeedLimit=1000", "-c", "http.lowSpeedTime=5"]

# One git operation at a time: the server answers requests concurrently, and two git commands
# writing one repository at once fail on its index.lock. Reentrant, so StudyGuide and Project
# can hold it around their own calls into this module.
const LOCK = ReentrantLock()
locked(f) = lock(f, LOCK)

"""
    run_git(root, args...; log = nothing, net = false) -> (code, out, err)

One git command in `root`, capturing both streams; never throws (`code == -1` when git could not
be started at all). Pathspecs are literal (no glob magic in a named path), file names come back
unquoted, messages in English (the error texts are read), and git never waits at a prompt: the
server has no terminal. With `log`, the command and what it printed are appended there.
"""
function run_git(root, args...; log = nothing, net = false)
    argv = String[string(a) for a in args]
    pre = net ? vcat(["-c", "core.quotepath=false"], NET) : ["-c", "core.quotepath=false"]
    cmd = addenv(Cmd(`git $pre $argv`; dir = String(root), windows_hide = true),
                 "GIT_TERMINAL_PROMPT" => "0", "GIT_LITERAL_PATHSPECS" => "1", "LC_ALL" => "C")
    out, err = IOBuffer(), IOBuffer()
    code = try
        run(pipeline(ignorestatus(cmd); stdout = out, stderr = err)).exitcode
    catch e
        print(err, sprint(showerror, e))
        -1
    end
    o, e = String(take!(out)), String(take!(err))
    if log !== nothing
        println(log, "\$ git ", redact(join(argv, " ")))
        isempty(strip(o)) || println(log, redact(rstrip(o)))
        isempty(strip(e)) || println(log, redact(rstrip(e)))
    end
    return (code = code, out = o, err = e)
end

"""
    redact(text) -> String

`text` with what signs in to a remote taken out: the user and password (or token) of any
`scheme://user:pass@host` address, a token-like query value (`?access_token=...`), and GitHub's
own token forms (`ghp_...`, `github_pat_...`). Everything git prints goes through it before it
reaches a log or the page (git's address for origin can carry a token; docs/security.md,
finding 4). What git itself is given is never changed.
"""
function redact(s::AbstractString)
    s = replace(String(s), r"([A-Za-z][A-Za-z0-9+.\-]*://)[^/\s'\"<>]+@" => s"\1***@")
    s = replace(s, r"([?&](?:access_token|private_token|oauth_token|token|key|password|pass|pwd|auth|secret|sig)=)[^&\s'\"<>#]+"i => s"\1***")
    return replace(s, r"\b(?:gh[pousr]_[A-Za-z0-9]{16,}|github_pat_[A-Za-z0-9_]{16,})" => "***")
end

lines(s) = [String(l) for l in split(s, r"\r?\n") if !isempty(strip(l))]

"Is `root` a git repository's own folder (a `.git` inside it, as 754's scripts test)?"
is_repo(root) = isdir(String(root)) && ispath(joinpath(String(root), ".git"))

"A ref's commit, or nothing."
function rev(root, ref)
    r = run_git(root, "rev-parse", "--verify", "--quiet", "$ref^{commit}")
    return r.code == 0 ? String(strip(r.out)) : nothing
end

is_ancestor(root, a, b) = run_git(root, "merge-base", "--is-ancestor", a, b).code == 0

function count_commits(root, range)
    r = run_git(root, "rev-list", "--count", range)
    return r.code == 0 ? something(tryparse(Int, strip(r.out)), 0) : 0
end

"The branch checked out, or nothing (a detached HEAD)."
function branch(root)
    r = run_git(root, "symbolic-ref", "--quiet", "--short", "HEAD")
    return r.code == 0 ? String(strip(r.out)) : nothing
end

"""
    upstream(root) -> "origin/main"

The branch's upstream (as answer_status.jl reads it, `@{u}`), else origin/<branch>, else
origin/main.
"""
function upstream(root)
    r = run_git(root, "rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{u}")
    r.code == 0 && !isempty(strip(r.out)) && return String(strip(r.out))
    b = branch(root)
    return "$REMOTE/$(something(b, "main"))"
end

# ---------- plain words ----------

# Signs, in git's own English, that GitHub was reached and refused the sign-in. Anything else that
# fails on the network is read as "could not be reached", whose words also name the sign-in, so a
# phrase this list misses never blames the student's own work (update_course.jl's lesson: a
# phrase list always fails toward its default, so the default must be the harmless one).
const SIGNIN_HINTS = ("authentication failed", "could not read username", "could not read password",
                      "terminal prompts disabled", "invalid username or password", "invalid credentials",
                      "bad credentials", "denied", "error: 401", "error: 403", "repository not found")

"`:signin` or `:offline`, from the text of a failed fetch or push."
netkind(err) = (e = lowercase(err); any(h -> occursin(h, e), SIGNIN_HINTS) ? :signin : :offline)

"""
    words(kind; files, readonly, committed) -> String

What a student reads for each kind of failure: what happened, that nothing was lost, and the one
thing to do next. No git commands: the dashboard does the git.
"""
function words(kind; files = String[], readonly = false, committed = false)
    list = join(files, ", ")
    w = if kind === :not_a_repo
        "This folder is not a git repository yet, so nothing can be sent from it or brought into it. " *
        "The course setup makes it by cloning; run that step first."
    elseif kind === :no_git
        "Git is not installed on this computer, or the dashboard cannot find it, so nothing can be " *
        "sent or brought in."
    elseif kind === :detached
        "This repository is not on a branch (git calls this a detached HEAD), so nothing can be sent. " *
        "Ask the teaching staff to put it back on main."
    elseif kind === :no_remote
        "This repository has no GitHub address (no remote named origin), so nothing can be sent or " *
        "brought in."
    elseif kind === :offline
        "GitHub could not be reached, so nothing was sent or brought in. Check the internet " *
        "connection and try again; if the connection works, the GitHub sign-in on this computer may " *
        "have expired."
    elseif kind === :signin
        "GitHub did not let this computer in, so nothing was sent or brought in. The GitHub sign-in " *
        "on this computer has probably expired: sign in to GitHub again, then try again."
    elseif kind === :local_changes && readonly
        "This folder could not be updated: it is a read-only copy of the course's, and something " *
        "was changed in it$(isempty(list) ? "" : " ($list)"). Nothing was brought in and nothing was lost."
    elseif kind === :local_changes
        "New files from GitHub would overwrite changes on this computer that are not submitted yet" *
        "$(isempty(list) ? "" : " ($list)"). Nothing was brought in and nothing was lost. Submit " *
        "those files, or undo the changes, then try again."
    elseif kind === :diverged && readonly
        "This folder could not be updated: it is a read-only copy of the course's, and it holds a " *
        "commit the course's copy lacks. Nothing was brought in and nothing was lost."
    elseif kind === :diverged
        "This computer holds submitted work that has not reached GitHub, and GitHub has new work " *
        "too, so the two must be combined before either moves. Nothing was brought in and nothing " *
        "was lost. Submit again: Submit combines the two and sends the work."
    elseif kind === :conflict
        "$list changed both on this computer and on GitHub (from another computer, the GitHub " *
        "website, or the teaching staff), and the two versions cannot be combined automatically. " *
        "Nothing was sent and nothing was lost: the version on this computer is unchanged. Ask the " *
        "teaching staff for help with $(length(files) == 1 ? "this file" : "these files")."
    elseif kind === :no_identity
        "Git does not know yet whose work this is (no user.name and user.email in this " *
        "repository), so nothing was committed. The course setup sets them; ask the teaching staff " *
        "if this message stays."
    elseif kind === :ignored
        "$list is in a part of the folder that git is told to ignore (.gitignore), so it cannot be " *
        "submitted."
    elseif kind === :bad_path
        "$(isempty(list) ? "This" : list) cannot be submitted: each item must be a file or folder " *
        "that is there, inside the work folder, named on its own."
    elseif kind === :busy
        "Another git program is working in this folder, or one stopped partway (git's index.lock " *
        "is there). Close other git programs and try again; if this stays, ask the teaching staff."
    elseif kind === :rejected
        "GitHub refused the push although it could be reached, so nothing was sent. Ask the " *
        "teaching staff; git's message is in the log."
    elseif kind === :missing
        "The push went through, but GitHub does not show $list as it is on this computer. Submit " *
        "again; if this stays, ask the teaching staff."
    else
        "Git stopped with an error. Nothing was lost; git's message is in the log."
    end
    if committed && kind in (:offline, :signin, :conflict, :local_changes, :rejected)
        w *= " The work is saved in a commit on this computer, so it is not lost: once this is " *
             "settled, Submit again sends it."
    end
    return w
end

# ---------- the common steps ----------

"Can anything be done here at all? `(kind = :ok, branch)` or the reason not."
function preflight(root, log)
    is_repo(root) || return (kind = :not_a_repo, branch = "")
    r = run_git(root, "symbolic-ref", "--quiet", "--short", "HEAD"; log)
    r.code == -1 && return (kind = :no_git, branch = "")
    r.code == 0 || return (kind = :detached, branch = "")
    b = String(strip(r.out))
    run_git(root, "remote", "get-url", REMOTE; log).code == 0 || return (kind = :no_remote, branch = b)
    return (kind = :ok, branch = b)
end

"""
    fetch_remote(root; log = nothing) -> (ok, kind, error)

`git fetch origin`: brings GitHub's state into the remote-tracking refs and changes no file the
student can see.
"""
function fetch_remote(root; log = nothing)
    is_repo(root) || return (ok = false, kind = :not_a_repo, error = words(:not_a_repo))
    f = run_git(root, "fetch", "--quiet", REMOTE; log, net = true)
    f.code == 0 && return (ok = true, kind = :ok, error = "")
    k = f.code == -1 ? :no_git : netkind(f.err)
    return (ok = false, kind = k, error = words(k))
end

# The files git names after "would be overwritten by merge:" (tab-indented, one a line).
overwritten(err) = [String(strip(l)) for l in split(err, r"\r?\n") if startswith(l, "\t")]

function changed_files(root, from, to)
    r = from === nothing ? run_git(root, "ls-tree", "-r", "--name-only", to) :
                           run_git(root, "diff", "--name-only", from, to)
    return r.code == 0 ? lines(r.out) : String[]
end

"""
    integrate!(root, branch, log; merge) -> (state, changed, files, commits, ahead, behind)

Brings HEAD level with origin/<branch> as far as the rules allow, after a fetch:
`:empty` (GitHub has no such branch yet), `:same`, `:ahead` (only this computer moved),
`:ff` (fast-forwarded; `changed` lists what came), `:blocked` (a fast-forward or merge refused
because a local change is in the way; `files`), `:diverged` (both moved and `merge` is false),
`:merged` (both moved; combined by a merge commit), `:conflict` (the merge conflicted and was
undone; `files`).
"""
function integrate!(root, br, log; merge::Bool)
    ref = "$REMOTE/$br"
    none = String[]
    there = rev(root, "refs/remotes/$ref")
    there === nothing && return (state = :empty, changed = none, files = none, commits = 0, ahead = 0, behind = 0)
    here = rev(root, "HEAD")
    here == there && return (state = :same, changed = none, files = none, commits = 0, ahead = 0, behind = 0)
    if here !== nothing && is_ancestor(root, there, here)
        return (state = :ahead, changed = none, files = none, commits = 0,
                ahead = count_commits(root, "$there..$here"), behind = 0)
    end
    if here === nothing || is_ancestor(root, here, there)
        n = here === nothing ? count_commits(root, there) : count_commits(root, "$here..$there")
        r = run_git(root, "merge", "--ff-only", "--quiet", ref; log)
        r.code == 0 || return (state = :blocked, changed = none, files = overwritten(r.err), commits = 0, ahead = 0, behind = n)
        return (state = :ff, changed = changed_files(root, here, there), files = none, commits = n, ahead = 0, behind = 0)
    end
    ahead, behind = count_commits(root, "$there..$here"), count_commits(root, "$here..$there")
    merge || return (state = :diverged, changed = none, files = none, commits = 0, ahead = ahead, behind = behind)
    r = run_git(root, "merge", "--no-edit", "--quiet", ref; log)
    if r.code != 0
        if rev(root, "MERGE_HEAD") !== nothing
            u = run_git(root, "diff", "--name-only", "--diff-filter=U"; log)
            run_git(root, "merge", "--abort"; log)
            return (state = :conflict, changed = none, files = lines(u.out), commits = 0, ahead = ahead, behind = behind)
        end
        return (state = :blocked, changed = none, files = overwritten(r.err), commits = 0, ahead = ahead, behind = behind)
    end
    return (state = :merged, changed = changed_files(root, here, "HEAD"), files = none, commits = behind, ahead = ahead, behind = 0)
end

# ---------- update ----------

"""
    update(root; readonly = false)
        -> (ok, kind, error, note, changed, commits, ahead, git)

Fast-forward the repository at `root` from GitHub (update_course.jl's ff_pull, for work/,
materials/ or handouts/). `changed` lists the files that came in and `commits` how many commits;
`ahead` counts commits here that GitHub lacks (they go with the next Submit). It never merges and
never touches an uncommitted file. `kind` on failure: `:offline`, `:signin`, `:local_changes`
(a change here is in the way; nothing was pulled), `:diverged` (both sides moved), or
`:not_a_repo`, `:no_remote`, `:detached`, `:no_git`. `readonly = true` words the failures for
materials/ and handouts/, which a student never edits.
"""
function update(root; readonly::Bool = false)
    locked() do
        log = IOBuffer()
        root = String(root)
        res(; ok = false, kind = :ok, error = "", note = "", changed = String[], commits = 0, ahead = 0) =
            (ok = ok, kind = kind, error = error, note = note, changed = changed, commits = commits,
             ahead = ahead, git = String(take!(log)))
        pre = preflight(root, log)
        pre.kind === :ok || return res(kind = pre.kind, error = words(pre.kind))
        f = fetch_remote(root; log)
        f.ok || return res(kind = f.kind, error = f.error)
        s = integrate!(root, pre.branch, log; merge = false)
        if s.state === :ff
            n = s.commits
            return res(ok = true, changed = s.changed, commits = n,
                       note = "$n new commit$(n == 1 ? "" : "s") from GitHub: $(join(s.changed, ", ")).")
        elseif s.state === :ahead
            n = s.ahead
            return res(ok = true, ahead = n,
                       note = "Nothing new on GitHub. $n commit$(n == 1 ? "" : "s") on this computer " *
                              "$(n == 1 ? "has" : "have") not reached GitHub yet; Submit sends them.")
        elseif s.state === :blocked
            return res(kind = :local_changes, error = words(:local_changes; files = s.files, readonly))
        elseif s.state === :diverged
            return res(kind = :diverged, ahead = s.ahead, error = words(:diverged; readonly))
        end
        return res(ok = true, note = "Up to date: nothing new on GitHub.")   # :same or :empty
    end
end

# ---------- submit ----------

"""
A named path, made safe: relative, inside `root`, there on disk, not the whole folder and not
git's own. Returns the path with forward slashes, or nothing.
"""
function clean_path(root, p)
    s = replace(strip(string(p)), '\\' => '/')
    isempty(s) && return nothing
    (startswith(s, "/") || occursin(r"^[A-Za-z]:", s)) && return nothing
    parts = [x for x in split(s, '/') if !isempty(x) && x != "."]
    isempty(parts) && return nothing                       # "." is the whole folder: never
    (any(==(".."), parts) || any(x -> lowercase(x) == ".git", parts)) && return nothing
    ispath(joinpath(root, parts...)) || return nothing
    return join(parts, "/")
end

"""
A named path that is well formed (relative, inside `root`, not git's own, not the whole folder) but
not on disk: its parts with forward slashes, else nothing. The one a misplaced file is looked for under.
"""
function missing_path(root, p)
    s = replace(strip(string(p)), '\\' => '/')
    isempty(s) && return nothing
    (startswith(s, "/") || occursin(r"^[A-Za-z]:", s)) && return nothing
    parts = [x for x in split(s, '/') if !isempty(x) && x != "."]
    isempty(parts) && return nothing
    (any(==(".."), parts) || any(x -> lowercase(x) == ".git", parts)) && return nothing
    ispath(joinpath(root, parts...)) && return nothing
    return join(parts, "/")
end

"""
    namesakes(root, rel) -> Vector{String}

The files elsewhere under `root` (never under .git) with the same name as `rel`, as paths relative
to `root` with forward slashes, sorted: where a file saved in the wrong folder would be.
"""
function namesakes(root, rel)
    name = basename(rel)
    out = String[]
    seen = 0
    for (dir, dirs, files) in walkdir(String(root))
        filter!(d -> lowercase(d) != ".git", dirs)
        seen += length(files) + length(dirs)
        seen > 100_000 && break
        name in files || continue
        found = replace(relpath(joinpath(dir, name), root), '\\' => '/')
        found == rel || push!(out, found)
    end
    return sort(out)
end

"Move `from` to `to` (relative to `root`): `git mv` when git tracks it, else a plain move. Returns whether it is done and whether git holds the old path (so its removal is committed too)."
function move_file!(root, from, to, log)
    tracked = run_git(root, "ls-files", "--error-unmatch", "--", from; log).code == 0
    mkpath(dirname(joinpath(root, split(to, '/')...)))
    if tracked
        return (ok = run_git(root, "mv", "--", from, to; log).code == 0, tracked = true)
    end
    ok = try
        mv(joinpath(root, split(from, '/')...), joinpath(root, split(to, '/')...)); true
    catch
        false
    end
    return (ok = ok, tracked = false)
end

"The `ls-tree -r` lines for one path at one ref: mode, type, object and path."
function tree_entries(root, ref, p, log)
    r = run_git(root, "ls-tree", "-r", ref, "--", p; log)
    return r.code == 0 ? lines(r.out) : String[]
end

"Does GitHub hold path `p` exactly as HEAD does? (submit's confirmation, by ls-tree)"
function on_remote(root, br, p, log)
    here = tree_entries(root, "HEAD", p, log)
    isempty(here) && return false
    there = Set(tree_entries(root, "refs/remotes/$REMOTE/$br", p, log))
    return all(in(there), here)
end

function commit_kind(err)
    e = lowercase(err)
    occursin("index.lock", e) && return :busy
    (occursin("user.email", e) || occursin("user.name", e) || occursin("tell me who you are", e) ||
     occursin("empty ident", e)) && return :no_identity
    return :failed
end

default_message(rels) = (m = "Submit " * join(rels, ", "); length(m) > 72 ? first(m, 69) * "..." : m)

"""
    submit(root, paths; message = "")
        -> (ok, kind, error, note, commit, committed, pushed, missing, paths, pulled, want, found, asked, message, git)

Submit the named files or folders of the repository at `root` (paths relative to it):

1. fetch, and fast-forward if GitHub moved (feedback arrives as commits), before staging anything;
   a local change in the way stops here with nothing changed (`:conflict` when it is one of the
   named files, `:local_changes` otherwise);
2. stage each named path on its own (`git add -- <path>`; never `-A`, never `.`);
3. commit only those paths, with `message`, if anything in them changed (`committed`);
4. if this computer also held a commit GitHub lacks, combine the two with a merge (a conflict is
   undone and reported as `:conflict`), then push (never forced); if GitHub moved in the
   meantime, once more;
5. confirm each named path with `git ls-tree origin/<branch>` (`missing` lists any GitHub does not
   hold as HEAD does).

A path that is not on disk is looked for by name elsewhere in the folder (never under .git). Exactly one
namesake: nothing is changed and the result is `:misplaced` (`want`, `found`, and the paths `asked`);
submit again with `move = true` and the file is moved there (`git mv` when tracked, else a plain move)
and submitted. None, or several: refused as `:bad_path`, as before.

`ok` only when the push landed and nothing is missing. Offline, the commit is still made, so the
work and its time are kept, and the next Submit sends it (`committed`, not `pushed`). `pulled`
lists what came in from GitHub on the way; `commit` is HEAD's id after it all.
"""
function submit(root, paths; message::AbstractString = "", move::Bool = false)
    locked() do
        log = IOBuffer()
        root = String(root)
        rels = String[]
        res(; ok = false, kind = :ok, error = "", note = "", commit = "", committed = false,
            pushed = false, missing = String[], pulled = String[], want = "", found = "", asked = String[], said = "") =
            (ok = ok, kind = kind, error = error, note = note, commit = something(commit, ""),
             committed = committed, pushed = pushed, missing = missing, paths = rels, pulled = pulled,
             want = want, found = found, asked = asked, message = said, git = String(take!(log)))
        pre = preflight(root, log)
        pre.kind === :ok || return res(kind = pre.kind, error = words(pre.kind))
        br = pre.branch

        # A path that is not on disk: look for a file of that name elsewhere in the folder first. Exactly
        # one namesake is offered (`:misplaced`, with `want` and `found`; submit again with `move = true`
        # to move it there and submit); none, or several, is refused as a bad path.
        bad, gone, offer = String[], String[], nothing
        for p in (paths isa AbstractString ? [paths] : paths)
            c = clean_path(root, p)
            if c === nothing
                w = missing_path(root, p)
                found = w === nothing ? String[] : namesakes(root, w)
                if w !== nothing && length(found) == 1
                    if move
                        m = move_file!(root, found[1], w, log)
                        if m.ok
                            w in rels || push!(rels, w)
                            m.tracked && push!(gone, found[1])
                            continue
                        end
                    else
                        offer = (want = w, found = found[1])
                    end
                end
                push!(bad, isempty(strip(string(p))) ? "\"\"" : string(p))
            else
                c in rels || push!(rels, c)
            end
        end
        if !isempty(bad)
            offer !== nothing && length(bad) == 1 &&
                return res(kind = :misplaced, want = offer.want, found = offer.found, asked = String[string(p) for p in (paths isa AbstractString ? [paths] : paths)], said = String(message),
                           error = "Not found at $(offer.want). A file of that name is at $(offer.found). Move it there and submit?")
            return res(kind = :bad_path, error = words(:bad_path; files = bad))
        end
        stage = vcat(rels, gone)        # a tracked file that was moved: its old path's removal goes in the commit too
        isempty(rels) && return res(kind = :bad_path, error = "Nothing was named to submit.")
        named(f) = any(r -> f == r || startswith(f, r * "/"), rels)

        # 1. GitHub first.
        f = run_git(root, "fetch", "--quiet", REMOTE; log, net = true)
        fetched = f.code == 0
        pulled = String[]
        if fetched
            s = integrate!(root, br, log; merge = false)
            if s.state === :ff
                append!(pulled, s.changed)
            elseif s.state === :blocked
                clash = filter(named, s.files)
                k = isempty(clash) ? :local_changes : :conflict
                return res(kind = k, error = words(k; files = isempty(clash) ? s.files : clash))
            end
        end

        # 2. Each named path on its own.
        for p in rels                  # (a moved file's old path was staged by git mv already)
            a = run_git(root, "add", "--", p; log)
            if a.code != 0
                k = occursin("index.lock", a.err) ? :busy : occursin("ignored", a.err) ? :ignored : :failed
                return res(; kind = k, error = words(k; files = [p]), pulled)
            end
        end

        # 3. Only those paths go into the commit.
        committed = false
        if run_git(root, "diff", "--cached", "--quiet", "--", stage...; log).code == 1
            msg = isempty(strip(message)) ? default_message(rels) : String(message)
            c = run_git(root, "commit", "--quiet", "-m", msg, "--", stage...; log)
            if c.code != 0
                k = commit_kind(c.err)
                return res(; kind = k, error = words(k), pulled)
            end
            committed = true
        end
        if !fetched
            k = f.code == -1 ? :no_git : netkind(f.err)
            return res(; kind = k, error = words(k; committed), commit = rev(root, "HEAD"), committed, pulled)
        end

        # 4. Combine if both sides moved, push; once more if GitHub moved meanwhile.
        pushed = false
        for round in 1:2
            s = integrate!(root, br, log; merge = true)
            if s.state === :conflict || s.state === :blocked
                k = s.state === :conflict ? :conflict : :local_changes
                return res(; kind = k, error = words(k; files = s.files, committed),
                           commit = rev(root, "HEAD"), committed, pulled)
            end
            append!(pulled, s.changed)
            s.state === :same && (pushed = true; break)          # GitHub already has all of it
            p = run_git(root, "push", "--quiet", REMOTE, br; log, net = true)
            p.code == 0 && (pushed = true; break)
            f2 = run_git(root, "fetch", "--quiet", REMOTE; log, net = true)
            if f2.code != 0
                k = netkind(f2.err)
                return res(; kind = k, error = words(k; committed), commit = rev(root, "HEAD"), committed, pulled)
            end
            moved = rev(root, "refs/remotes/$REMOTE/$br") !== nothing &&
                    !is_ancestor(root, "refs/remotes/$REMOTE/$br", "HEAD")
            if !moved || round == 2
                k = netkind(p.err) === :signin ? :signin : :rejected
                return res(; kind = k, error = words(k; committed), commit = rev(root, "HEAD"), committed, pulled)
            end
        end

        # 5. Confirm on the remote, as GitHub has it now.
        run_git(root, "fetch", "--quiet", REMOTE; log, net = true)
        missing = [p for p in rels if !on_remote(root, br, p, log)]
        head = rev(root, "HEAD")
        isempty(missing) || return res(; kind = :missing, error = words(:missing; files = missing),
                                       commit = head, committed, pushed, missing, pulled)
        note = committed ?
            "Sent to GitHub in commit $(first(something(head, ""), 7)), and GitHub holds " *
            "$(join(rels, ", ")) as $(length(rels) == 1 ? "it is" : "they are") here." :
            "Nothing new to send: GitHub already holds $(join(rels, ", ")) as $(length(rels) == 1 ? "it is" : "they are") here."
        return res(; ok = true, note = note, commit = head, committed, pushed, pulled)
    end
end

end # module Git
