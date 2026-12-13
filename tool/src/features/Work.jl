#=
The work items' pages (docs/work-pages.md), the server half of assets/features/work.js: the
homework Check, the study guide's attempts and answers, the client project, Update, and what To do
needs from them. Included at the end of module Server, so the Tool, the course's files and Git
(Server.jl, which Submit with push and the start-up Update use) are in scope. The cores do the
work (src/Homework.jl, src/StudyGuide.jl, src/Project.jl; docs/homework-check.md and
docs/work-core.md); the routes below only read the request, call them, and log git's own text.

The student root is the work repository, the course folder (t.root): <item>/ for homework and
study-guide scripts (at the root of the repository in the course's layout, under work/ in the
sample: Server's items_dir), study-guide/ for a guide's attempts, project/ for the client's requests.
=#
isdefined(@__MODULE__, :Homework) || include(joinpath(@__DIR__, "..", "Homework.jl"))
isdefined(@__MODULE__, :StudyGuide) || include(joinpath(@__DIR__, "..", "StudyGuide.jl"))
isdefined(@__MODULE__, :Project) || include(joinpath(@__DIR__, "..", "Project.jl"))

# A request's field, or d when it is missing or null.
warg(body, k, d = "") = (body === nothing || !haskey(body, k) || body[k] === nothing) ? d : body[k]
wstr(body, k) = string(warg(body, k, ""))
work_defs() = isfile(work_file()) ? JSON3.read(read(work_file(), String)) : nothing

# ---------- the homework Check (W5, docs/homework-check.md) ----------
# The deterministic checks, run on the files on disk (the page saves the item's open scripts
# first). Nothing is kept and nothing is sent (the assistant's judgment checks, HomeworkJudge.jl,
# are held in memory until the next Check). Takes as long as the slowest script, up to the
# check's time limit, and holds no session's lock.
route!("/api/check", (t, req, body) -> begin
    item, q = wstr(body, :item), wstr(body, :q)
    occursin(r"^[a-z0-9]+$", item) || return (ok = false, reason = "Not a work item.")
    isempty(q) || occursin(r"^[a-z0-9]+$", q) || return (ok = false, reason = "Not a question.")
    defs = work_defs()
    defs === nothing && return (ok = false, reason = "The course's list of work items could not be read.")
    t0 = time()
    f = Homework.check(t.root, item, defs; env = course_env(), lectures = lecture_root(), only = q, items = items_dir(t.root))
    # What the assistant reported for these questions is cleared (src/features/HomeworkJudge.jl), and
    # each question says whether the assistant can be asked for its judgment check.
    hj_clear!(t.root, item, q)
    return (ok = true, item = item, q = q, at = Dates.format(now(), "HH:MM"),
            secs = round(time() - t0; digits = 1), limit = Homework.TIMEOUT, findings = f, judge = hj_judge(t.root, item, q))
end)

# ---------- a misplaced file at submit (Git.submit's :misplaced; docs/work-core.md) ----------
# "Move and submit": the submission that was refused is made again with `move = true`, so the one
# namesake found under the work folder is moved to the named place (git mv when tracked) and sent.
# The page sends back the paths and the message the result carried.
route!("/api/work/move-submit", (t, req, body) -> begin
    asked = String[string(x) for x in warg(body, :asked, String[])]
    isempty(asked) && return (ok = false, kind = "bad_path", error = "Nothing was named to submit.", note = "", committed = false, pushed = false, commit = "", git = "")
    g = Git.submit(t.root, asked; message = wstr(body, :message), move = true)
    git_log("Move and submit " * join(asked, ", "), g.git)
    work_dirty!()
    return (ok = g.ok, kind = string(g.kind), error = g.error, note = g.note, committed = g.committed, pushed = g.pushed, commit = g.commit, git = g.git)
end)

# ---------- Update: work/, materials/ and handouts/ (Server.update_all) ----------
update_words(r) = r === nothing ? nothing :
    (ok = r.ok, kind = r.kind, error = r.error, note = r.note, changed = r.changed, commits = r.commits, ahead = r.ahead)
update_summary(u) = u === nothing ? nothing :
    (at = u.at, work = update_words(u.work), materials = update_words(u.materials), handouts = update_words(u.handouts))
route!("/api/work/update", (t, req, body) -> begin
    u = update_all(t)
    work_dirty!()
    return merge(update_summary(u), (git = join([u.work.git, u.materials.git, u.handouts.git], "\n"),))
end)
# The start-up Update's result, once it is in (the page asks until it is).
route!("/api/work/update-state", (t, req, body) ->
    (update = LAST_UPDATE[] === nothing || LAST_UPDATE[].root != t.root ? nothing : update_summary(LAST_UPDATE[]),))

# ---------- the study guide (W7; 754's /studyguide) ----------
# A guide's questions are its problems in course/work.json (P1 is question 1); each problem's text
# is the copy released into work/<id>/, else the sample's in course/release/<id>/; its lectures are
# its script's `#! lecture:` line and the lectures its text names.
function guide_problem_text(t::Tool, id, pid)
    for p in (item_path(t, id, "$id-$pid-problem.md"), release_file(id, "$pid-problem.md"))
        !isempty(p) && isfile(p) && return read(p, String)
    end
    return ""
end
function problem_lectures(t::Tool, id, pid, md)
    out = String[]
    add(x) = (x = String(x); occursin(r"^\d+\.\d+$", x) && !(x in out) && push!(out, x))
    for p in (item_path(t, id, "$id-$pid.jl"), release_file(id, "$pid.jl"))
        !isempty(p) && isfile(p) || continue
        for m in eachmatch(r"(?m)^#!\s*lecture:\s*(.+)$", read(p, String)), x in eachmatch(r"\d+\.\d+", m[1])
            add(x.match)
        end
        break
    end
    for m in eachmatch(r"Lectures?\s+(\d+\.\d+)", md)
        add(m[1])
    end
    return out
end
function guide_questions(t::Tool, id)
    defs = work_defs()
    d = defs === nothing ? nothing : get(defs, Symbol(id), nothing)
    out = Any[]
    for p in (d === nothing ? [] : get(d, :problems, []))
        pid = string(get(p, :id, ""))
        n = StudyGuide.qnum(pid)
        (n === nothing || !occursin(r"^[a-z0-9]+$", pid)) && continue
        md = guide_problem_text(t, id, pid)
        script = item_path(t, id, "$id-$pid.jl")
        push!(out, (q = n, id = pid, short = string(get(p, :short, uppercase(pid))), title = string(get(p, :title, "")),
                    multistep = get(p, :multistep, false) === true, problem = md, lectures = problem_lectures(t, id, pid, md),
                    script = isfile(script) ? relp(t, script) : ""))
    end
    return out
end
# A problem worked script first, then by hand, goes with its attempt: its script, its match and
# its hand photos (Server's hand/), when they are there.
function guide_also(t::Tool, id, n)
    pid = "p$n"
    dir = item_path(t, id)
    stem = "$id-$pid"
    out = String[]
    for f in (joinpath(dir, "$stem.jl"), joinpath(dir, "$stem-match.json"))
        isfile(f) && push!(out, relp(t, f))
    end
    hd = joinpath(dir, "hand")
    if isdir(hd)
        for f in sort(readdir(hd))
            startswith(f, stem * "-") && haskey(PHOTO_TYPES, lowercase(splitext(f)[2])) && push!(out, relp(t, joinpath(hd, f)))
        end
    end
    return out
end
function guide_send(t::Tool, id, q, body = nothing)
    n = StudyGuide.qnum(q)
    # The course log's line (CourseLog.jl) goes with the attempt, once the attempt is real: 754's
    # shape, with the attempts so far and the two closing answers from the page.
    closing = courselog_closing(body)
    started = String(string(warg(body, :started, courselog_now())))
    record = attempted -> begin
        course_log!(t.root, merge((activity = "study_guide", guide_id = String(id), started = started, ended = courselog_now(),
                                   questions = String[], attempted = attempted), closing))
        return vcat(courselog_paths(t.root), courselog_profile(t.root))
    end
    r = StudyGuide.submit(t.root, id, q; also = n === nothing ? String[] : guide_also(t, id, n), record)
    git_log("Study guide $id question $q", r.git)
    work_dirty!()
    return r
end
valid_guide(id) = StudyGuide.valid_id(id)
sg_statuses(t::Tool, id, n; fetch = true) = StudyGuide.statuses(t.root, id; questions = collect(1:n), fetch)

route!("/api/sg/guide", (t, req, body) -> begin
    id = wstr(body, :id)
    valid_guide(id) || return (ok = false, reason = "There is no study guide \"$id\".")
    qs = guide_questions(t, id)
    n = isempty(qs) ? 0 : maximum(q.q for q in qs)
    return (ok = true, id = id, repo = Git.is_repo(t.root), questions = qs,
            statuses = sg_statuses(t, id, n; fetch = warg(body, :fetch, true) === true))
end)
route!("/api/sg/attempt", (t, req, body) -> begin
    id, q = wstr(body, :id), wstr(body, :q)
    photo = wstr(body, :photo)
    rec = isempty(photo) ? StudyGuide.record_attempt(t.root, id, q, wstr(body, :text)) :
                           StudyGuide.record_attempt(t.root, id, q, StudyGuide.Photo(photo))
    work_dirty!()
    sub = rec.ok && warg(body, :send, false) === true ? guide_send(t, id, q, body) : nothing
    return (record = rec, submit = sub)
end)
route!("/api/sg/send", (t, req, body) -> guide_send(t, wstr(body, :id), wstr(body, :q), body))
route!("/api/sg/photo", (t, req, body) -> begin
    id, q = wstr(body, :id), wstr(body, :q)
    Git.is_repo(t.root) || return (photo = (ok = false, error = Git.words(:not_a_repo), name = "", file = ""), record = nothing)
    data = try base64decode(wstr(body, :data)) catch; UInt8[] end
    ph = StudyGuide.save_photo(t.root, id, q, data, splitext(wstr(body, :name))[2])
    rec = nothing
    if ph.ok
        # A question with no attempt yet takes the photo as its attempt (754's one line); one with
        # a typed attempt keeps it, and the photo goes with it when it is sent.
        st = StudyGuide.status(t.root, id, q; fetch = false)
        st.status in ("NO_ATTEMPT", "EMPTY_ATTEMPT", "PHOTO_NOT_LINKED") &&
            (rec = StudyGuide.record_attempt(t.root, id, q, StudyGuide.Photo(ph.name)))
    end
    work_dirty!()
    return (photo = ph, record = rec)
end)
route!("/api/sg/fix", (t, req, body) -> (work_dirty!(); StudyGuide.fix_heading(t.root, wstr(body, :id), wstr(body, :q))))
route!("/api/sg/restore", (t, req, body) -> (work_dirty!(); StudyGuide.restore_answer(t.root, wstr(body, :id), wstr(body, :q))))
# The answer, only when its status says it is here (754's gate: earned by a pushed attempt).
route!("/api/sg/answer", (t, req, body) -> begin
    id, q = wstr(body, :id), wstr(body, :q)
    st = StudyGuide.status(t.root, id, q; fetch = false)
    st.status == "ANSWER_HERE" || return HTTP.Response(404, ["Content-Type" => "application/json"],
        JSON3.write((ok = false, status = st.status, words = st.words)))
    p = joinpath(t.root, split(st.answer, '/')...)
    isfile(p) || return HTTP.Response(404, "not found")
    return HTTP.Response(200, ["Content-Type" => "application/pdf", "Cache-Control" => "no-store"], read(p))
end)
# The script's Submit attempt (a problem worked in its script, iteration 7) keeps its own result,
# the sample's answer released beside the script, and also records the attempt in the guide's
# file, naming the script and its hand photos, and sends them (754's flow: the answer comes back
# for a pushed attempt). Only a real attempt (Server's attempt_refusal: the student's own code in
# the problem's script, or a photo of the work on paper) is kept, recorded or answered; in a
# repository the answer waits until the attempt is recorded in the guide's file.
route!("/api/attempt", (t, req, body) -> begin
    paper = warg(body, :paper, false) === true
    s = paper ? nothing : tab(t, body)
    item, p = wstr(body, :item), wstr(body, :p)
    n = StudyGuide.qnum(p)
    repo = valid_guide(item) && n !== nothing && Git.is_repo(t.root)
    r = submit_attempt(t, s, item, p, paper ? nothing : warg(body, :text, nothing), paper; release = !repo)
    r.ok || return merge(r, (sg = nothing,))
    sg = nothing
    if repo
        also = guide_also(t, item, n)
        photos = [a for a in also if occursin("/hand/", a)]
        line = paper ? "on paper, in the photo" * (length(photos) == 1 ? " " : "s ") * join(photos, ", ") :
                       "script first, then by hand: the script $(item_shown(t, item, "$item-$p.jl"))" *
                       (isempty(photos) ? "" : ", with the hand work in " * join(photos, ", "))
        rec = StudyGuide.record_attempt(t.root, item, n, line)
        sub = rec.ok ? guide_send(t, item, n, body) : nothing
        sg = (record = rec, submit = sub)
        # Recorded now, or committed before (one attempt per question): the answer is earned.
        (rec.ok || rec.kind === :recorded) && (r = merge(r, (released = release_answer(t, item, p),)))
    end
    work_dirty!()
    return merge(r, (sg = sg,))
end)

# ---------- the client project (W8; 754's /project) ----------
# Its brief: in the course, handouts/<proj>/brief.md (staff-released); here the sample's.
function project_brief(t::Tool, proj)
    for (p, from) in ((joinpath(dirname(t.root), "handouts", proj, "brief.md"), "handouts"),
                      (release_file(proj, "brief.md"), course_mode() ? "released" : "sample"))
        !isempty(p) && isfile(p) && return (text = read(p, String), from = from)
    end
    return (text = "", from = "")
end
toml_deps(p) = isfile(p) ? begin
    s = read(p, String)
    m = match(r"(?ms)^\[deps\]\s*\n(.*?)(?=^\[|\z)", s)
    m === nothing ? String[] : [String(x[1]) for x in eachmatch(r"(?m)^\s*([A-Za-z0-9_]+)\s*=", m[1])]
end : String[]
# Its environment (iteration 8a): work/<proj>/ holds its own, a copy of the course's made the first
# time it is needed; the packages added there beyond the course's.
function project_env(t::Tool, proj)
    root = item_path(t, proj)
    own =isfile(joinpath(root, "Project.toml"))
    course = isempty(course_env()) ? String[] : toml_deps(joinpath(course_env(), "Project.toml"))
    added = own ? [d for d in toml_deps(joinpath(root, "Project.toml")) if !(d in course)] : String[]
    return (folder = item_shown(t, proj), own = own, added = added, course = length(course))
end
route!("/api/project", (t, req, body) -> begin
    proj = wstr(body, :proj)
    Project.valid_proj(proj) || return (ok = false, reason = "There is no project \"$proj\".")
    u = Git.is_repo(t.root) && warg(body, :update, true) === true ? Git.update(t.root) : nothing
    u === nothing || git_log("Update work (project)", u.git)
    work_dirty!()
    return (ok = true, proj = proj, repo = Git.is_repo(t.root), update = update_words(u), requests = Project.requests(t.root, proj),
            brief = project_brief(t, proj), env = project_env(t, proj))
end)
route!("/api/project/ask", (t, req, body) -> begin
    proj = wstr(body, :proj)
    r = Project.ask(t.root, proj, wstr(body, :text))
    git_log("Ask the client", r.git)
    if r.ok
        # The course log's line (754's shape: what was asked, what it earned; the project asks no closing
        # questions), then sent on its own: the request's commit is already made and pushed.
        q = Project.requests(t.root, proj)
        course_log!(t.root, (activity = "project", project_id = proj, started = r.made_at, ended = courselog_now(),
                             requests_sent = [s.text for s in q.sent if s.state != "draft"],
                             items_held = [h.item for h in q.holdings], checks_named = Dict{String,Vector{String}}()))
        g = Git.submit(t.root, vcat(courselog_paths(t.root), courselog_profile(t.root)); message = "Course log: project $proj")
        git_log("Course log: project $proj", g.git)
        r = merge(r, (git = r.git * g.git,))
    end
    work_dirty!()
    return r
end)
route!("/api/project/resend", (t, req, body) -> begin
    r = Project.resend(t.root, wstr(body, :proj))
    git_log("Ask the client: send again", r.git)
    work_dirty!()
    return r
end)

# ---------- what the page needs on every course load (cstate.workgit) ----------
# The last Update, each guide's statuses as this computer has them (no fetch), and each project's
# requests: To do's rows and the status bar's line. Asking git costs a few dozen commands (a second
# or two on Windows), too long for the course load the page waits on as it starts, so the course
# load gives what is kept, marked `stale` once the repository or the files read have changed, and
# the page asks /api/work/state, which works it out, right after.
const WORK_CACHE = Ref{Any}(nothing)
# After a route that changes the repository: worked out again on the next ask, kept till then.
work_dirty!() = (c = WORK_CACHE[]; c === nothing || (WORK_CACHE[] = merge(c, (sig = UInt(0),))); nothing)
function work_signature(t::Tool)
    g = joinpath(t.root, ".git")
    stamp(p) = ispath(p) ? mtime(p) : 0.0
    parts = Any[t.root, stamp(joinpath(g, "index")), stamp(joinpath(g, "HEAD")), stamp(joinpath(g, "FETCH_HEAD")),
                stamp(joinpath(g, "logs", "HEAD")), stamp(joinpath(g, "packed-refs"))]
    for d in (joinpath(g, "refs", "remotes", "origin"), joinpath(t.root, "study-guide"), joinpath(t.root, "feedback", "study-guide"),
              joinpath(t.root, "project", "requests"), joinpath(t.root, "project", "from-client", "replies"))
        isdir(d) && for f in readdir(d)
            push!(parts, f, stamp(joinpath(d, f)))
        end
    end
    return hash(parts)
end
# The client correspondence is one folder, project/ (754's layout: one client at a time), so it is
# counted for one project: the one assigned most recently, on or before today.
function current_project()
    cf = course_file()
    isfile(cf) || return nothing
    c = JSON3.read(read(cf, String))
    today = today_for(c).date
    best, when = nothing, ""
    for m in get(c, :meetings, []), x in get(m, :assigned, [])
        id, d = string(get(x, :id, "")), string(get(m, :date, ""))
        Project.valid_proj(id) && d <= today && d >= when && ((best, when) = (id, d))
    end
    return best
end
function work_state(t::Tool; compute = true)
    repo = Git.is_repo(t.root)
    u = LAST_UPDATE[] === nothing || LAST_UPDATE[].root != t.root ? nothing : update_summary(LAST_UPDATE[])
    repo || return (repo = false, update = u, guides = Dict{String,Any}(), projects = Dict{String,Any}(), stale = false)
    sig = work_signature(t)
    c = WORK_CACHE[]
    if c === nothing || c.sig != sig
        if !compute
            same = c !== nothing && c.root == t.root
            return (repo = true, update = u, guides = same ? c.guides : Dict{String,Any}(),
                    projects = same ? c.projects : Dict{String,Any}(), stale = true)
        end
        guides = Dict{String,Any}()
        defs = work_defs()
        if defs !== nothing
            for (k, v) in pairs(defs)
                id = String(k)
                (valid_guide(id) && v isa AbstractDict && haskey(v, :problems)) || continue
                n = length(v.problems)
                guides[id] = [(q = s.q, status = s.status, action = s.action) for s in sg_statuses(t, id, n; fetch = false)]
            end
        end
        projects = Dict{String,Any}()
        id = current_project()
        if id !== nothing
            r = Project.requests(t.root, id)
            projects[id] = (outstanding = r.outstanding, can_ask = r.can_ask,
                            replies = [(name = x.name, arrived = x.arrived) for x in r.replies],
                            waiting = count(s -> s.state == "waiting", r.sent), unsent = count(s -> s.state == "unsent", r.sent))
        end
        c = (sig = sig, root = t.root, guides = guides, projects = projects)
        WORK_CACHE[] = c
    end
    return (repo = true, update = u, guides = c.guides, projects = c.projects, stale = false)
end
course_field!(:workgit, t -> work_state(t; compute = false))
route!("/api/work/state", (t, req, body) -> work_state(t))

# ---------- scenario mode: a work repository with a local GitHub (the use-case scripts) ----------
# Each fresh copy of the course folder becomes a git repository whose origin is a bare repository
# in the run's folder, so Submit's push, a guide's attempt and a request to the client really go
# somewhere; materials/ and handouts/ beside it are clones of bare repositories holding a README, so
# the start-up Update has all three to bring in. The machine's own git settings are kept out. A staff
# clone, made when first needed, stands in for the course's release job and the client.
function scn_git(dir, args...)
    r = Git.run_git(dir, args...)
    r.code == 0 || println("Scenario git (", join(args, " "), "): ", strip(r.err))
    return r
end
function scenario_git!(t::Tool, run)
    cfg = joinpath(SCENARIOS, "gitconfig")
    isfile(cfg) || (mkpath(SCENARIOS); write(cfg, ""))
    ENV["GIT_CONFIG_GLOBAL"] = cfg
    ENV["GIT_CONFIG_NOSYSTEM"] = "1"
    LAST_UPDATE[] = nothing
    WORK_CACHE[] = nothing
    scn_git(run, "init", "--quiet", "--bare", "-b", "main", "origin.git")
    w = t.root
    scn_git(w, "init", "--quiet", "-b", "main")
    scn_git(w, "config", "user.name", "Student (use-case script)")
    scn_git(w, "config", "user.email", "student@example.invalid")
    scn_git(w, "add", "-A")
    scn_git(w, "commit", "--quiet", "-m", "The course setup")
    scn_git(w, "remote", "add", "origin", joinpath(run, "origin.git"))
    scn_git(w, "push", "--quiet", "-u", "origin", "main")
    for nm in ("materials", "handouts")
        scn_git(run, "init", "--quiet", "--bare", "-b", "main", "$nm.git")
        scn_git(run, "clone", "--quiet", "$nm.git", nm)
        d = joinpath(run, nm)
        write(joinpath(d, "README.md"), "The course's $nm: a stand-in made by the use-case script.\n")
        scn_git(d, "config", "user.name", "Staff (use-case script)")
        scn_git(d, "config", "user.email", "staff@example.invalid")
        scn_git(d, "add", "README.md")
        scn_git(d, "commit", "--quiet", "-m", "The course's $nm")
        scn_git(d, "push", "--quiet", "-u", "origin", "main")
    end
    update_all(t)
    # Worked out now, before the page reloads, so its start asks git nothing (work_state).
    work_state(t)
end
isempty(SCENARIOS) || push!(SCENARIO_RESET, scenario_git!)

# A one-page PDF of plain lines, standing in for a released answer.
function tiny_pdf(lines)
    esc(s) = replace(s, "\\" => "\\\\", "(" => "\\(", ")" => "\\)")
    content = "BT /F1 13 Tf 56 736 Td 20 TL\n" * join(["($(esc(l))) Tj T*" for l in lines], "\n") * "\nET\n"
    objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
            "<< /Length $(sizeof(content)) >>\nstream\n$(content)endstream"]
    io = IOBuffer()
    print(io, "%PDF-1.4\n")
    offs = Int[]
    for (i, o) in enumerate(objs)
        push!(offs, position(io))
        print(io, "$i 0 obj\n$o\nendobj\n")
    end
    x = position(io)
    print(io, "xref\n0 $(length(objs) + 1)\n0000000000 65535 f \n")
    foreach(o -> print(io, lpad(o, 10, '0'), " 00000 n \n"), offs)
    print(io, "trailer\n<< /Size $(length(objs) + 1) /Root 1 0 R >>\nstartxref\n$x\n%%EOF\n")
    return take!(io)
