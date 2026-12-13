#=
StudyGuide: a study guide's attempts and answers, ISE 754's /studyguide (staff v2) done by the
dashboard. The attempt comes first; the answer is released afterward, by the course, from its
own repository, and nothing here has an answer or can make one.

- The attempt file is study-guide/<id>.md in the student's work/ folder, one section per
  question in the shape 754's release engine parses and 453 keeps:

      ## Question 3
      attempt: the student's own words. Continuation lines are part of the attempt.

- A photo of work finished on paper is a full attempt: the photo sits in study-guide/, named for
  the question (sg1-q03.jpg; sg1-q03-2.jpg for a second page), and the attempt line names it.
- "none", "idk", "skip" and the rest of 754's list are refused by name, as the release refuses
  them, so a student never sends an attempt that earns nothing without being told why.
- One attempt per question: it can be rewritten until it is committed, and then it stays.
- The answer arrives as feedback/study-guide/<id>-q<NN>-answer.pdf once the committed attempt has
  reached GitHub. Once it is here it is the student's, to open as often as wanted.
- status() is answer_status.jl's: the attempt file read the way the release gate reads it
  (sections, attempted and EMPTY_ATTEMPTS below are that file's, verbatim), the same eleven
  statuses in the same precedence, with words for the dashboard where 754 gave git commands.

The root, the student's work/ folder, is always an argument.
=#
isdefined(@__MODULE__, :Git) || include(joinpath(@__DIR__, "Git.jl"))

module StudyGuide

import ..Git

# ---- the gate's reading of an attempt file: answer_status.jl's, verbatim ----------------------
const RE_Q = r"^##\s+Question\s+(\d+)\s*(.*)$"i
const RE_FIELDS = [(r"^\s*[-*]?\s*attempt\s*:\s*(.*)$"i, "attempt"),
                   (r"^\s*[-*]?\s*answer\s*:\s*(.*)$"i, "answer"),
                   (r"^\s*[-*]?\s*question\s*:\s*(.*)$"i, "question")]
const EMPTY_ATTEMPTS = Set(["", "nothing", "none", "n/a", "na", "-", "tbd", "todo", "?",
                            "skip", "idk"])

"Text with any invalid UTF-8 replaced, as the gate's decode(\"utf-8\", \"replace\") does."
clean(s::AbstractString) = isvalid(s) ? String(s) : String(map(c -> isvalid(c) ? c : '�', collect(s)))

"Split an attempt file into Dict(question number => Dict(field => value))."
function sections(text::AbstractString)
    text = clean(text)
    out = Dict{Int,Dict{String,String}}()
    n = nothing
    key = nothing
    for raw in split(text, r"\r\n|\n|\r")
        line = rstrip(raw)
        m = match(RE_Q, line)
        if m !== nothing
            n = tryparse(Int, m.captures[1])
            n === nothing && (key = nothing; continue)
            haskey(out, n) || (out[n] = Dict("title" => String(strip(m.captures[2]))))
            key = nothing
            continue
        end
        n === nothing && continue
        hit = false
        for (rx, name) in RE_FIELDS
            fm = match(rx, line)
            if fm !== nothing
                out[n][name] = String(strip(fm.captures[1]))
                key = name
                hit = true
                break
            end
        end
        hit && continue
        if key !== nothing && !isempty(strip(line)) && !startswith(lstrip(line), "##")
            out[n][key] = String(strip(out[n][key] * " " * strip(line)))
        elseif isempty(strip(line))
            key = nothing
        end
    end
    return out
end

"True when this section carries a real attempt."
attempted(sec) = !(strip(lowercase(strip(get(sec, "attempt", ""))), '.') in EMPTY_ATTEMPTS)

"The question numbers the gate would accept an attempt for, sorted."
real_attempts(text) = sort([n for (n, s) in sections(text) if attempted(s)])

# ---- names and places -------------------------------------------------------------------------
const PHOTO_EXTS = ("jpg", "jpeg", "png", "heic", "heif", "pdf")
const MAX_PHOTO = 15_000_000

"A guide's id as 754 named them: sg1, sg2, ..., or final."
valid_id(id) = occursin(r"^(sg\d+|final)$", string(id))

"A question's number from 3, \"3\", \"q3\" or \"p3\" (the prototype's P1 is question 1), else nothing."
function qnum(q)
    q isa Integer && return q >= 1 ? Int(q) : nothing
    m = match(r"^[qQpP]?0*(\d+)$", strip(string(q)))
    m === nothing && return nothing
    n = tryparse(Int, m.captures[1])
    return n !== nothing && n >= 1 ? n : nothing
end

attempt_rel(id) = "study-guide/$id.md"
answer_rel(id, n) = "feedback/study-guide/$id-q$(lpad(n, 2, '0'))-answer.pdf"
abspath_of(root, rel) = joinpath(root, split(rel, '/')...)

photo_rx(id, n) = Regex("^$(id)-q0*$(n)(-[^./]*)?\\.(jpe?g|png|heic|heif|pdf)\$", "i")

"Every photo of question n's work in study-guide/, sorted (`sg1-q03.jpg`, `sg1-q03-2.jpg`, ...)."
function photos_for(root, id, n)
    dir = joinpath(root, "study-guide")
    isdir(dir) || return String[]
    rx = photo_rx(id, n)
    # An answer PDF copied in here is not a photo of the student's work.
    return [f for f in sort(readdir(dir)) if occursin(rx, f) && !occursin(r"-answer\."i, f)]
end

"The first photo of question n's work, or nothing (answer_status.jl's photo_for)."
photo_for(root, id, n) = (p = photos_for(root, id, n); isempty(p) ? nothing : first(p))

"A heading the gate does not read, for question n: `## Problem n`, `### n.`, or `n. (x points)`."
function wrong_heading(text, n)
    for raw in split(text, r"\r\n|\n|\r")
        line = strip(raw)
        occursin(Regex("^#{1,6}\\s*Problem\\s+0*$(n)\\b", "i"), line) && return line
        occursin(Regex("^#{1,6}\\s*0*$(n)\\.(\\s|\$)"), line) && return line
        occursin(Regex("^0*$(n)\\.\\s*\\("), line) && return line
    end
    return nothing
end

# git, quietly: a file's text at a ref, and whether it is there.
function text_at(root, ref, rel)
    r = Git.run_git(root, "show", "$ref:$rel")
    return r.code == 0 ? r.out : nothing
end
exists_at(root, ref, rel) = Git.run_git(root, "cat-file", "-e", "$ref:$rel").code == 0

# ---- status: answer_status.jl's, with the dashboard's words ------------------------------------
"""
    status(root, id, q; fetch = true)
        -> (id, q, status, words, action, answer, photo, attempt, pushed_at, fetched, note)

Where question `q` of guide `id` stands, as 754's answer_status.jl says it, one of:
`ANSWER_HERE`, `ANSWER_NOT_PULLED`, `ANSWER_DELETED`, `AWAITING_RELEASE`, `COMMITTED_NOT_PUSHED`,
`SAVED_NOT_COMMITTED`, `WRONG_HEADING`, `PHOTO_NOT_LINKED`, `EMPTY_ATTEMPT`, `NO_ATTEMPT`,
`NO_WORK_FOLDER`. An answer already here wins over everything, because an earned answer stays
earned; then the answer on GitHub; then the furthest the attempt has got.

`words` is what the student reads; `action` is what the dashboard offers next: `open` (the
answer, at `answer`, relative to root), `update`, `restore`, `wait`, `submit`, `fix` (the
heading), `record`, or `none`. `attempt` is the attempt text this computer holds for the question.
With `fetch`, GitHub is asked first (`git fetch`, which changes no file); offline, `fetched` is
false and `note` says the status is what this computer last saw.
"""
function status(root, id, q; fetch::Bool = true)
    root = String(root)
    n = qnum(q)
    (valid_id(id) && n !== nothing) || return result(string(id), something(n, 0), "NO_ATTEMPT";
        words = "There is no study guide \"$id\" with a question \"$q\".", action = "none")
    Git.is_repo(root) || return result(String(id), n, "NO_WORK_FOLDER";
        words = "The work folder is not set up as a repository yet, so attempts cannot be sent " *
                "and answers cannot come back. The course setup makes it by cloning.", action = "none")
    fetched = fetch ? Git.fetch_remote(root).ok : true
    return status_of(root, String(id), n, fetched)
end

function result(id, n, st; words = "", action = "none", answer = "", photo = "", attempt = "",
                pushed_at = "", fetched = true)
    note = fetched ? "" : "GitHub could not be reached, so this is what this computer last saw."
    return (id = id, q = n, status = st, words = words, action = action, answer = answer,
            photo = photo, attempt = attempt, pushed_at = pushed_at, fetched = fetched, note = note)
end

function status_of(root, id, n, fetched)
    rel_attempt = attempt_rel(id)
    rel_answer = answer_rel(id, n)
    up = Git.upstream(root)
    local_path = abspath_of(root, rel_attempt)
    local_text = isfile(local_path) ? clean(read(local_path, String)) : ""
    secs = sections(local_text)
    mine = haskey(secs, n) ? get(secs[n], "attempt", "") : ""
    R(st; kw...) = result(id, n, st; attempt = mine, fetched, kw...)

    isfile(abspath_of(root, rel_answer)) && return R("ANSWER_HERE"; answer = rel_answer, action = "open",
        words = "The answer to question $n is here. It is the student's to open as often as wanted.")

    # Pulled once, then deleted or moved: an update would change nothing, so say so.
    exists_at(root, "HEAD", rel_answer) && return R("ANSWER_DELETED"; action = "restore",
        words = "The answer to question $n came back but is missing from this folder. Restore it " *
                "to see it again.")

    exists_at(root, up, rel_answer) && return R("ANSWER_NOT_PULLED"; action = "update",
        words = "The answer to question $n is on GitHub but not on this computer yet. Update to " *
                "bring it in.")

    head_text = something(text_at(root, "HEAD", rel_attempt), "")
    remote_text = something(text_at(root, up, rel_attempt), "")

    if n in real_attempts(remote_text)
        r = Git.run_git(root, "log", "-1", "--format=%cI", up, "--", rel_attempt)
        when = r.code == 0 ? String(strip(r.out)) : ""
        return R("AWAITING_RELEASE"; action = "wait", pushed_at = when,
            words = "The attempt at question $n is on GitHub$(isempty(when) ? "" : " (sent $when)"), " *
                    "and its answer has not come back yet. Answers are released about every 15 " *
                    "minutes; update in a little while. If more than an hour has passed, tell the " *
                    "teaching staff.")
    end
    n in real_attempts(head_text) && return R("COMMITTED_NOT_PUSHED"; action = "submit",
        words = "The attempt at question $n is committed on this computer but has not reached " *
                "GitHub, so no answer can come back yet. Submit it to send it.")
    n in real_attempts(local_text) && return R("SAVED_NOT_COMMITTED"; action = "submit",
        words = "The attempt at question $n is saved on this computer but not submitted, so no " *
                "answer can come back yet. Submit it to send it.")

    wh = wrong_heading(local_text, n)
    wh !== nothing && return R("WRONG_HEADING"; action = "fix",
        words = "Question $n is written under \"$wh\", which the course does not read: the heading " *
                "must say \"## Question $n\". Fix the heading, then submit.")

    photo = photo_for(root, id, n)
    if photo !== nothing && !haskey(secs, n)
        return R("PHOTO_NOT_LINKED"; action = "record", photo = photo,
            words = "There is a photo of the work for question $n, $photo, but no attempt names it " *
                    "yet, so it cannot earn the answer. Record the photo as the attempt, then submit.")
    end

    haskey(secs, n) && return R("EMPTY_ATTEMPT"; action = "record",
        words = "The attempt at question $n is empty or a placeholder such as \"idk\" or \"n/a\", " *
                "which earns no answer. Write one sentence on what was tried and where it stopped, " *
                "or add a photo of the work done on paper.")

    return R("NO_ATTEMPT"; action = "record",
        words = "There is no attempt at question $n yet. Work it and record the attempt first, typed " *
                "or as a photo of the work on paper; the answer comes back after it is submitted.")
end

"""
    statuses(root, id; questions = Int[], fetch = true) -> Vector

`status` for every question of guide `id` this computer knows of (an attempt section here, at
HEAD or on GitHub, a photo, an answer) and for each number in `questions` (the guide's own count,
from the course), with one fetch for them all.
"""
function statuses(root, id; questions = Int[], fetch::Bool = true)
    root = String(root)
    valid_id(id) || return Any[]
    Git.is_repo(root) || return [status(root, id, q; fetch = false) for q in questions]
    fetched = fetch ? Git.fetch_remote(root).ok : true
    id = String(id)
    rel = attempt_rel(id)
    p = abspath_of(root, rel)
    qs = Set{Int}(filter(!isnothing, qnum.(questions)))
    for text in (isfile(p) ? read(p, String) : "", something(text_at(root, "HEAD", rel), ""),
                 something(text_at(root, Git.upstream(root), rel), ""))
        union!(qs, keys(sections(text)))
    end
    found(dir, rx; skip = r"^$") = isdir(dir) ?
        [k for k in (tryparse(Int, m.captures[1]) for m in (match(rx, f) for f in readdir(dir) if !occursin(skip, f))
                     if m !== nothing) if k !== nothing && k >= 1] : Int[]
    union!(qs, found(joinpath(root, "study-guide"),
                     Regex("^$(id)-q0*(\\d+)(-[^./]*)?\\.(jpe?g|png|heic|heif|pdf)\$", "i"); skip = r"-answer\."i))
    union!(qs, found(joinpath(root, "feedback", "study-guide"), Regex("^$(id)-q(\\d+)-answer\\.pdf\$")))
    return [status_of(root, id, n, fetched) for n in sort(collect(qs))]
end

# ---- recording an attempt ----------------------------------------------------------------------
"A photo of work done on paper, in study-guide/, given as the attempt."
struct Photo
    name::String
end

# Statuses at which the question's attempt is committed: one attempt per question, so it stays.
const KEPT = ("ANSWER_HERE", "ANSWER_NOT_PULLED", "ANSWER_DELETED", "AWAITING_RELEASE", "COMMITTED_NOT_PUSHED")

refused(kind, error; st = nothing) =
    (ok = false, kind = kind, error = error, file = "", status = st === nothing ? "" : st.status,
     words = st === nothing ? "" : st.words)

"""
    record_attempt(root, id, q, text::AbstractString) -> (ok, kind, error, file, status, words)
    record_attempt(root, id, q, Photo(name))

Write question `q`'s attempt into study-guide/<id>.md: the student's words verbatim after
`attempt: `, or, for a photo already in study-guide/ under a name for the question, the line
`attempt: my worked solution is in the photo <name>` (the one line 754 let its skill write).
Nothing is committed; `submit` sends it.

Refused (`kind`): `:placeholder` (empty, or one of 754's placeholders: none, idk, skip, n/a, ...),
`:heading` (a line of the text would open another question's section), `:photo` (no such photo
for this question), `:recorded` (the attempt is already committed: one attempt per question),
`:unreadable` (with it the gate would not read the question as attempted), `:bad_id`,
`:no_work_folder`. Until it is committed, recording again replaces the attempt.
"""
function record_attempt(root, id, q, attempt::Union{AbstractString,Photo})
    Git.locked() do
        root = String(root)
        n = qnum(q)
        (valid_id(id) && n !== nothing) || return refused(:bad_id,
            "There is no study guide \"$id\" with a question \"$q\": a guide is sg1, sg2, ... or final, and a question a number.")
        id = String(id)
        Git.is_repo(root) || return refused(:no_work_folder,
            "The work folder is not set up as a repository yet, so the attempt cannot be saved " *
            "where the course reads it. The course setup makes it by cloning.")
        st = status_of(root, id, n, true)
        st.status in KEPT && return refused(:recorded,
            "The attempt at question $n is already committed, and each question takes one attempt, " *
            "so it stays as it is. " * st.words; st)

        body = if attempt isa Photo
            name = basename(replace(attempt.name, '\\' => '/'))
            name in photos_for(root, id, n) || return refused(:photo,
                "There is no photo \"$name\" for question $n in the study-guide folder (a photo is " *
                "named for its question, such as $id-q$(lpad(n, 2, '0')).jpg), so it cannot be the " *
                "attempt. Add the photo first, then record it.")
            "attempt: my worked solution is in the photo $name"
        else
            text = rstrip(replace(String(attempt), "\r\n" => "\n", "\r" => "\n"))
            t = strip(lowercase(strip(text)), '.')
            if t in EMPTY_ATTEMPTS
                return refused(:placeholder, isempty(t) ?
                    "The attempt is empty, so no answer would come back. Write one sentence on what " *
                    "was tried and where it stopped, or add a photo of the work done on paper." :
                    "\"$(strip(text))\" is a placeholder: the course's release reads it as no attempt, " *
                    "so no answer would come back. Write one sentence on what was tried and where it " *
                    "stopped, or add a photo of the work done on paper.")
            end
            for l in split(text, '\n')
                occursin(RE_Q, rstrip(l)) && return refused(:heading,
                    "A line of this attempt reads as a question heading (\"$(strip(l))\"), which the " *
                    "course's reader takes as the start of another question. Reword that line, then save again.")
            end
            "attempt: " * lstrip(text)
        end

        path = abspath_of(root, attempt_rel(id))
        old = isfile(path) ? read(path, String) : ""
        section = "## Question $n\n" * body * "\n"
        new = place(old, n, section)
        # The gate's own reading must find this attempt as written, and every other section as it was.
        secs_new, secs_old = sections(new), sections(old)
        meant = get(sections(section)[n], "attempt", "")
        ok = haskey(secs_new, n) && attempted(secs_new[n]) && get(secs_new[n], "attempt", "") == meant &&
             all(k -> k == n || get(secs_new, k, nothing) == secs_old[k], keys(secs_old))
        if !ok
            wh = findfirst(l -> occursin(WRONG_ANY, strip(l)), split(new, r"\r\n|\n"))
            return refused(:unreadable, wh !== nothing ?
                "Nothing was saved: the attempt file has a heading the course does not read " *
                "(\"$(strip(split(new, r"\r\n|\n")[wh]))\"), and it changes how question $n reads. " *
                "Fix that heading first, then save again." :
                "Nothing was saved: with this attempt the course's reader would not read question $n " *
                "as written (a line of it reads as another field, such as \"attempt:\"). Reword it and save again.")
        end
        mkpath(dirname(path))
        write(path, new)
        s = status_of(root, id, n, true)
        return (ok = true, kind = :ok, error = "", file = attempt_rel(id), status = s.status, words = s.words)
    end
end

# Any heading the gate does not read, for any number (wrong_heading's three forms).
const WRONG_ANY = r"^(#{1,6}\s*Problem\s+\d+\b|#{1,6}\s*\d+\.(\s|$)|\d+\.\s*\()"i

"""
The attempt file with question n's section set to `section`: in place of its own section (from its
heading to the next heading of either kind, so a block under a heading the gate does not read is
left alone), else before the first question numbered higher, else at the end. Line endings follow
the file's own.
"""
function place(old, n, section)
    nl = occursin("\r\n", old) ? "\r\n" : "\n"
    sec = replace(section, "\n" => nl)
    isempty(strip(old)) && return sec
    ls = split(old, r"\r\n|\n")
    isempty(last(ls)) && pop!(ls)
    heads = [(i, tryparse(Int, m.captures[1])) for (i, m) in ((i, match(RE_Q, rstrip(l))) for (i, l) in enumerate(ls)) if m !== nothing]
    own = findfirst(h -> h[2] == n, heads)
    newlines = split(chomp(sec), nl)
    if own !== nothing
        i = heads[own][1]
        stop = findnext(l -> occursin(RE_Q, rstrip(l)) || occursin(WRONG_ANY, strip(l)), ls, i + 1)
        j = stop === nothing ? length(ls) : stop - 1
        tail = j < length(ls) ? vcat(newlines, [""]) : newlines
        ls = vcat(ls[1:i-1], tail, ls[j+1:end])
    else
        later = findfirst(h -> h[2] !== nothing && h[2] > n, heads)
        if later !== nothing
            i = heads[later][1]
            gap = i > 1 && !isempty(strip(ls[i-1])) ? [""] : String[]
            ls = vcat(ls[1:i-1], gap, newlines, [""], ls[i:end])
        else
            while !isempty(ls) && isempty(strip(last(ls)))
                pop!(ls)
            end
            ls = vcat(ls, [""], newlines)
        end
    end
    return join(ls, nl) * nl
end

"""
    save_photo(root, id, q, data, ext) -> (ok, error, name, file)

Keep a photo (or PDF) of question q's work on paper in study-guide/, named as 754 names it:
`sg1-q03.jpg`, then `sg1-q03-2.jpg` for a second page. Recording it as the attempt is a separate
step (`record_attempt(root, id, q, Photo(name))`).
"""
function save_photo(root, id, q, data::AbstractVector{UInt8}, ext)
    Git.locked() do
        n = qnum(q)
        (valid_id(id) && n !== nothing) || return (ok = false, error = "Not a study guide question.", name = "", file = "")
        e = lowercase(lstrip(string(ext), '.'))
        e in PHOTO_EXTS || return (ok = false, name = "", file = "",
            error = "A photo (JPEG, PNG, HEIC) or a PDF, please: the course reads those.")
        length(data) > MAX_PHOTO && return (ok = false, error = "That file is over 15 MB.", name = "", file = "")
        dir = joinpath(String(root), "study-guide")
        mkpath(dir)
        base = "$id-q$(lpad(n, 2, '0'))"
        k = length(photos_for(root, id, n))
        name = k == 0 ? "$base.$e" : "$base-$(k + 1).$e"
        while isfile(joinpath(dir, name))
            k += 1
            name = "$base-$(k + 1).$e"
        end
        write(joinpath(dir, name), data)
        return (ok = true, error = "", name = name, file = "study-guide/$name")
    end
end

"""
    fix_heading(root, id, q) -> (ok, error, status, words)

At `WRONG_HEADING`, rewrite the one heading line the course does not read (`## Problem 3`,
`### 3.`, `3. (5 points)`) as `## Question 3`, and nothing else in the file.
"""
function fix_heading(root, id, q)
    Git.locked() do
        root = String(root)
        n = qnum(q)
        (valid_id(id) && n !== nothing && Git.is_repo(root)) ||
            return (ok = false, error = "Not a study guide question in a work repository.", status = "", words = "")
        st = status_of(root, String(id), n, true)
        st.status == "WRONG_HEADING" || return (ok = false, error = "The heading needs no fix.", status = st.status, words = st.words)
        path = abspath_of(root, attempt_rel(id))
        text = read(path, String)
        wh = wrong_heading(text, n)
        nl = occursin("\r\n", text) ? "\r\n" : "\n"
        ls = split(text, nl)
        i = findfirst(l -> strip(l) == wh, ls)
        ls[i] = "## Question $n"
        write(path, join(ls, nl))
        s = status_of(root, String(id), n, true)
        return (ok = true, error = "", status = s.status, words = s.words)
    end
end

"""
    restore_answer(root, id, q) -> (ok, error, status, words)

At `ANSWER_DELETED`, put the answer file back from the student's own history (`git restore` of
that one path), and nothing else.
"""
function restore_answer(root, id, q)
    Git.locked() do
        root = String(root)
        n = qnum(q)
        (valid_id(id) && n !== nothing && Git.is_repo(root)) ||
            return (ok = false, error = "Not a study guide question in a work repository.", status = "", words = "")
        st = status_of(root, String(id), n, true)
        st.status == "ANSWER_DELETED" || return (ok = false, error = "Nothing to restore.", status = st.status, words = st.words)
        r = Git.run_git(root, "restore", "--source=HEAD", "--staged", "--worktree", "--", answer_rel(String(id), n))
        s = status_of(root, String(id), n, true)
        return (ok = r.code == 0 && s.status == "ANSWER_HERE", error = r.code == 0 ? "" : Git.words(:failed),
                status = s.status, words = s.words)
    end
end

# ---- sending ------------------------------------------------------------------------------------
"""
    submit(root, id, q; also = String[], message = "", record = nothing)
        -> Git.submit's result, plus (status, words, answer)

Send question q's attempt: Git.submit with the attempt file, the photos of every question that has
a section in it (a photo named by an attempt line goes with it), and `also` (for a problem worked
script first, then by hand: its script and its hand photos, relative to root). The message is
754's, "Study guide sg1: question 3", unless one is given. Refused, with nothing sent, while the
question has no real attempt (`NO_ATTEMPT`, `EMPTY_ATTEMPT`, `WRONG_HEADING`, `PHOTO_NOT_LINKED`,
`NO_WORK_FOLDER`): an attempt that earns nothing is not worth a commit.
"""
function submit(root, id, q; also = String[], message::AbstractString = "", record = nothing)
    Git.locked() do
        root = String(root)
        st = status(root, id, q; fetch = false)
        if st.status in ("NO_ATTEMPT", "EMPTY_ATTEMPT", "WRONG_HEADING", "PHOTO_NOT_LINKED", "NO_WORK_FOLDER") || st.q == 0
            return (ok = false, kind = Symbol(lowercase(st.status)), error = st.words, note = "", commit = "",
                    committed = false, pushed = false, missing = String[], paths = String[], pulled = String[],
                    git = "", status = st.status, words = st.words, answer = st.answer)
        end
        id, n = String(id), st.q
        rel = attempt_rel(id)
        p = abspath_of(root, rel)
        paths = String[rel]
        for k in sort(collect(keys(sections(isfile(p) ? read(p, String) : ""))))
            append!(paths, ["study-guide/$f" for f in photos_for(root, id, k)])
        end
        append!(paths, [String(a) for a in also])
        # The course log's line is written only now that the attempt is real, and goes with it:
        # `record` gets the question numbers attempted so far (as strings) and returns the paths to send.
        record === nothing || append!(paths, [String(a) for a in record(string.(real_attempts(isfile(p) ? read(p, String) : "")))])
        msg = isempty(strip(message)) ? "Study guide $id: question $n" : String(message)
        r = Git.submit(root, paths; message = msg)
        s = status_of(root, id, n, r.ok)
        return merge(r, (status = s.status, words = s.words, answer = s.answer))
    end
end

end # module StudyGuide
