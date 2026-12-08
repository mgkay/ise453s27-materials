#=
Project: the client project's correspondence, ISE 754's /project courier done by the dashboard.

There is no server. A request is a FILE the student commits and pushes, and the push is the whole
transport (754's request_data.jl). The file's name and its JSON are written exactly as
request_data.jl writes them, by its own functions copied verbatim (esc, now_iso, request_name,
request_body), because a field spelled slightly differently is a request nobody receives. Who
sent it is not in the file: it is the repository it arrives in. In the student's work/ folder:

    project/requests/<yyyy-mm-ddTHHMMSS>-<8 hex>.json   {"text": "...", "made_at": "...+00:00"}
    project/from-client/<item>/                         records the client released
    project/from-client/replies/                        what the client says, one file an exchange

754's layout, kept as it is: one client project a course, its correspondence in project/ and its
deliverables in proj<N>/. The `proj` argument names the project (proj1, ...) for the record and
the commit; it does not move the files.

The request is in the student's own words, confirmed on the page before `ask` runs; the time
comes from the clock and cannot be set. Git.submit commits that one file and nothing else.

At most two requests outstanding. The client carries no more than two at a time, and a third
asked meanwhile waits behind them (754's /project). The dashboard counts a request as
outstanding while nothing has come back for it: no reply names it or quotes its words, and no
reply or records arrived after it was sent. Which file answers which request is the client's
to say, so this count leans toward letting a student ask; the client's own rule still decides.
=#
isdefined(@__MODULE__, :Git) || include(joinpath(@__DIR__, "Git.jl"))

module Project

import ..Git
import JSON3
using SHA
using Dates

const REQUESTS = "project/requests"
const FROM_CLIENT = "project/from-client"
const REPLIES = "project/from-client/replies"
const LIMIT = 2
const TEXT_EXTS = (".md", ".txt", ".json", ".csv")

# ---- request_data.jl's own functions, verbatim (one phrase of unusable reworded) --------------
esc(s) = replace(s, "\\" => "\\\\", "\"" => "\\\"", "\n" => "\\n", "\r" => "")

"UTC, to the second, in the form the engine parses."
now_iso() = Dates.format(now(UTC), "yyyy-mm-ddTHH:MM:SS") * "+00:00"

"""
Is this text a request, or did somebody press return on the example? Deliberately weak: it
refuses empty, near-empty and the placeholder, and nothing else. A gate that judged whether a
question was GOOD would be doing the client's job.
"""
function unusable(text)
    t = strip(text)
    isempty(t) && return "the request is empty"
    length(t) < 12 && return "the request is $(length(t)) characters; say what is wanted"
    occursin("<", t) && occursin(">", t) && return "the request still has a <placeholder> in it"
    return nothing
end

"The filename for one request. Unique, sortable, and it says nothing about the content."
function request_name(text, made_at)
    h = bytes2hex(sha256(text * "\0" * made_at))[1:8]
    return replace(made_at[1:19], ":" => "") * "-" * h * ".json"
end

"The JSON body: exactly the two fields the collector reads, and nothing else."
function request_body(text, made_at)
    return """{"text": "$(esc(strip(text)))", "made_at": "$(esc(made_at))"}\n"""
end

# ---- reading what is there ---------------------------------------------------------------------
valid_proj(p) = occursin(r"^proj\d+$", string(p))
relpath_slash(root, p) = replace(relpath(p, root), '\\' => '/')
iso(t) = Dates.format(unix2datetime(t), "yyyy-mm-ddTHH:MM:SS") * "+00:00"

"Seconds since 1970 for a made_at such as 2026-09-12T09:00:00+00:00, or nothing."
function unix_of(s)
    m = match(r"^(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.\d+)?(Z|([+-])(\d\d):?(\d\d))?$", strip(string(s)))
    m === nothing && return nothing
    t = try datetime2unix(DateTime(m.captures[1])) catch; return nothing end
    if m.captures[3] !== nothing
        off = 3600 * parse(Int, m.captures[4]) + 60 * parse(Int, m.captures[5])
        t -= (m.captures[3] == "+" ? off : -off)
    end
    return t
end

"""
When each file under project/from-client/ arrived: the time of the commit that first added it
(the client's release is a commit), else its modification time for a file never committed.
"""
function arrivals(root)
    out = Dict{String,Float64}()
    r = Git.run_git(root, "log", "--diff-filter=A", "--name-only", "--format=@%ct", "--", FROM_CLIENT)
    if r.code == 0
        t = 0.0
        for l in split(r.out, r"\r?\n")      # newest first, so the last time seen is the first add
            l = strip(l)
            isempty(l) && continue
            startswith(l, "@") ? (t = something(tryparse(Float64, l[2:end]), t)) : (out[String(l)] = t)
        end
    end
    dir = joinpath(root, split(FROM_CLIENT, '/')...)
    if isdir(dir)
        for (d, _, fs) in walkdir(dir), f in fs
            rel = relpath_slash(root, joinpath(d, f))
            haskey(out, rel) || (out[rel] = mtime(joinpath(d, f)))
        end
    end
    return out
end

# Words compared as words: case, spacing and Markdown quote marks (a reply may quote the request
# as "> ..." lines) set aside.
squash(s) = lowercase(join(split(replace(s, r"(?m)^[ \t]*>+[ \t]?" => "")), " "))

"Does this reply name the request (its file stem or hash in the reply's name) or quote its words?"
function answers(reply_name, reply_text, req_name, req_text)
    stem = replace(req_name, r"\.json$" => "")
    hash = length(stem) >= 8 ? stem[end-7:end] : stem
    occursin(stem, reply_name) && return true
    occursin(r"^[0-9a-f]{8}$", hash) && occursin(hash, reply_name) && return true
    t = squash(req_text)
    return length(t) >= 12 && occursin(t, squash(reply_text))
end

"""
    requests(root, proj) -> (proj, ok, error, sent, replies, holdings, outstanding, limit, can_ask, words)

What is on disk for the client project, read as 754's /project reads it ("there is no status
field: what you can see is what is on disk"):

- `sent`: each request file, oldest first, with its `text`, `made_at`, the `replies` that answer it,
  and its `state`: `draft` (written, not committed), `unsent` (committed here, not yet on GitHub),
  `waiting` (on GitHub, nothing back yet) or `answered`;
- `replies`: each file in project/from-client/replies/, with when it `arrived`, its `text` (for a
  text file) and the requests it `answers`;
- `holdings`: each records folder in project/from-client/, with its files and when it arrived;
- `outstanding`: requests `unsent` or `waiting`; `can_ask` while fewer than `limit` (2).

Reads only; the caller runs Git.update first to bring in what the client has sent.
"""
function requests(root, proj)
    root = String(root)
    empty = (proj = string(proj), ok = false, error = "", sent = Any[], replies = Any[], holdings = Any[],
             outstanding = 0, limit = LIMIT, can_ask = false, words = "")
    valid_proj(proj) || return merge(empty, (error = "There is no project \"$proj\": a project is proj1, proj2, ...",))
    Git.is_repo(root) || return merge(empty, (error = Git.words(:not_a_repo),))
    up = Git.upstream(root)
    arrived = arrivals(root)

    reps = Any[]
    rdir = joinpath(root, split(REPLIES, '/')...)
    if isdir(rdir)
        for f in sort(readdir(rdir))
            p = joinpath(rdir, f)
            isfile(p) || continue
            rel = "$REPLIES/$f"
            text = lowercase(splitext(f)[2]) in TEXT_EXTS && filesize(p) < 200_000 ? read(p, String) : ""
            push!(reps, (file = rel, name = f, at = get(arrived, rel, mtime(p)), text = text))
        end
    end
    holds = Any[]
    fdir = joinpath(root, split(FROM_CLIENT, '/')...)
    if isdir(fdir)
        for item in sort(readdir(fdir))
            d = joinpath(fdir, item)
            (isdir(d) && item != "replies") || continue
            files = sort([relpath_slash(root, joinpath(dd, f)) for (dd, _, fs) in walkdir(d) for f in fs])
            ts = [get(arrived, f, 0.0) for f in files]
            push!(holds, (item = item, files = files, arrived = isempty(ts) ? "" : iso(minimum(ts)), at = isempty(ts) ? 0.0 : maximum(ts)))
        end
    end
    latest_from_client = maximum(vcat([r.at for r in reps], [h.at for h in holds], [0.0]))

    sent = Any[]
    qdir = joinpath(root, split(REQUESTS, '/')...)
    if isdir(qdir)
        for f in sort(readdir(qdir))
            endswith(f, ".json") || continue
            p = joinpath(qdir, f)
            rel = "$REQUESTS/$f"
            j = try JSON3.read(read(p, String)) catch; nothing end
            text = j === nothing ? "" : string(get(j, :text, ""))
            made_at = j === nothing ? "" : string(get(j, :made_at, ""))
            made = something(unix_of(made_at), mtime(p))
            by = [r.file for r in reps if answers(r.name, r.text, f, text)]
            committed = Git.run_git(root, "cat-file", "-e", "HEAD:$rel").code == 0
            pushed = Git.run_git(root, "cat-file", "-e", "$up:$rel").code == 0
            state = !committed ? "draft" : !pushed ? "unsent" :
                    (!isempty(by) || latest_from_client > made) ? "answered" : "waiting"
            push!(sent, (file = rel, name = f, text = text, made_at = made_at, state = state, replies = by))
        end
    end
    replies = [(file = r.file, name = r.name, arrived = iso(r.at), text = r.text,
                answers = [s.name for s in sent if r.file in s.replies]) for r in reps]
    holdings = [(item = h.item, files = h.files, arrived = h.arrived) for h in holds]
    n = count(s -> s.state in ("unsent", "waiting"), sent)
    words = n == 0 ? "Nothing is waiting for the client." :
            n == 1 ? "One request is waiting for the client; one more can be asked." :
            "Two requests are waiting for the client, which carries at most two at a time: ask the " *
            "next once something comes back."
    return (proj = String(proj), ok = true, error = "", sent = sent, replies = replies, holdings = holdings,
            outstanding = n, limit = LIMIT, can_ask = n < LIMIT, words = words)
end

# ---- asking -------------------------------------------------------------------------------------
"""
    ask(root, proj, text)
        -> (ok, kind, error, note, file, made_at, committed, pushed, commit, outstanding, git)

Send one request to the client, in the student's own words, after the page has shown it and the
student has confirmed it. In order: bring in what the client has sent (Git.update, so a reply
that cleared a request counts; offline, what is on disk); refuse an unusable text (`:unusable`,
754's three refusals) or a third outstanding request (`:limit`); write project/requests/<name>.json
exactly as request_data.jl does; Git.submit that one file, with request_data.jl's message
"Ask the client: <first 60 characters>".

Offline the request is committed here but not sent (`committed`, not `pushed`; it counts as
outstanding, and `resend` or any later Submit sends it). If it could not even be committed, the
file just written is taken away again, so "not sent" leaves no trace and the page still holds the
words.
"""
function ask(root, proj, text::AbstractString)
    Git.locked() do
        root = String(root)
        res(; ok = false, kind = :ok, error = "", note = "", file = "", made_at = "", committed = false,
            pushed = false, commit = "", outstanding = 0, git = "") =
            (ok = ok, kind = kind, error = error, note = note, file = file, made_at = made_at,
             committed = committed, pushed = pushed, commit = commit, outstanding = outstanding, git = git)
        valid_proj(proj) || return res(kind = :bad_project, error = "There is no project \"$proj\": a project is proj1, proj2, ...")
        why = unusable(text)
        why === nothing || return res(kind = :unusable,
            error = "Not sent: $why. Say what is wanted in plain words, for example: \"Where are your stores, and how many?\"")
        Git.is_repo(root) || return res(kind = :not_a_repo, error = "Not sent: " * Git.words(:not_a_repo))

        u = Git.update(root)
        st = requests(root, proj)
        if st.outstanding >= LIMIT
            waiting = [s for s in st.sent if s.state in ("unsent", "waiting")]
            when = join([first(s.made_at, 10) for s in waiting], " and ")
            return res(kind = :limit, outstanding = st.outstanding, git = u.git,
                error = "Not sent: two requests are still waiting for the client (asked $when). The " *
                        "client carries at most two at a time and would not answer a third; ask it " *
                        "once something comes back for one of the two.")
        end

        made_at = now_iso()
        name = request_name(text, made_at)
        rel = "$REQUESTS/$name"
        path = joinpath(root, split(rel, '/')...)
        mkpath(dirname(path))
        write(path, request_body(text, made_at))

        r = Git.submit(root, [rel]; message = "Ask the client: $(first(strip(text), 60))")
        if !r.committed && !r.ok
            # Never committed: nothing of it is left behind, in the index or on disk.
            Git.run_git(root, "rm", "--cached", "--quiet", "--ignore-unmatch", "--", rel)
            rm(path; force = true)
            return res(kind = r.kind, error = "Not sent: " * r.error, git = u.git * r.git,
                       outstanding = st.outstanding)
        end
        n = st.outstanding + 1
        note = r.ok ? "Sent: $rel, asked at $made_at. A reply arrives in project/from-client/ on a later update." : ""
        return res(ok = r.ok, kind = r.kind, error = r.ok ? "" : r.error, note = note, file = rel,
                   made_at = made_at, committed = r.committed, pushed = r.pushed, commit = r.commit,
                   outstanding = n, git = u.git * r.git)
    end
end

"""
    resend(root, proj) -> Git.submit's result

Send the requests committed here but not yet on GitHub (`unsent`), by Git.submit of those files:
nothing new is committed; the push carries them.
"""
function resend(root, proj)
    Git.locked() do
        st = requests(root, proj)
        rels = [s.file for s in st.sent if s.state == "unsent"]
        isempty(rels) && return (ok = true, kind = :ok, error = st.error, note = "Nothing is waiting to be sent.",
                                 commit = "", committed = false, pushed = false, missing = String[],
                                 paths = String[], pulled = String[], git = "")
        return Git.submit(String(root), rels; message = "Ask the client")
    end
end

end # module Project