end
function scn_staff(run)
    staff = joinpath(run, "staff")
    if !isdir(staff)
        scn_git(run, "clone", "--quiet", "origin.git", "staff")
        scn_git(staff, "config", "user.name", "Staff (use-case script)")
        scn_git(staff, "config", "user.email", "staff@example.invalid")
    end
    scn_git(staff, "pull", "--quiet", "--ff-only", "origin", "main")
    return staff
end
function scn_staff_push(run, files, message)
    staff = scn_staff(run)
    for (rel, bytes) in files
        p = joinpath(staff, split(rel, '/')...)
        mkpath(dirname(p))
        write(p, bytes)
        scn_git(staff, "add", "--", rel)
    end
    scn_git(staff, "commit", "--quiet", "-m", message)
    r = scn_git(staff, "push", "--quiet", "origin", "main")
    return (ok = r.code == 0, files = first.(files))
end
isempty(SCENARIOS) || route!("/api/work/scenario", (t, req, body) -> begin
    run = dirname(t.root)
    what = wstr(body, :do)
    if what == "answer"          # the release job: a guide question's answer, for a pushed attempt
        id, n = wstr(body, :id), something(StudyGuide.qnum(wstr(body, :q)), 0)
        valid_guide(id) && n > 0 || return (ok = false, reason = "Not a guide question.")
        pdf = tiny_pdf(["Study guide $(id[3:end]), question $n: the answer",
                        "A stand-in written by the use-case script for the course's release job.",
                        "S1. CT = WIP / TH = 10 / 4 = 2.5 hr"])
        return scn_staff_push(run, [StudyGuide.answer_rel(id, n) => pdf], "Release the answer to $id question $n")
    elseif what == "reply"       # the client: a reply naming a request, and a file of data
        proj, about = wstr(body, :proj), wstr(body, :about)
        Project.valid_proj(proj) || return (ok = false, reason = "Not a project.")
        stem = replace(about, r"\.json$" => "")
        text = "The stores and their weekly demand are in stores/stores.csv.\n"
        return scn_staff_push(run, ["project/from-client/replies/$stem-reply.md" => Vector{UInt8}(text),
                                    "project/from-client/stores/stores.csv" => Vector{UInt8}("store,x,y,demand\nA,2,3,40\nB,5,1,25\nC,7,6,60\n")],
                              "The client's reply to $stem")
    elseif what == "log"         # the course log as this computer holds it: its lines, and the error file's
        f, e = joinpath(t.root, COURSELOG_OUT), joinpath(t.root, COURSELOG_ERR)
        lines = isfile(f) ? [JSON3.read(l) for l in eachline(f) if !isempty(strip(l))] : Any[]
        return (ok = true, lines = lines, errors = isfile(e) ? collect(eachline(e)) : String[])
    elseif what == "origin"      # what GitHub (the bare origin) holds: is the path there as it is here?
        rel = wstr(body, :path)
        o = joinpath(run, "origin.git")
        there = Git.run_git(o, "rev-parse", "--verify", "--quiet", "main:$rel")
        p = joinpath(t.root, split(rel, '/')...)
        here = isfile(p) ? Git.run_git(t.root, "hash-object", "--", rel) : (code = 1, out = "", err = "")
        msg = Git.run_git(o, "log", "-1", "--format=%s", "main", "--", rel)
        return (ok = true, path = rel, there = there.code == 0, same = there.code == 0 && here.code == 0 && strip(there.out) == strip(here.out),
                message = String(strip(msg.out)))
    end
    return (ok = false, reason = "Nothing to do.")
end)
