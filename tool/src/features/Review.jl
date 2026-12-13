# The pre-class review (use case W12; round 15): ISE 754's /review skill (v15) moved into the
# dashboard as a form. The lecture's brief names two or three of its code blocks and one what-if;
# for each block the student names a check, predicts, and only then can Run it, then gives a
# verdict in one word; then the what-if (the Nudge check); then the two questions in the student's
# own words, with 754's one re-ask after a nothing-answer; then the six multiple-choice questions,
# whose answers are shown only once all six are saved; the read-back, the change question, Submit.
# Every answer is appended to work/reviews/<stem>.md as it is given, with 754's headings and
# fields, so the file's own order shows what the student thought before each result was shown,
# and the pre-class report reads it as before. Submit sends that file and one activity-log line
# with Git.submit. docs/review.md has the brief's format, the file's, and the choices made.
#
# Included at the end of module Server (README, "Adding a feature"): route!, course_field!,
# Lectures, lecture_root, course_file, today_for, session!, ask, SCENARIOS are in scope.

using SHA
isdefined(@__MODULE__, :Git) || include(joinpath(@__DIR__, "..", "Git.jl"))

# ---------- the wording, as 754's review-spec block (SKILL.md v15) gives it ----------
const RV = Dict(
    "heading.comfortable" => "## Most comfortable with",
    "heading.difficult" => "## Most difficult, or a question",
    "heading.six" => "## Six questions",
    "heading.shown" => "## Answers shown",
    "heading.revised" => "## Revised, or no change",
    "heading.change" => "## What I would change about this review",
    "prompt.lead" => "Two questions in your own words now; there are no wrong answers.",
    "prompt.item2" => "What material in this lecture do you feel most comfortable with?",
    "prompt.item3" => "What did you find most difficult, what would you like explained, or what question do you have about the material?",
    "prompt.reask" => "I'll ask once more, in your own words:",
    "prompt.item5" => "Here is what you said earlier, word for word. Would you change either answer? \"No change\" is a fine answer.",
    "prompt.change" => "Now one about this tool rather than the lecture: what would you change about how this review works? \"Nothing\" is a fine answer.",
    "none.line" => "- six questions: none in this lecture's brief",
    "noanswer" => "(no answer)",
    # The talk (the panel's step between the what-if and item 2), written before item 2 under
    # headings 754's review_gate.jl recognizes: `## Asked along the way` (754's own), and a plant
    # and a big-idea section, which its `check` flags only when they come after item 2.
    "heading.along" => "## Asked along the way",
    "heading.plant" => "## Planted-error rehearsal",
    "heading.bigidea" => "## Big-idea backstop",
    # The after-phase (step 6b, docs/review.md): 754's own heading, written by review_after_record.
    "heading.after" => "## Answered after the questions",
)
const RV_REASK = split("(no answer) | nothing | none | no | nope | n/a | na | - | ? | idk | skip | nothing to note | nothing in particular | nothing comes to my mind | i'm fine | im fine | i am fine | i'm good | im good | i am good | all good | no questions | im good to go | i'm good to go | i don't have any question yet", " | ")
const RV_NOCHANGE = split("no change | no changes | no | none | nope | same | keep them | no, that's fine", " | ")
const RV_CHECKS = ["Units", "Bounds", "Assumptions", "Prior", "Nudge", "Landmark", "Triangulate", "Balance", "Source"]
# The nine names as the homework Check reads them, from Lecture 1.2, Sec. 3.2 (Homework.nine_checks);
# RV_CHECKS is only the fallback for a lecture that cannot be read (docs/review.md, A4).
rv_checks() = (n = try Homework.nine_checks(lecture_root()) catch; nothing end; n === nothing ? RV_CHECKS : n)
const RV_VERDICTS = ["accept", "reject", "escalate"]
const RV_FORM = "ISE 453 course dashboard, review form 1"

rv_lines(text) = [rstrip(l, '\r') for l in split(text, '\n')]
rv_collapse(s) = replace(strip(s), r"\s+" => " ")
rv_short(s) = bytes2hex(sha256(s))[1:12]
rv_oneline(s) = rv_collapse(replace(String(s), r"\r?\n" => " "))
# 754's comparison form of an answer: casefolded, straight apostrophes, a leading "- " and one
# trailing "." or "!" removed, whitespace collapsed.
function rv_norm(s)
    t = rv_collapse(replace(lowercase(String(s)), '’' => '\'', '‘' => '\''))
    startswith(t, "- ") && (t = rv_collapse(t[3:end]))
    (!isempty(t) && last(t) in ('.', '!')) && (t = rv_collapse(t[1:prevind(t, lastindex(t))]))
    return t
end
rv_nothing(s) = rv_norm(s) in Set(rv_norm.(RV_REASK))

# ---------- the brief: <topic>/<stem>.review.md beside the lecture ----------
struct RvItem
    label::String       # the file's heading after "## ", exactly as the brief's #### heading gives it
    block::String       # "Code block 1", or "Model: <title>"; empty for an example with no code
    ask::String         # the brief's question, asked as written
    result::String      # the lecture's own result, for an example with no code block
    change::String      # a what-if's input line, as the block has it
end
struct RvQ
    id::String
    code::String
    stem::String
    options::Vector{Tuple{Char,String}}
end
struct RvBrief
    stem::String
    path::String
    text::String
    items::Vector{RvItem}
    notcovered::String
    whatif::Union{RvItem,Nothing}
    has_six::Bool
    questions::Vector{RvQ}
    keytok::Dict{String,String}
    cite::Dict{String,String}
    targets::Dict{String,Int}
    misc::Dict{Int,String}
    plain::Bool
end

# Where a lecture's brief is: PROTO_REVIEWS (a folder of <stem>.review.md, for tests), then, in
# course mode, ISE453/handouts/reviews/<stem>.review.md (staff-released with the lecture's
# posting), then beside the lecture in the course materials (the lecture root, <topic>/<stem>.review.md, as the lecture's
# .qmd, .reading.md and .student.jl sit), then the sample course's course/reviews/ (the prototype's
# stand-in for the materials, as course/release/ stands in for the instructor repository).
function rv_brief_path(L)
    cands = String[]
    p = get(ENV, "PROTO_REVIEWS", "")
    isempty(p) || push!(cands, joinpath(p, L.stem * ".review.md"))
    course_mode() && push!(cands, joinpath(course_parent(), "handouts", "reviews", L.stem * ".review.md"))
    root = lecture_root()
    isempty(root) || push!(cands, joinpath(root, L.dir, L.stem * ".review.md"))
    push!(cands, joinpath(COURSE, "reviews", L.stem * ".review.md"))
    i = findfirst(isfile, cands)
    return i === nothing ? "" : cands[i]
end

function rv_parse_brief(stem, path, text)
    ls = rv_lines(text)
    items = RvItem[]; whatif = nothing; notcovered = ""
    qs = RvQ[]; keytok = Dict{String,String}(); cite = Dict{String,String}()
    targets = Dict{String,Int}(); misc = Dict{Int,String}()
    has_six = any(l -> strip(l) == "### Six questions", ls)
    plain = false
    zone = :none
    cur = nothing            # the item the field lines belong to
    field = ""               # the last field, which a continuation line extends
    pending = Dict{String,String}[]
    for l in ls
        s = strip(l)
        if startswith(s, "### ")
            zone = s == "### The review's examples" ? :items : s == "### What-if" ? :whatif :
                   s == "### Six questions" ? :six : s == "### Six-question key" ? :key :
                   s == "### Misconceptions to anticipate" ? :misc : :none
            cur = nothing; field = ""
            continue
        end
        if zone in (:items, :whatif)
            m = match(r"^####\s+(.+?)\s*$", s)
            if m !== nothing
                cur = Dict{String,String}("label" => String(m[1]), "zone" => String(zone))
                push!(pending, cur); field = ""
                continue
            end
            m = match(r"^not covered:\s*(.*)$", s)
            if m !== nothing
                notcovered = String(m[1]); cur = nothing; field = ""
                continue
            end
            m = match(r"^(block|ask|result|change):\s*(.*)$", s)
            if m !== nothing && cur !== nothing
                cur[m[1]] = String(m[2]); field = String(m[1])
                continue
            end
            # a line under a field continues it; a blank line ends it
            if isempty(s)
                field = ""
            elseif cur !== nothing && !isempty(field)
                cur[field] = cur[field] * " " * String(s)
            end
        elseif zone == :six
            m = match(r"^####\s+(Q\d+)\s*$", s)
            if m !== nothing
                push!(qs, RvQ(String(m[1]), "", "", Tuple{Char,String}[])); field = ""
                continue
            end
            isempty(qs) && continue
            m = match(r"^- ([A-E])\. (.*)$", s)
            if m !== nothing
                push!(qs[end].options, (m[1][1], String(m[2]))); field = ""
                continue
            end
            m = match(r"^(code|stem|category):\s*(.*)$", s)
            if m !== nothing
                q = qs[end]
                m[1] == "code" && (qs[end] = RvQ(q.id, String(m[2]), q.stem, q.options))
                m[1] == "stem" && (qs[end] = RvQ(q.id, q.code, String(m[2]), q.options))
                field = String(m[1])
                continue
            end
            if !isempty(s) && field == "stem"
                q = qs[end]; qs[end] = RvQ(q.id, q.code, q.stem * " " * s, q.options)
            elseif isempty(s)
                field = ""
            end
        elseif zone == :key
            rv_norm(s) == "- key form: plain" && (plain = true; continue)
            m = match(r"^- (Q\d+):\s*(\S+)\s*(?:·\s*(.*))?$", s)
            m === nothing && continue
            keytok[m[1]] = String(m[2])
            if m[3] !== nothing
                c = String(strip(m[3]))
                tm = match(r"\s*·?\s*targets\s+M(\d+)\s*$", c)
                if tm !== nothing
                    targets[m[1]] = parse(Int, tm[1])
                    c = String(strip(c[1:prevind(c, tm.offset)]))
                    endswith(c, "·") && (c = String(strip(c[1:prevind(c, lastindex(c))])))
                end
                cite[m[1]] = c
            end
        elseif zone == :misc
            m = match(r"^(\d+)\.\s+\*\*(.+?)\*\*", s)
            m === nothing || (misc[parse(Int, m[1])] = String(strip(m[2])))
        end
    end
    for d in pending
        it = RvItem(d["label"], get(d, "block", ""), get(d, "ask", ""), get(d, "result", ""), get(d, "change", ""))
        d["zone"] == "items" ? push!(items, it) : (whatif === nothing && (whatif = it))
    end
    return RvBrief(stem, path, String(text), items, notcovered, whatif, has_six, qs, keytok, cite, targets, misc, plain)
end

# The seal of one key, as 754's review_gate.jl makes it: the letter bound to its option's text, so
# an option edited after the key was set no longer matches. "ise453" briefs, and 754's own unchanged.
rv_seal(course, stem, qid, letter, text) = bytes2hex(sha256("$course|$stem|$qid|$letter|$(rv_collapse(text))"))[1:12]
function rv_key(b::RvBrief, q::RvQ)
    tok = get(b.keytok, q.id, nothing)
    tok === nothing && return nothing
    if occursin(r"^[A-E]$", tok)
        b.plain || return nothing
        return any(o -> o[1] == tok[1], q.options) ? tok[1] : nothing
    end
    for (L, txt) in q.options, course in ("ise453", "ise754")
        rv_seal(course, b.stem, q.id, L, txt) == tok && return L
    end
    return nothing
end

# A brief's problems, said plainly (the page shows them; staff fix the brief).
function rv_brief_problems(b::RvBrief, L)
    out = String[]
    isempty(b.items) && push!(out, "the brief names no examples under “### The review's examples”")
    bs = isempty(lecture_root()) ? Lectures.Block[] : Lectures.blocks(lecture_root(), L)
    for it in vcat(b.items, b.whatif === nothing ? RvItem[] : [b.whatif])
        if !isempty(it.block) && rv_block(bs, it.block) === nothing
            push!(out, "“$(it.label)” names $(it.block), which lecture $(L.id) does not have")
        elseif isempty(it.block) && isempty(it.result)
            push!(out, "“$(it.label)” has neither a block nor a result")
        end
        isempty(it.ask) && push!(out, "“$(it.label)” has no ask: line")
    end
    w = b.whatif
    if w !== nothing
        bk = rv_block(bs, w.block)
        (bk === nothing || rv_find_line(bk.code, w.change) === nothing) && push!(out, "the what-if's change: line is not a line of $(w.block)")
    end
    for q in b.questions
        rv_key(b, q) === nothing && push!(out, "$(q.id)'s key matches no option")
    end
    return out
end

# "Code block 3" or "Model: <title>" (the student script's own names), to the lecture's block.
function rv_block(bs, name)
    m = match(r"^Code block (\d+)$"i, strip(name))
    m !== nothing && return (i = findfirst(b -> b.kind in (:code, :display) && b.n == parse(Int, m[1]), bs); i === nothing ? nothing : bs[i])
    m = match(r"^Model:\s*(.+)$"i, strip(name))
    m !== nothing && return (i = findfirst(b -> b.kind === :model && lowercase(b.title) == lowercase(strip(m[1])), bs); i === nothing ? nothing : bs[i])
    return nothing
end
rv_codeline(l) = rv_collapse(split(l, '#'; limit = 2)[1])
function rv_find_line(code, line)
    want = rv_codeline(line)
    isempty(want) && return nothing
    return findfirst(l -> rv_codeline(l) == want, split(code, '\n'))
end

# ---------- where things are ----------
# The student's work repository: PROTO_WORK; else the course folder itself when it is a repository
# (the buildout's layout, the dashboard's root being ISE453/work); else its work/ folder (the
# prototype's layout, where the work items already live under work/).
function rv_work_of(root)
    p = get(ENV, "PROTO_WORK", "")
    isempty(p) || return normpath(p)
    repo_root(root) && return String(root)          # Server's rule, shared with the work items' (items_dir)
    return joinpath(root, "work")
end
rv_work(t) = rv_work_of(t.root)        # the link's tools read the same folder from Link.Ctx's root
rv_rel(L) = "reviews/" * L.stem * ".md"
rv_file(t, L) = joinpath(rv_work(t), "reviews", L.stem * ".md")
rv_logfile(t) = joinpath(rv_work(t), "activity-log.jsonl")

function rv_course()
    f = course_file()
    isfile(f) ? JSON3.read(read(f, String)) : nothing
end
function rv_meeting(c, id)
    c === nothing && return nothing
    for m in c.meetings
        L = get(m, :lecture, nothing)
        L !== nothing && String(L.id) == id && get(m, :review, nothing) !== nothing && return m
    end
    return nothing
end
rv_due(m) = String(get(m.review, :due, String(m.date) * "T07:00"))
# Open from its release (course.json's review.release when it gives one, else once the lecture is
# posted) until review.due, 7:00 am on its class day; then closed. "Now" is the course's day (a
# sample calendar's, as everywhere in the dashboard) at the clock's time, as the page's reviewOpen.
function rv_status(c, m)
    now_ = today_for(c).date * "T" * Dates.format(Dates.now(), "HH:MM")
    rel = get(m.review, :release, nothing)
    posted = get(m.lecture, :posted, false) === true
    rel === nothing && !posted && return (status = "before", release = "")
    rel !== nothing && now_ < String(rel) && return (status = "before", release = String(rel))
    return (status = now_ < rv_due(m) ? "open" : "closed", release = rel === nothing ? "" : String(rel))
end

# ---------- the review file: append-only, 754's last-run rule ----------
function rv_runs(text)
    ls = rv_lines(text)
    starts = findall(l -> startswith(l, "# Review"), ls)
    return ls, starts
end
function rv_last_run(text)
    ls, starts = rv_runs(text)
    return isempty(starts) ? String[] : String.(ls[last(starts):end])
end
function rv_sections(run)
    header = String[]
    secs = Pair{String,Vector{String}}[]
    for l in run
        if startswith(l, "## ")
            push!(secs, String(rstrip(l)) => String[])
        elseif isempty(secs)
            push!(header, l)
        else
            push!(secs[end].second, l)
        end
    end
    return header, secs
end
rv_sec(secs, h) = (i = findfirst(p -> lowercase(rv_collapse(p.first)) == lowercase(rv_collapse(h)), secs); i === nothing ? nothing : secs[i].second)
function rv_fields(lines)
    out = Tuple{String,String}[]
    for l in lines
        m = match(r"^- ([^:]{1,48}):\s?(.*)$", l)
        m === nothing || push!(out, (lowercase(strip(m[1])), String(m[2])))
    end
    return out
end
rv_field(lines, k) = (lines === nothing ? nothing : (f = rv_fields(lines); i = findfirst(x -> x[1] == k, f); i === nothing ? nothing : f[i][2]))
# A field with the lines indented under it: a block that printed a table keeps its lines, fenced
# and indented two spaces under `- actual:`, and they are read back as printed (one per line).
function rv_field_more(lines, k)
    lines === nothing && return nothing
    i = findfirst(l -> (m = match(r"^- ([^:]{1,48}):", l); m !== nothing && lowercase(strip(m[1])) == k), lines)
    i === nothing && return nothing
    v = String(match(r"^- [^:]{1,48}:\s?(.*)$", lines[i])[1])
    more = String[]
    for l in lines[i+1:end]
        startswith(l, "  ") || break
        s = l[3:end]
        startswith(s, "```") || push!(more, String(s))
    end
    return isempty(more) ? v : join(more, "\n")
end
rv_all(lines, k) = lines === nothing ? String[] : [v for (kk, v) in rv_fields(lines) if kk == k]
rv_standing(lines) = (a = rv_all(lines, "said again"); isempty(a) ? rv_field(lines, "said") : last(a))
rv_nonblank(lines) = join([rstrip(l) for l in lines if !isempty(strip(l))], "\n")
rv_readback_sha(c, d) = rv_short(rv_nonblank(c) * "\n\n" * rv_nonblank(d))

# One open-ended item (2 or 3): said, then the one re-ask after a nothing-answer.
function rv_item_state(sec)
    sec === nothing && return (said = nothing, again = nothing, reask = false, done = false)
    said = rv_field(sec, "said")
    again = isempty(rv_all(sec, "said again")) ? nothing : last(rv_all(sec, "said again"))
    reask = said !== nothing && again === nothing && rv_nothing(said)
    return (said = said, again = again, reask = reask, done = said !== nothing && !reask)
end

# The talk in the panel, as the run's file holds it: open until `## Asked along the way` is
# written (by the assistant's record, or by Done), then "recorded" or "done", with what the record
# gave: the assistant's message count, the student's own questions, the plant and the big idea.
yesno(v) = v === nothing ? nothing : lowercase(strip(v)) == "yes" ? true : lowercase(strip(v)) == "no" ? false : nothing
function rv_talk(secs)
    along = rv_sec(secs, RV["heading.along"])
    ip = findfirst(p -> startswith(p.first, RV["heading.plant"]), secs)
    plant = ip === nothing ? nothing : (example = rv_field(secs[ip].second, "example"), planted = rv_field(secs[ip].second, "planted"),
                                        caught = yesno(rv_field(secs[ip].second, "caught")))
    big = rv_sec(secs, RV["heading.bigidea"])
    along === nothing && return (state = "open", turns = nothing, questions = String[], plant = plant, big_idea = nothing, notes = "")
    turns = rv_field(along, "turns")
    return (state = rv_field(along, "talk") === nothing ? "recorded" : "done",
            turns = turns === nothing ? nothing : tryparse(Int, turns), questions = rv_all(along, "student asked"),
            plant = plant, notes = something(rv_field(along, "notes"), ""),
            big_idea = big === nothing ? nothing : (reached = yesno(rv_field(big, "reached")), provenance = rv_field(big, "provenance")))
end

# The last run, read back into what the page shows and what comes next.
function rv_state(b::RvBrief, text)
    run = rv_last_run(text)
    header, secs = rv_sections(run)
    ex(it) = (s = rv_sec(secs, "## " * it.label);
              (started = s !== nothing, check = rv_field(s, "check"), predicted = rv_field(s, "predicted"),
               changed = rv_field(s, "changed"), actual = rv_field_more(s, "actual"), verdict = rv_field(s, "verdict")))
    items = [ex(it) for it in b.items]
    whatif = b.whatif === nothing ? nothing : ex(b.whatif)
    c = rv_item_state(rv_sec(secs, RV["heading.comfortable"]))
    d = rv_item_state(rv_sec(secs, RV["heading.difficult"]))
    six = rv_sec(secs, RV["heading.six"])
    answers = six === nothing ? nothing : Dict(q.id => something(rv_field(six, lowercase(q.id)), RV["noanswer"]) for q in b.questions)
    shown = rv_sec(secs, RV["heading.shown"])
    rev = rv_sec(secs, RV["heading.revised"])
    change = rv_sec(secs, RV["heading.change"])
    changed = change === nothing ? nothing : (l = findfirst(x -> startswith(x, "- "), change); l === nothing ? "" : change[l][3:end])
    talk = rv_talk(secs)
    # The after-phase's entries (review_after_record): each `- asked for:` starts one, with its
    # `places used:` and `said:`; the follow-up questions are kept for the log line.
    asec = rv_sec(secs, RV["heading.after"])
    entries = NamedTuple{(:asked_for, :places, :said),Tuple{String,String,String}}[]
    for (k, v) in (asec === nothing ? Tuple{String,String}[] : rv_fields(asec))
        k == "asked for" && push!(entries, (asked_for = v, places = "", said = ""))
        isempty(entries) && continue
        k == "places used" && (entries[end] = (asked_for = entries[end].asked_for, places = v, said = entries[end].said))
        k == "said" && (entries[end] = (asked_for = entries[end].asked_for, places = entries[end].places, said = v))
    end
    after = (entries = entries, questions = rv_all(asec, "follow-up asked"))
    next = if isempty(run)
        "item:1"
    else
        k = findfirst(x -> x.verdict === nothing, items)
        if k !== nothing
            items[k].predicted === nothing ? "item:$k" : items[k].actual === nothing ? "run:$k" : "verdict:$k"
        elseif whatif !== nothing && whatif.verdict === nothing
            whatif.predicted === nothing ? "whatif" : whatif.actual === nothing ? "whatif-run" : "whatif-verdict"
        elseif talk.state == "open" && rv_sec(secs, RV["heading.comfortable"]) === nothing
            "talk"                          # item 2 stays locked until the record, or Done
        elseif !c.done
            c.reask ? "comfortable-again" : "comfortable"
        elseif !d.done
            d.reask ? "difficult-again" : "difficult"
        elseif six === nothing && b.has_six
            "six"
        elseif shown === nothing
            "reveal"
        elseif rv_field(rev, "said") === nothing
            "revised"
        elseif change === nothing
            "change"
        else
            "submit"
        end
    end
    return (items = items, whatif = whatif, comfortable = c, difficult = d, answers = answers,
            shown = shown === nothing ? nothing : [l[3:end] for l in shown if occursin(r"^- Q\d+:", l)],
            readback = rev === nothing ? nothing : (comfortable = rv_field(rev, "read back comfortable"), difficult = rv_field(rev, "read back difficult")),
            revised = rv_field(rev, "said"), change = changed, next = next,
            started = rv_field(header, "started"), talk = talk, after = after,
            # the link is closed for the review from the talk's end on (754: items 2 to 5 measure
            # the student); a run written before the talk existed counts from item 2
            talk_over = talk.state != "open" || c.said !== nothing)
end

# Append to the file and read it back: nothing counts as saved, and nothing is shown, until the
# write has landed (754's rule for every prediction).
function rv_append!(path, add)
    mkpath(dirname(path))
    old = isfile(path) ? read(path, String) : ""
    new = old * add
    write(path, new)
    read(path, String) == new || error("The review file did not save.")
    return new
end
# The file's times: the course's day (a sample calendar's own day, or PROTO_TODAY, as rv_status
# reads "now") at the clock's time, so `- started:` and the log agree with the review's own dates.
function rv_now()
    c = rv_course()
    day = c === nothing ? string(Dates.today()) : today_for(c).date
    return day * "T" * Dates.format(Dates.now(), "HH:MM:SS")
end
function rv_run_header(b, L, text)
    ls, starts = rv_runs(text)
    n = length(starts) + 1
    title = "# Review — $(L.id) $(L.short)" * (n > 1 ? "  (run $n, $(first(rv_now(), 10)))" : "")
    covers = join([strip(split(it.label, " — ")[1]) for it in b.items], ", ")
    return (isempty(text) ? "" : (endswith(text, "\n") ? "" : "\n") * "\n---\n\n") * title * "\n" *
           "- review form: $RV_FORM\n" *
           "- session covers: $covers\n" *
           (isempty(b.notcovered) ? "" : "- not covered: $(b.notcovered)\n") *
           "- started: $(rv_now())\n"
end

# ---------- the submitted record: one activity-log line per run sent ----------
function rv_log_lines(t)
    f = rv_logfile(t)
    isfile(f) || return Any[]
    out = Any[]
    for l in eachline(f)
        isempty(strip(l)) && continue
        x = try JSON3.read(l) catch; nothing end
        x === nothing || push!(out, x)
    end
    return out
end
rv_logged(t, id) = count(x -> get(x, :activity, "") == "review" && string(get(x, :lecture_id, "")) == id, rv_log_lines(t))
function rv_submitted(t, L, text)
    runs = length(rv_runs(text)[2])
    runs > 0 && rv_logged(t, L.id) >= runs
end
# Sent: the file as GitHub holds it, read from what this computer last fetched (no network).
function rv_sent(t, L)
    w = rv_work(t)
    Git.is_repo(w) || return false
    up = Git.upstream(w)
    Git.rev(w, up) === nothing && return false
    Git.run_git(w, "ls-tree", "--name-only", up, "--", rv_rel(L)).out |> strip |> isempty && return false
    return Git.run_git(w, "diff", "--quiet", up, "--", rv_rel(L)).code == 0
end

# ---------- runs: the review's own Julia session, apart from the lecture page's ----------
# A what-if changes the session's values, so the review's runs never share the lecture page's.
const RV_RAN = Dict{String,Vector{String}}()
function rv_session(t, L)
    dir = joinpath(t.root, "lectures")
    mkpath(dir)
    return session!(t, joinpath(dir, "." * L.stem * ".review.jl"))
end
function rv_ran!(s)
    alive = s.worker !== nothing && process_running(s.worker.proc)
    alive || (RV_RAN[s.path] = String[])
    return get!(RV_RAN, s.path, String[])
end
rv_printed(r) = [String(rstrip(l)) for l in split(something(get(r, :out, ""), ""), '\n') if !isempty(strip(l))]
const RV_ACTUAL_LINES = 40
# The student's run as the file keeps it. `name = value` lines (what @show prints) and a value are
# joined on one line with "; ", as 754's `- actual:` is one line; a block that prints anything else
# on several lines (a table) keeps its lines as printed, fenced and indented under `- actual:`.
function rv_actual(r)
    parts = rv_printed(r)
    v = get(r, :value, nothing)
    vs = (v !== nothing && !isempty(strip(string(v)))) ? String(strip(string(v))) : ""
    if length(parts) > 1 && !all(l -> occursin(r"^\S.*? = \S", l), parts)
        ls = vcat(parts, isempty(vs) ? String[] : [String(rstrip(l)) for l in split(vs, '\n') if !isempty(strip(l))])
        cut = length(ls) > RV_ACTUAL_LINES
        ls = [length(l) > 300 ? first(l, 297) * "..." : l for l in ls[1:min(end, RV_ACTUAL_LINES)]]
        return "(as the block printed it, $(length(ls)) lines$(cut ? ", the rest cut" : ""))\n  ```\n" *
               join(["  " * l for l in ls], "\n") * "\n  ```"
    end
    isempty(vs) || push!(parts, vs)
    s = rv_oneline(join(parts, "; "))
    return isempty(s) ? "(the block printed nothing)" : length(s) > 600 ? first(s, 597) * "..." : s
end
# The run's lines, back from the file's `- actual:` (as rv_field_more reads it): a table's lines as
# printed, else the one line split at its "; ".
rv_actual_lines(a) = occursin('\n', a) ? String.(split(a, '\n')) : String.(split(a, "; "))
function rv_eval(s, code)
    r = ask(s, (:eval, code, "", ""))
    return merge(r.result, (out = r.out,))
end
# A block, with what it needs from earlier in the lecture that this session has not run yet.
function rv_run_block(t, L, b)
    s = rv_session(t, L)
    ran = rv_ran!(s)
    a = Lectures.assemble(lecture_root(), L, [b.id]; ran = filter(!=(b.id), ran), env = course_env(), cachedir = cache_dir())
    a.ok || return (ok = false, reason = a.reason)
    r = rv_eval(s, a.code)
    get(r, :error, nothing) === nothing && union!(ran, a.ran)
    return merge(r, (ok = true,))
end
# The block's own code as the session runs it (its earlier blocks already run there).
function rv_block_code(t, L, b)
    s = rv_session(t, L)
    a = Lectures.assemble(lecture_root(), L, [b.id]; ran = filter(!=(b.id), rv_ran!(s)), env = course_env(), cachedir = cache_dir())
    return a.ok ? a.code : ""
end
# `name = value` lines (what @show prints) before and after, to say which values moved.
function rv_moved(r0, r1)
    kv(r) = (d = Pair{String,String}[]; for l in rv_printed(r); m = match(r"^(.+?) = (.*)$", l); m === nothing || push!(d, String(m[1]) => String(m[2])); end; d)
    a, b = kv(r0), kv(r1)
    bd = Dict(b)
    moved = [(name = k, was = v, now = bd[k]) for (k, v) in a if haskey(bd, k) && bd[k] != v]
    same = [k for (k, v) in a if haskey(bd, k) && bd[k] == v]
    v0, v1 = string(something(get(r0, :value, nothing), "")), string(something(get(r1, :value, nothing), ""))
    (v0 != v1 && !(isempty(v0) && isempty(v1))) && push!(moved, (name = "its value", was = v0, now = v1))
    return moved, same
end
function rv_moved_text(moved, same, r0, r1)
    if isempty(moved) && isempty(same)
        return rv_oneline("before: " * rv_actual(r0) * "; after: " * rv_actual(r1))
    end
    s = isempty(moved) ? "moved: nothing" : "moved: " * join(["$(m.name) = $(m.now) (was $(m.was))" for m in moved], "; ")
    isempty(same) || (s *= "; unchanged: " * join(same, ", "))
    return rv_oneline(s)
end

# ---------- what the page is given ----------
function rv_lookup(id)
    root = lecture_root()
    L = isempty(root) ? nothing : Lectures.lec(root, String(id))
    return root, L
end
function rv_page(t, id)
    id = String(id)
    root, L = rv_lookup(id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    c = rv_course()
    m = rv_meeting(c, id)
    m === nothing && return (ok = false, reason = "Lecture $id has no review in the course calendar.")
    st = rv_status(c, m)
    path = rv_file(t, L)
    text = isfile(path) ? read(path, String) : ""
    bp = rv_brief_path(L)
    base = (ok = true, id = id, stem = L.stem, title = "$(L.id) $(L.short)", date = String(m.date), due = rv_due(m),
            status = st.status, release = st.release, file = (course_mode() ? "" : "work/") * rv_rel(L), text = text,
            submitted = rv_submitted(t, L, text), sent = isempty(text) ? false : rv_sent(t, L),
            runs = length(rv_runs(text)[2]), brief = !isempty(bp), checks = rv_checks(),
            prompts = (lead = RV["prompt.lead"], item2 = RV["prompt.item2"], item3 = RV["prompt.item3"],
                       reask = RV["prompt.reask"], item5 = RV["prompt.item5"], change = RV["prompt.change"]))
    isempty(bp) && return merge(base, (problems = String[], items = [], whatif = nothing, six = [], state = nothing))
    b = rv_parse_brief(L.stem, bp, read(bp, String))
    bs = Lectures.blocks(root, L)
    item(it) = (bk = rv_block(bs, it.block);
                (label = it.label, block = it.block, ask = it.ask, code = bk === nothing ? "" : bk.code,
                 title = bk === nothing ? "" : Lectures.label(bk), example = bk === nothing ? "" : bk.cell,
                 result = it.result, change = it.change,
                 line = bk === nothing || isempty(it.change) ? 0 : something(rv_find_line(bk.code, it.change), 0)))
    s = isempty(text) ? nothing : rv_state(b, text)
    sub = base.submitted
    # Gating: the key never leaves the server before the six are saved; the shown lines are the
    # file's own, written at the reveal.
    return merge(base, (problems = rv_brief_problems(b, L), items = [item(it) for it in b.items],
                        whatif = b.whatif === nothing ? nothing : item(b.whatif),
                        six = [(id = q.id, code = replace(q.code, r"\s*\(L\d+\)" => ""), stem = q.stem, options = [(letter = string(o[1]), text = o[2]) for o in q.options]) for q in b.questions],
                        has_six = b.has_six, notcovered = b.notcovered,
                        state = s === nothing ? nothing : merge(s, (next = sub ? "done" : s.next,)),
                        missed = s === nothing || s.shown === nothing ? String[] : rv_missed(b, s),
                        # the page closes the link while this run's talk is over (rv_state's talk_over)
                        # except in the after-phase (the change saved, not yet submitted: step 6b)
                        link_closed = s !== nothing && s.talk_over && !(s.next == "submit" && !sub),
                        plant_made = s !== nothing && s.next == "talk" && rv_plant_get(t.root, L, text) !== nothing))
end
# For each of the six not answered right, the misunderstanding its key line targets (754's map),
# shown on the page after the reveal and never written to the file.
function rv_missed(b, s)
    out = String[]
    for q in b.questions
        n = get(b.targets, q.id, nothing)
        (n === nothing || !haskey(b.misc, n)) && continue
        k = rv_key(b, q)
        k === nothing && continue
        get(s.answers, q.id, "") == string(k) && continue
        push!(out, "$(q.id): the misunderstanding it checks for: $(b.misc[n])")
    end
    return out
end

# ---------- the steps, each appended as it is given ----------
struct RvRefuse <: Exception
    reason::String
end
# Everything a step needs, checked the same way: the lecture, an open review, its brief, a run not
# yet submitted, and the step it asks for being the one that comes next.
function rv_ctx(t, body)
    id = String(get(body, :id, ""))
    root, L = rv_lookup(id)
    L === nothing && return RvRefuse("No lecture $id.")
    c = rv_course()
    m = rv_meeting(c, id)
    m === nothing && return RvRefuse("Lecture $id has no review.")
    st = rv_status(c, m).status
    st == "open" || return RvRefuse(st == "before" ? "The review for lecture $id is not open yet." :
                                     "The review for lecture $id closed at 7:00 am on its class day; it can be read, not changed.")
    bp = rv_brief_path(L)
    isempty(bp) && return RvRefuse("Lecture $id's review has no brief yet.")
    b = rv_parse_brief(L.stem, bp, read(bp, String))
    path = rv_file(t, L)
    text = isfile(path) ? read(path, String) : ""
    !isempty(text) && rv_submitted(t, L, text) && return RvRefuse("This review is submitted; start it again to add a second run.")
    s = isempty(text) ? nothing : rv_state(b, text)
    return (id = id, L = L, b = b, path = path, text = text, s = s, next = s === nothing ? "item:1" : s.next)
end
rv_step(f) = (t, req, body) -> begin
    body === nothing && return (ok = false, reason = "Nothing was sent.")
    try
        x = rv_ctx(t, body)
        x isa RvRefuse && return (ok = false, reason = x.reason)
        r = f(t, x, body)
        r isa NamedTuple || (r = (;))
        get(r, :ok, true) === false && return merge(r, (review = rv_page(t, x.id),))
        return merge(r, (ok = true, review = rv_page(t, x.id)))
    catch e
        e isa RvRefuse && return (ok = false, reason = e.reason)
        return (ok = false, reason = "The review could not be saved: " * sprint(showerror, e))
    end
end
rv_need(x, want) = x.next == want || throw(RvRefuse(rv_out_of_order(x.next)))
function rv_out_of_order(next)
    k = split(next, ':')[1]
    return "Not yet: " * Dict("item" => "the prediction above comes first", "run" => "run the block above first",
        "verdict" => "the verdict above comes first", "whatif" => "the what-if comes first",
        "whatif-run" => "run the what-if first", "whatif-verdict" => "the what-if's verdict comes first",
        "talk" => "talking it over in the AI panel comes first (Done ends it)",
        "comfortable" => "the first question in your own words comes first", "comfortable-again" => "the first question comes first",
        "difficult" => "the second question in your own words comes first", "difficult-again" => "the second question comes first",
        "six" => "the six questions come first", "reveal" => "show the six's answers first",
        "revised" => "the read-back comes first", "change" => "the last question comes first",
        "submit" => "everything is answered: Submit is next", "done" => "the review is submitted")[k] * "."
end
rv_text(body, k) = rv_oneline(String(something(get(body, k, ""), "")))
rv_index(body) = something(tryparse(Int, string(get(body, :item, ""))), 0)

# A prediction, with the check the student names from the nine: the item's heading, then its lines.
route!("/api/review/predict", rv_step((t, x, body) -> begin
    k = rv_index(body)
    rv_need(x, "item:$k")
    it = x.b.items[k]
    check = String(get(body, :check, ""))
    check in rv_checks() || throw(RvRefuse("Name the check from the nine first."))
    text = rv_text(body, :text)
    isempty(text) && throw(RvRefuse("Write the prediction first: what to expect, before the block runs."))
    add = (isempty(rv_last_run(x.text)) ? rv_run_header(x.b, x.L, x.text) : "") *
          "\n## $(it.label)\n" * (isempty(it.block) ? "" : "- block: $(it.block)\n") *
          "- opener: $(rv_oneline(it.ask))\n- check: $check\n- predicted: $text\n"
    rv_append!(x.path, add)
    (saved = true,)
end))

# Run: only once the prediction is on disk. The first run's result is the item's actual; a block
# with no code (a lecture without a script) shows the lecture's own result from the brief.
route!("/api/review/run", rv_step((t, x, body) -> begin
    k = rv_index(body)
    (1 <= k <= length(x.b.items) && x.s !== nothing && x.s.items[k].predicted !== nothing) ||
        throw(RvRefuse("Save the prediction first: Run unlocks once it is saved."))
    it = x.b.items[k]
    if isempty(it.block)
        x.next == "run:$k" && rv_append!(x.path, "- actual: $(rv_oneline(it.result))\n")
        return (result = it.result,)
    end
    bk = rv_block(Lectures.blocks(lecture_root(), x.L), it.block)
    bk === nothing && throw(RvRefuse("The brief names $(it.block), which this lecture does not have."))
    r = rv_run_block(t, x.L, bk)
    get(r, :ok, true) === false && return r
    if get(r, :error, nothing) === nothing && x.next == "run:$k"
        rv_append!(x.path, "- actual: $(rv_actual(r))\n")
    end
    (run = (value = get(r, :value, nothing), error = get(r, :error, nothing), outputs = get(r, :outputs, []),
            out = get(r, :out, ""), envnote = get(r, :envnote, nothing)),)
end))

route!("/api/review/verdict", rv_step((t, x, body) -> begin
    w = lowercase(strip(String(get(body, :word, ""))))
    w in RV_VERDICTS || throw(RvRefuse("A verdict is one word: accept, reject or escalate."))
    k = string(get(body, :item, ""))
    k == "whatif" ? rv_need(x, "whatif-verdict") : rv_need(x, "verdict:$k")
    rv_append!(x.path, "- verdict: $w\n")
    (saved = true,)
end))

# The what-if: the input line as the student changes it, and which values they expect to move.
route!("/api/review/whatif", rv_step((t, x, body) -> begin
    rv_need(x, "whatif")
    w = x.b.whatif
    bk = rv_block(Lectures.blocks(lecture_root(), x.L), w.block)
    (bk === nothing || rv_find_line(bk.code, w.change) === nothing) && throw(RvRefuse("This brief's what-if cannot be run: its change: line is not in $(w.block)."))
    old = split(bk.code, '\n')[rv_find_line(bk.code, w.change)]
    line = String(strip(String(get(body, :line, ""))))
    rv_codeline(line) == rv_codeline(old) && throw(RvRefuse("Change the input first: the line is as the lecture has it."))
    ex = try Meta.parse(line) catch; nothing end
    lhs(e) = Meta.isexpr(e, :(=)) ? e.args[1] : nothing
    (ex === nothing || Meta.isexpr(ex, :incomplete) || Meta.isexpr(ex, :error) || lhs(ex) === nothing || lhs(ex) != lhs(Meta.parse(String(old)))) &&
        throw(RvRefuse("Keep it an input: the same name, given another value (for example `" * rv_codeline(old) * "` with another number)."))
    text = rv_text(body, :text)
    isempty(text) && throw(RvRefuse("Write which values will move, and which way, before running it."))
    rv_append!(x.path, "\n## $(w.label)\n- block: $(w.block)\n- opener: $(rv_oneline(w.ask))\n- check: Nudge\n" *
                       "- changed: `$(rv_codeline(old))` to `$(rv_codeline(line))`\n- predicted: $text\n")
    (saved = true,)
end))

route!("/api/review/whatif-run", rv_step((t, x, body) -> begin
    (x.next == "whatif-run" || x.next == "whatif-verdict") || throw(RvRefuse(rv_out_of_order(x.next)))
    w = x.b.whatif
    bk = rv_block(Lectures.blocks(lecture_root(), x.L), w.block)
    ch = x.s.whatif.changed
    m = match(r"^`(.*)` to `(.*)`$", something(ch, ""))
    (bk === nothing || m === nothing) && throw(RvRefuse("The what-if's change could not be read back from the file."))
    pick(r) = (value = get(r, :value, nothing), error = get(r, :error, nothing), outputs = get(r, :outputs, []), out = get(r, :out, ""))
    r0 = rv_run_block(t, x.L, bk)                       # as the lecture has it
    get(r0, :ok, true) === false && return r0
    get(r0, :error, nothing) === nothing || return (before = pick(r0), after = nothing, moved = [], same = [])
    code = rv_block_code(t, x.L, bk)
    ls = split(code, '\n')
    i = findlast(l -> rv_codeline(l) == rv_codeline(m[1]), ls)
    i === nothing && throw(RvRefuse("The changed line is no longer in $(w.block)."))
    ls[i] = m[2]
    s = rv_session(t, x.L)
    r1 = rv_eval(s, join(ls, "\n"))                     # with the change
    rv_eval(s, code)                                    # the lecture's values back, for anything run later
    moved, same = rv_moved(r0, r1)
    err = get(r1, :error, nothing)
    if x.next == "whatif-run"
        rv_append!(x.path, "- actual: " * (err === nothing ? rv_moved_text(moved, same, r0, r1) :
                                            "the run stopped: " * rv_oneline(string(get(err, :simple, "an error")))) * "\n")
    end
    (before = pick(r0), after = pick(r1), moved = moved, same = same)
end))

# ---------- the talk: the AI panel's step between the what-if and item 2 ----------
# The plant (review_plant, below) is kept beside the review's own Julia session, outside the work
# repository, until the record or Done writes it into the file: one per run, with the true value.
rv_plant_file(root, L) = joinpath(root, "lectures", "." * L.stem * ".review-plant.json")
function rv_run_key(text)
    header, _ = rv_sections(rv_last_run(text))
    return "$(length(rv_runs(text)[2]))|$(something(rv_field(header, "started"), ""))"
end
function rv_plant_get(root, L, text)
    f = rv_plant_file(root, L)
    (isempty(text) || !isfile(f)) && return nothing
    p = try JSON3.read(read(f, String)) catch; nothing end
    (p === nothing || String(get(p, :run, "")) != rv_run_key(text)) && return nothing
    return p
end
rv_short_label(label) = String(strip(split(label, " — ")[1]))

# The plant's section, written with the record (caught as the record says) or with Done.
function rv_plant_section(p, caught)
    p === nothing && return ""
    return "\n$(RV["heading.plant"]) ($(rv_short_label(String(p.example))))\n- example: $(p.example)\n" *
           "- planted: `$(p.value)` shown as `$(p.planted)` (line $(p.line) of the run as printed)\n" *
           "- caught: " * (caught === true ? "yes" : caught === false ? "no" : String(caught)) * "\n"
end

# The panel's talk at this review (Panel.jl: panel_talk, panel_turns): the assistant's messages and
# the student's, in order. Empty where the panel core is absent or the panel was not opened here.
# A talk that ran on into a second run with no panel_end between keeps only what came after the
# last run's record.
function rv_panel_talk(id)
    es = try panel_talk("review", String(id)) catch; Dict{String,Any}[] end
    k = findlast(e -> get(e, "kind", "") == "record" && string(get(something(get(e, "data", nothing), Dict()), "review", "")) == String(id), es)
    return k === nothing ? es : es[k+1:end]
end
rv_panel_count(id) = count(e -> get(e, "kind", "") == "say" && get(e, "who", "") == "assistant", rv_panel_talk(id))

# What a talk ended with Done said, as 754's pairs: each of the assistant's messages (`- asked:`)
# with the student's entries until the next one (`- said:`, joined, or "(not given)"); entries the
# student typed before the assistant's first message are the student's own questions.
function rv_done_lines(es)
    io = IOBuffer()
    q = nothing; said = String[]; own = String[]; n = 0
    emit() = (q === nothing || print(io, "- asked: ", q, "\n- said: ", isempty(said) ? "(not given)" : join(said, " / "), "\n"))
    for e in es
        who, kind, txt = get(e, "who", ""), get(e, "kind", ""), rv_oneline(string(get(e, "text", "")))
        isempty(txt) && continue
        if who == "assistant" && kind == "say"
            emit(); q = txt; said = String[]; n += 1
        elseif who == "student" && kind == "text"
            q === nothing ? push!(own, txt) : push!(said, txt)
        end
    end
    emit()
    for s in own
        print(io, "- student asked: ", s, "\n- answered: (not recorded: the talk ended with Done)\n")
    end
    n > 0 && print(io, "- turns: ", n, "\n")
    return String(take!(io))
end

# Done: the student ends the talk before the assistant's record. Item 2 opens; the link closes for
# the review. What the panel's talk said is kept (754's pairs, unchecked by the assistant), and a
# plant already shown is written, its catch not recorded.
route!("/api/review/talk-done", rv_step((t, x, body) -> begin
    rv_need(x, "talk")
    rv_append!(x.path, "\n$(RV["heading.along"])\n" * rv_done_lines(rv_panel_talk(x.id)) *
                       "- talk: ended with Done, before the assistant's record\n" *
                       rv_plant_section(rv_plant_get(t.root, x.L, x.text), "not recorded (the talk ended with Done)"))
    (saved = true,)
end))

# Items 2 and 3, in the student's own words; a nothing-answer is asked once more, in 754's words.
for (which, h, p) in (("comfortable", "heading.comfortable", "prompt.item2"), ("difficult", "heading.difficult", "prompt.item3"))
    route!("/api/review/" * which, rv_step((t, x, body) -> begin
        text = rv_text(body, :text)
        isempty(text) && (text = RV["noanswer"])
        if x.next == which
            rv_append!(x.path, "\n$(RV[h])\n- asked: $(RV[p])\n- said: $text\n")
        elseif x.next == which * "-again"
            rv_append!(x.path, "- asked again: $(RV["prompt.reask"]) $(RV[p])\n- said again: $text\n")
        else
            throw(RvRefuse(rv_out_of_order(x.next)))
        end
        (saved = true,)
    end))
end

# ---------- the six's timing: the instructor's (c2), 12/07; detection only, never prevention ----------
# The page reports when the six are first drawn on a visible page and each pick as it is made; the
# server stamps each with rv_now() (the clock rule of `- started:`), and stamps the six's save and
# the reveal itself. All of it is kept beside the review's Julia session, keyed to the run as the
# plant is, until Submit writes it into the run's activity-log line. None of it goes into
# work/reviews/<stem>.md (754's sections and hashes stay as they are), none of it is shown to the
# student, and a timing write that fails never stops a step. staff/review_timing.jl reads it.
rv_timing_file(root, L) = joinpath(root, "lectures", "." * L.stem * ".review-timing.json")
const RV_TIMING_LOCK = ReentrantLock()
rv_plain(x::JSON3.Object) = Dict{String,Any}(String(k) => rv_plain(v) for (k, v) in x)
rv_plain(x::JSON3.Array) = Any[rv_plain(v) for v in x]
rv_plain(x) = x
function rv_timing_get(root, L, text)
    f = rv_timing_file(root, L)
    (isempty(text) || !isfile(f)) && return Dict{String,Any}()
    p = try rv_plain(JSON3.read(read(f, String))) catch; nothing end
    (p isa Dict && string(get(p, "run", "")) == rv_run_key(text)) || return Dict{String,Any}()
    return p
end
function rv_timing!(f, root, L, text)
    lock(RV_TIMING_LOCK) do
        p = rv_timing_get(root, L, text)
        p["run"] = rv_run_key(text)
        f(p)
        path = rv_timing_file(root, L)
        mkpath(dirname(path))
        write(path, JSON3.write(p))
        return p
    end
end
rv_timing_try!(f, root, L, text) = try rv_timing!(f, root, L, text) catch e; println("Review timing: ", sprint(showerror, e)) end
# The page's two reports, taken only while the six are the step (so never after they are saved).
function rv_timing_step(f, t, body)
    body === nothing && return (ok = false, reason = "Nothing was sent.")
    try
        x = rv_ctx(t, body)
        x isa RvRefuse && return (ok = false, reason = x.reason)
        x.next == "six" || return (ok = false, reason = rv_out_of_order(x.next))
        rv_timing!(p -> f(x, p), t.root, x.L, x.text)
        return (ok = true,)
    catch e
        e isa RvRefuse && return (ok = false, reason = e.reason)
        return (ok = false, reason = "Not recorded: " * sprint(showerror, e))
    end
end
# The six drawn on a visible page: the first report stands.
route!("/api/review/six-seen", (t, req, body) -> rv_timing_step(t, body) do x, p
    haskey(p, "six_shown") || (p["six_shown"] = rv_now())
end)
# A pick: its first time, its last, how often the letter changed, and whether it came while the
# page had reported the six on screen and was visible itself.
route!("/api/review/six-pick", (t, req, body) -> rv_timing_step(t, body) do x, p
    qid = string(get(body, :q, ""))
    k = findfirst(q -> q.id == qid, x.b.questions)
    k === nothing && throw(RvRefuse("No question $qid."))
    letter = uppercase(strip(string(get(body, :letter, ""))))
    any(o -> string(o[1]) == letter, x.b.questions[k].options) || throw(RvRefuse("$qid has no option $letter."))
    now_ = rv_now()
    on = haskey(p, "six_shown") && get(body, :visible, false) === true
    picks = get!(p, "picks", Dict{String,Any}())
    e = get(picks, qid, nothing)
    if e === nothing
        picks[qid] = Dict{String,Any}("first" => now_, "last" => now_, "letter" => letter, "changes" => 0, "on_screen" => on)
    else
        e["changes"] = get(e, "changes", 0) + (get(e, "letter", "") == letter ? 0 : 1)
        e["last"] = now_; e["letter"] = letter; e["on_screen"] = on
    end
end)
# Per question, for the log line: first answered, last changed, the changes, and whether the
# answer saved is the page's last pick for it, made while the six were on screen.
function rv_six_timing(questions, answers, tm)
    picks = get(tm, "picks", Dict{String,Any}())
    return [begin
        e = get(picks, q.id, nothing)
        (question = q.id, first_answered = e === nothing ? nothing : get(e, "first", nothing),
         last_changed = e === nothing ? nothing : get(e, "last", nothing), changes = e === nothing ? 0 : get(e, "changes", 0),
         on_screen = e !== nothing && get(e, "on_screen", false) === true && answers !== nothing && get(e, "letter", "") == get(answers, q.id, ""))
    end for q in questions]
end

# The six: all of them at once, one letter each; nothing about the answers comes back.
route!("/api/review/six", rv_step((t, x, body) -> begin
    rv_need(x, "six")
    a = get(body, :answers, nothing)
    a === nothing && throw(RvRefuse("Answer all six first."))
    lines = String[]
    for q in x.b.questions
        v = uppercase(strip(string(get(a, Symbol(q.id), ""))))
        (length(v) == 1 && any(o -> string(o[1]) == v, q.options)) || throw(RvRefuse("Answer all six first: $(q.id) has no answer."))
        push!(lines, "- $(q.id): $v")
    end
    rv_append!(x.path, "\n$(RV["heading.six"])\n" * join(lines, "\n") * "\n")
    rv_timing_try!(p -> (p["six_saved"] = rv_now()), t.root, x.L, x.text)
    (saved = true,)
end))

# The reveal, as 754's review_gate.jl writes it: the answers shown, stamped with the brief's, the
# six's and the read-back's hashes, then the two answers that stand, copied byte for byte.
route!("/api/review/reveal", rv_step((t, x, body) -> begin
    rv_need(x, "reveal")
    b = x.b
    keys = Dict(q.id => rv_key(b, q) for q in b.questions)
    bad = [q.id for q in b.questions if keys[q.id] === nothing]
    isempty(bad) || throw(RvRefuse("The answers cannot be shown today: the brief's key for " * join(bad, ", ") * " does not read. Staff will fix the brief."))
    add = ""
    if !b.has_six
        add *= "\n$(RV["heading.six"])\n$(RV["none.line"])\n"
    end
    text = x.text * add
    _, secs = rv_sections(rv_last_run(text))
    sixsec = rv_sec(secs, RV["heading.six"])
    c = rv_sec(secs, RV["heading.comfortable"]); d = rv_sec(secs, RV["heading.difficult"])
    body_ = b.has_six ? join(["- $(q.id): you $(something(rv_field(sixsec, lowercase(q.id)), RV["noanswer"])); answer $(keys[q.id]), \"" *
                             q.options[findfirst(o -> o[1] == keys[q.id], q.options)][2] * "\"" *
                             (isempty(get(b.cite, q.id, "")) ? "" : ", " * replace(b.cite[q.id], r"\s*\(L\d+(-L?\d+)?\)" => ""))
                             for q in b.questions], "\n") : RV["none.line"]
    shown_at = rv_now()
    add *= "\n$(RV["heading.shown"])\n- written by: ISE 453 course dashboard $(shown_at)\n- brief sha: $(rv_short(b.text))\n" *
           "- answers sha: $(rv_short(rv_nonblank(sixsec)))\n- read back sha: $(rv_readback_sha(c, d))\n" * body_ *
           "\n\n$(RV["heading.revised"])\n- read back comfortable: $(rv_standing(c))\n- read back difficult: $(rv_standing(d))\n"
    rv_append!(x.path, add)
    rv_timing_try!(p -> (p["revealed"] = shown_at), t.root, x.L, x.text)
    (saved = true,)
end))

route!("/api/review/revised", rv_step((t, x, body) -> begin
    rv_need(x, "revised")
    text = rv_text(body, :text)
    isempty(text) && (text = RV["noanswer"])
    rv_append!(x.path, "- asked: $(RV["prompt.item5"])\n- said: $text\n")
    (saved = true,)
end))

route!("/api/review/change", rv_step((t, x, body) -> begin
    rv_need(x, "change")
    text = rv_text(body, :text)
    (isempty(text) || rv_norm(text) in ("nothing", "none", "no")) && (text = "nothing")
    rv_append!(x.path, "\n$(RV["heading.change"])\n- $text\n")
    (saved = true,)
end))

# 754's course-log block, written by the dashboard: the fields the next class is planned from;
# then the six's timing (rv_timing_get's, for this run), which 754's fields leave as they are.
function rv_log_record(x; timing = Dict{String,Any}(), wants_covered = String[])
    s = x.s
    std(i) = i.again === nothing ? [i.said] : [i.said, i.again]
    stand(i) = something(i.again, i.said)
    ex = [(example = strip(split(it.label, " — ")[1]), check = s.items[k].check, first_cut_correct = nothing, verdict = s.items[k].verdict)
          for (k, it) in enumerate(x.b.items)]
    x.b.whatif === nothing || push!(ex, (example = strip(x.b.whatif.label), check = "Nudge", first_cut_correct = nothing, verdict = s.whatif.verdict))
    # The talk's fields, from the sections its record wrote (null when the talk ended with Done
    # before a record, or for what the record did not reach)
    tk = s.talk
    big = tk.big_idea
    return (activity = "review", lecture_id = x.id, started = something(s.started, ""), ended = rv_now(), turns = tk.turns,
            questions = vcat(tk.questions, s.after.questions), most_comfortable = std(s.comfortable), most_difficult = std(s.difficult),
            not_understood = rv_nothing(stand(s.difficult)) ? String[] : [stand(s.difficult)], wants_covered = wants_covered,
            mc_answers = s.answers === nothing ? String[] : [s.answers[q.id] for q in x.b.questions],
            readback_reply = [something(s.revised, "")], review_feedback = s.change in ("nothing", "", nothing) ? String[] : [s.change],
            examples_verified = ex, big_idea_reached = big === nothing ? nothing : big.reached,
            big_idea_provenance = big === nothing ? nothing : big.provenance,
            planted_error_caught = tk.plant === nothing ? nothing : tk.plant.caught,
            planted_error_example = tk.plant === nothing || tk.plant.example === nothing ? nothing : rv_short_label(String(tk.plant.example)), notes = tk.notes, tool = RV_FORM,
            six_shown = get(timing, "six_shown", nothing), six_saved = get(timing, "six_saved", nothing),
            six_revealed = get(timing, "revealed", nothing),
            six_timing = x.b.has_six ? rv_six_timing(x.b.questions, s.answers, timing) : [])
end

# Scenario mode only: the run's stand-in for GitHub, a bare repository beside the run's course
# folder, so Submit goes through Git.submit to a remote as it will in the course.
function rv_scenario_remote!(t, w)
    (isempty(SCENARIOS) || Git.is_repo(w)) && return
    bare = joinpath(dirname(t.root), "github-work.git")
    isdir(bare) || Git.run_git(dirname(t.root), "init", "--quiet", "--bare", "-b", "main", bare)
    mkpath(w)
    Git.run_git(w, "init", "--quiet", "-b", "main")
    Git.run_git(w, "remote", "add", "origin", bare)
    for (k, v) in (("user.name", "ISE 453 student (use-case script)"), ("user.email", "student@example.invalid"),
                   ("core.autocrlf", "false"), ("commit.gpgsign", "false"))
        Git.run_git(w, "config", k, v)
    end
end

route!("/api/review/submit", rv_step((t, x, body) -> begin
    if x.next != "submit"
        throw(RvRefuse("Not everything is answered yet: " * rv_out_of_order(x.next)))
    end
    w = rv_work(t)
    rv_scenario_remote!(t, w)
    # one line per run sent, so a Submit tried again after a failed push adds none; the line goes
    # through the course log (CourseLog.jl), which checks 754's required fields. The first of the
    # two closing questions is the box at Submit; the second is item 3 (not_understood).
    wants = courselog_list(get(get(something(body, (;)), :closing, (;)), :wants_covered, nothing))
    rv_logged(t, x.id) < length(rv_runs(x.text)[2]) &&
        course_log!(w, rv_log_record(x; timing = rv_timing_get(t.root, x.L, x.text), wants_covered = wants))
    sent = vcat([rv_rel(x.L)], courselog_paths(w), courselog_profile(w))     # the profile (Profile.jl) goes with the log
    g = Git.submit(w, sent; message = "review $(x.id)")
    git_log("Submit review $(x.id): $(join(sent, ", "))", g.git)     # the work pages' git.log
    (git = (ok = g.ok, kind = string(g.kind), error = g.error, note = g.note, committed = g.committed, pushed = g.pushed, commit = g.commit),)
end))

# Send again: the run is submitted but did not reach GitHub (offline, the sign-in).
route!("/api/review/send", (t, req, body) -> begin
    id = String(get(something(body, (;)), :id, ""))
    root, L = rv_lookup(id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    path = rv_file(t, L)
    (isfile(path) && rv_submitted(t, L, read(path, String))) || return (ok = false, reason = "Nothing submitted to send.")
    sent = vcat([rv_rel(L)], courselog_paths(rv_work(t)), courselog_profile(rv_work(t)))
    g = Git.submit(rv_work(t), sent; message = "review $id")
    git_log("Send again review $id: $(join(sent, ", "))", g.git)
    return (ok = true, git = (ok = g.ok, kind = string(g.kind), error = g.error, note = g.note, committed = g.committed, pushed = g.pushed),
            review = rv_page(t, id))
end)

# A second run on the same lecture, while the review is open: appended, never a fresh file.
route!("/api/review/again", (t, req, body) -> begin
    id = String(get(something(body, (;)), :id, ""))
    root, L = rv_lookup(id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    c = rv_course(); m = rv_meeting(c, id)
    (m !== nothing && rv_status(c, m).status == "open") || return (ok = false, reason = "The review is not open.")
    bp = rv_brief_path(L)
    isempty(bp) && return (ok = false, reason = "No brief.")
    path = rv_file(t, L)
    text = isfile(path) ? read(path, String) : ""
    rv_submitted(t, L, text) || return (ok = false, reason = "This run is not submitted yet.")
    rv_append!(path, rv_run_header(rv_parse_brief(L.stem, bp, read(bp, String)), L, text))
    return (ok = true, review = rv_page(t, id))
end)

route!("/api/review", (t, req, body) -> rv_page(t, String(get(something(body, (;)), :id, ""))))

# Scenario mode only: what the six's timing holds for the run on the page, and the lecture's
# review lines in the activity log, so W12 checks the recorded fields from the page.
isempty(SCENARIOS) || route!("/api/review/scenario-timing", (t, req, body) -> begin
    id = String(get(something(body, (;)), :id, ""))
    root, L = rv_lookup(id)
    L === nothing && return (ok = false, reason = "No lecture $id.")
    path = rv_file(t, L)
    text = isfile(path) ? read(path, String) : ""
    return (ok = true, timing = rv_timing_get(t.root, L, text),
            log = [x for x in rv_log_lines(t) if get(x, :activity, "") == "review" && string(get(x, :lecture_id, "")) == id])
end)

# For the course state: each meeting's review, so the bar and To do know what is open and sent.
function rv_course_field(t)
    c = rv_course()
    c === nothing && return Dict{String,Any}()
    root = lecture_root()
    reg = isempty(root) ? nothing : Lectures.registry(root)
    logs = rv_log_lines(t)
    out = Dict{String,Any}()
    for m in c.meetings
        L0 = get(m, :lecture, nothing)
        (L0 === nothing || get(m, :review, nothing) === nothing) && continue
        id = String(L0.id)
        L = reg === nothing ? nothing : (i = findfirst(l -> l.id == id, reg.lectures); i === nothing ? nothing : reg.lectures[i])
        st = rv_status(c, m)
        if L === nothing
            out[id] = (status = st.status, brief = false, started = false, submitted = false)
            continue
        end
        f = rv_file(t, L)
        runs = isfile(f) ? length(rv_runs(read(f, String))[2]) : 0
        n = count(x -> get(x, :activity, "") == "review" && string(get(x, :lecture_id, "")) == id, logs)
        out[id] = (status = st.status, brief = !isempty(rv_brief_path(L)), started = runs > 0, submitted = runs > 0 && n >= runs)
    end
    return out
end
course_field!(:reviews, rv_course_field)

# For the link (Claude in the review's panel, W12): the review's state at reach 3, gated as 754's
# skill was: a block's result only once its prediction is saved, the six's key never, and their
# shown lines only once the student's six are on disk (they are the file's own lines).
function review_state(t, id)
    p = rv_page(t, id)
    get(p, :ok, false) || return p
    return (id = p.id, title = p.title, status = p.status, due = p.due, file = p.file, submitted = p.submitted,
            items = p.items, whatif = p.whatif, six = p.six, state = p.state, text = p.text)
end

# ---------- the talk's tools, through the link (reach 3, the review's place only) ----------
# The review at the link's place, read as the page reads it (its lecture, brief, file and state),
# or the answer that says why there is none. The work folder comes from the link's root as the
# page's routes find it from theirs (rv_work_of), so the two halves read one file.
function rv_link_review(ctx::Link.Ctx, tool)
    get(ctx.place, "kind", "") == "review" ||
        return Link.failure(tool, ctx, "No review is open in the dashboard: the student opens it from the class day or To do.")
    id = String(get(ctx.place, "id", ""))
    root, L = rv_lookup(id)
    L === nothing && return Link.failure(tool, ctx, "No lecture $id in the course.")
    c = rv_course()
    m = rv_meeting(c, id)
    m === nothing && return Link.failure(tool, ctx, "Lecture $id has no review.")
    st = rv_status(c, m).status
    st == "closed" && return Link.closed_answer(tool, ctx)
    st == "before" && return Link.failure(tool, ctx, "The review of lecture $id is not open yet.")
    bp = rv_brief_path(L)
    isempty(bp) && return Link.failure(tool, ctx, "Lecture $id's review has no brief, so it has no talk.")
    b = rv_parse_brief(L.stem, bp, read(bp, String))
    t = (root = ctx.root,)
    path = rv_file(t, L)
    text = isfile(path) ? read(path, String) : ""
    s = isempty(text) ? nothing : rv_state(b, text)
    sub = !isempty(text) && rv_submitted(t, L, text)
    return (id = id, L = L, b = b, path = path, text = text, s = s, next = s === nothing ? "item:1" : sub ? "done" : s.next,
            title = String(get(ctx.place, "title", "Review $(L.id) $(L.short)")))
end
# The talk's tools answer only while the talk is the student's step. From its end (the record, or
# Done) to the end of the run, every one answers "closed": 754's rule that items 2 to 5 measure
# the student, with no assistant in the window.
function rv_talk_gate(tool, ctx, x)
    x.next == "talk" && return nothing
    (x.s !== nothing && x.s.talk_over) && return Link.closed_answer(tool, ctx)
    return Link.failure(tool, ctx, "Not yet: the talk opens once the student has saved the what-if's verdict on the review page. " *
                                   "Wait in the panel, and say nothing about the review's examples until then.")
end
# For review_state (LinkUI.jl) and the panel's guidance: the review at this place is past its talk,
# or past its due time.
# `talk = true` asks for the talk's tools (review_state among them), which stay closed through the
# after-phase; the panel and the page's link ask without it, and the after-phase is open to them.
function rv_link_closed(ctx::Link.Ctx; talk::Bool = false)
    x = try rv_link_review(ctx, "review_state") catch; nothing end
    x isa AbstractDict && return get(x, "status", "") == "closed"
    return x isa NamedTuple && x.s !== nothing && x.s.talk_over && (talk || x.next != "submit")
end

# The brief as the talk reads it: all but its six questions and their key (and the staff's notes at
# its top, a block quote), 754's line references (L###) dropped.
function rv_teaching(text)
    out = String[]
    skip = false
    for l in rv_lines(text)
        s = strip(l)
        (startswith(s, "## ") || startswith(s, "### ")) && (skip = s in ("### Six questions", "### Six-question key"))
        (skip || startswith(s, ">")) && continue
        push!(out, replace(l, r"\s*\(L\d+(?:\s*[-,–]\s*L?\d+)*\)" => ""))
    end
    return String(strip(join(out, "\n")))
end
# The big idea: the bold sentence of "What the lecture is for".
function rv_big_idea(text)
    ls = rv_lines(text)
    i = findfirst(l -> strip(l) == "## What the lecture is for", ls)
    i === nothing && return ""
    j = findnext(l -> startswith(strip(l), "#"), ls, i + 1)
    m = match(r"\*\*(.+?)\*\*"s, join(ls[i+1:(j === nothing ? end : j - 1)], " "))
    return m === nothing ? "" : rv_collapse(m[1])
end

function lt_review_brief(ctx::Link.Ctx, args)
    x = rv_link_review(ctx, "review_brief")
    x isa AbstractDict && return x
    g = rv_talk_gate("review_brief", ctx, x)
    g === nothing || return g
    a = Link.base_answer("review_brief", ctx)
    a["review"] = x.title
    a["big_idea"] = rv_big_idea(x.b.text)
    a["examples"] = [it.label for it in x.b.items]
    a["whatif"] = x.b.whatif === nothing ? nothing : x.b.whatif.label
    a["note"] = "The brief's figures are the lecture's: never recompute them or improve on them. Its six questions and their key are withheld; they are not the talk's."
    a["parts"] = Any[["The big idea (the bold sentence of What the lecture is for)", isempty(a["big_idea"]) ? "(the brief names none)" : a["big_idea"]],
                     ["The review's examples, each heading as the file has it (review_plant takes one of these)", join(a["examples"], "\n")],
                     ["The brief (its six questions and their key withheld)", Link.capped(rv_teaching(x.b.text))]]
    return a
end

# ---------- review_profile: one thing from the student's profile, only if the lecture needs it (754's Step 1b) ----------
# The brief's `builds on:` line (line 6 or so of a brief that has one), with the lines it continues on:
# the lectures this one depends on, and the concept in each.
function rv_builds_on(text)
    ls = rv_lines(text)
    i = findfirst(l -> occursin(r"^\*\*builds on:\*\*"i, strip(l)), ls)
    i === nothing && return ""
    j = findnext(l -> isempty(strip(l)) || startswith(strip(l), "#"), ls, i + 1)
    return String(strip(replace(join(ls[i:(j === nothing ? end : j - 1)], " "), r"^\s*\*\*builds on:\*\*\s*"i => "")))
end

function lt_review_profile(ctx::Link.Ctx, args)
    x = rv_link_review(ctx, "review_profile")
    x isa AbstractDict && return x
    g = rv_talk_gate("review_profile", ctx, x)
    g === nothing || return g
    a = Link.base_answer("review_profile", ctx)
    a["review"] = x.title
    bo = rv_builds_on(x.b.text)
    items = profile_open_items(rv_work_of(ctx.root))
    ids = unique(String[m.match for m in eachmatch(r"\b\d+\.\d+\b", bo)])
    # 754's rule: match on the lecture id, and only on the lecture id; several, the most recent.
    hit = [i for i in items if i.lecture in ids]
    sort!(hit; by = i -> i.day, rev = true)
    a["builds_on"] = isempty(bo) ? nothing : bo
    a["still_open"] = [Dict{String,Any}("lecture" => i.lecture, "day" => i.day, "text" => i.text) for i in items]
    a["offer"] = isempty(hit) ? nothing : Dict{String,Any}("lecture" => hit[1].lecture, "day" => hit[1].day, "text" => hit[1].text)
    if isempty(hit)
        a["note"] = "Nothing in the profile's `Still open, in your words` came from a lecture the brief's `builds on:` line names " *
                    "(or the profile, that section, or the line, is not there). Say nothing about the profile, and do not mention that it " *
                    "was looked at: go straight to the first message."
        a["parts"] = Any[["The brief's `builds on:` line", isempty(bo) ? "(the brief has none)" : bo]]
    else
        a["note"] = "One entry matches a lecture the brief's `builds on:` line names: `offer`, the most recent. Offer it once, in one sentence, " *
                    "as the opening sentence of the first message, quoting the student's sentence verbatim, and let the student decline."
        a["parts"] = Any[["The brief's `builds on:` line", bo],
                         ["The student's sentence to offer (verbatim), from lecture $(hit[1].lecture), $(hit[1].day)", hit[1].text]]
    end
    return a
end

# ---------- review_plant: the worked version with exactly one error ----------
# A value of the run's lines, at its own boundaries: never part of a longer number or name.
rv_vch(c) = isletter(c) || isdigit(c) || c == '_' || c == '.'
function rv_value_hits(lines, v)
    hits = Tuple{Int,UnitRange{Int}}[]
    isempty(v) && return hits
    for (k, l) in enumerate(lines)
        i = 1
        while i <= lastindex(l) && (r = findnext(v, l, i)) !== nothing
            a, b = first(r), last(r)
            pre = a > 1 ? l[prevind(l, a)] : ' '
            post = b < lastindex(l) ? l[nextind(l, b)] : ' '
            (rv_vch(first(v)) && rv_vch(pre)) || (rv_vch(last(v)) && rv_vch(post)) || push!(hits, (k, r))
            i = nextind(l, a)
        end
    end
    return hits
end
rv_toint(v) = v isa Integer ? Int(v) : v isa AbstractFloat && isinteger(v) ? Int(v) : tryparse(Int, strip(string(something(v, ""))))
# The example a tool call names: "Example 1(b)", its whole heading, or its number in the review (1, 2).
function rv_pick(b::RvBrief, e)
    k = rv_toint(e)
    k !== nothing && return 1 <= k <= length(b.items) ? k : nothing
    s = lowercase(rv_collapse(string(something(e, ""))))
    isempty(s) && return nothing
    return findfirst(it -> lowercase(it.label) == s || lowercase(rv_short_label(it.label)) == s, b.items)
end
rv_fenced(lines) = "```\n" * join(lines, "\n") * "\n```"

function lt_review_plant(ctx::Link.Ctx, args)
    x = rv_link_review(ctx, "review_plant")
    x isa AbstractDict && return x
    g = rv_talk_gate("review_plant", ctx, x)
    g === nothing || return g
    fail(msg) = Link.failure("review_plant", ctx, msg)
    old = rv_plant_get(ctx.root, x.L, x.text)
    if old !== nothing
        a = Link.base_answer("review_plant", ctx)
        a["review"] = x.title
        a["example"] = String(old.example)
        a["note"] = "One worked version per review, and it is made already: $(old.example), `$(old.value)` shown as `$(old.planted)`. " *
                    "Show this one (again, if it was lost), never another."
        a["parts"] = Any[["The worked version, to show exactly as it is", rv_fenced(String.(old.worked))]]
        return a
    end
    k = rv_pick(x.b, get(args, "example", nothing))
    k === nothing && return fail("Name one of the review's examples as `example`: " * join([rv_short_label(it.label) for it in x.b.items], " or ") *
                                 " (the what-if is not one).")
    it = x.b.items[k]
    actual = x.s === nothing ? nothing : x.s.items[k].actual
    actual === nothing && return fail("$(rv_short_label(it.label)) has no result in the review's file.")
    lines = rv_actual_lines(actual)
    shown = Link.numbered(lines, 1, length(lines))
    v = String(strip(string(something(get(args, "value", nothing), ""))))
    pv = String(strip(string(something(get(args, "planted", nothing), ""))))
    isempty(v) && return fail("Give `value`: one value exactly as the student's run printed it. The run printed:\n$shown")
    hits = rv_value_hits(lines, v)
    isempty(hits) && return fail("`$v` is not a value of the student's run of $(rv_short_label(it.label)) (copy it exactly, as printed). The run printed:\n$shown")
    occ = rv_toint(get(args, "occurrence", nothing))
    if length(hits) > 1 && occ === nothing
        return fail("`$v` is printed $(length(hits)) times; give `occurrence`, 1 to $(length(hits)) counted from the top (lines " *
                    join(unique(first.(hits)), ", ") * "). The run printed:\n$shown")
    end
    occ === nothing && (occ = 1)
    1 <= occ <= length(hits) || return fail("`occurrence` is 1 to $(length(hits)) for `$v`.")
    # The wrong value: one value of the same kind, never the true one.
    (isempty(pv) || occursin(r"[\n|;]", pv) || length(pv) > 60) &&
        return fail("Give `planted`: the one wrong value to show in its place, short, on one line, with no | or ;.")
    (startswith(v, '"') && endswith(v, '"') && !(startswith(pv, '"') && endswith(pv, '"'))) && (pv = "\"" * strip(pv, '"') * "\"")
    occursin(r"\d", v) && !occursin(r"\d", pv) && return fail("`$v` is a number, so `planted` is a number too.")
    nv, np = tryparse(Float64, v), tryparse(Float64, pv)
    (pv == v || (nv !== nothing && np !== nothing && nv == np)) && return fail("`planted` is the value the run printed: give a wrong one.")
    line, r = hits[occ]
    worked = copy(lines)
    l = lines[line]
    worked[line] = l[1:prevind(l, first(r))] * pv * l[nextind(l, last(r)):end]
    count(i -> worked[i] != lines[i], eachindex(lines)) == 1 || return fail("The worked version could not be made with exactly one value changed.")
    p = Dict{String,Any}("run" => rv_run_key(x.text), "example" => it.label, "block" => it.block, "value" => v, "planted" => pv,
                         "occurrence" => occ, "line" => line, "true_line" => l, "planted_line" => worked[line], "worked" => worked,
                         "made" => rv_now())
    f = rv_plant_file(ctx.root, x.L)
    mkpath(dirname(f))
    write(f, JSON3.write(p))
    a = Link.base_answer("review_plant", ctx)
    a["review"] = x.title
    a["example"] = it.label
    a["line"] = line
    a["note"] = "The worked version of $(rv_short_label(it.label)): the student's own run of $(it.block), with one value changed " *
                "(`$v` shown as `$pv`, line $line) and nothing else. Show it exactly as it is, introduced in one neutral sentence; " *
                "add no line to it and recompute nothing in it. Do not hint that anything is wrong until the student has looked. " *
                "The run's own value, `$v`, stands."
    a["parts"] = Any[["The worked version, to show exactly as it is", rv_fenced(worked)]]
    return a
end

# ---------- review_record: the talk's record, which ends it ----------
rv_s(x) = x === nothing ? "" : rv_oneline(x isa AbstractString ? x : string(x))
# `counted`: the assistant's messages in the panel's talk at this review (panel_turns), which stand
# for `turns` whenever the panel has any; the record's own `turns` only where it has none.
function rv_record_check(r, p; counted::Integer = 0)
    turns = counted > 0 ? Int(counted) : rv_toint(get(r, "turns", nothing))
    (turns === nothing || turns < 1) && return "`turns` is the number of the assistant's messages in the talk, a whole number, at least 1"
    asked = Tuple{String,String}[]
    questions = Tuple{String,String}[]
    for key in ("asked_along_the_way", "student_questions")
        v = something(get(r, key, nothing), Any[])
        v isa AbstractVector || return "`$key` is a list of objects, each with `question` and `answer`"
        for e in v
            e isa AbstractDict || return "each entry of `$key` is an object with `question` and `answer`"
            q, ans = rv_s(get(e, "question", nothing)), rv_s(get(e, "answer", nothing))
            isempty(q) && return "an entry of `$key` has no question"
            isempty(ans) && (ans = "(not given)")
            m = match(r"^student:\s*(.*)$"i, q)
            if key == "student_questions"
                push!(questions, (q, ans))
            elseif m !== nothing
                push!(questions, (String(m[1]), ans))       # the spike's form: "student: " in the one list
            else
                push!(asked, (q, ans))
            end
        end
    end
    caught = get(r, "planted_error_caught", nothing)
    if p === nothing
        caught === true && return "no worked version was made with review_plant, so `planted_error_caught` is null"
        caught = nothing
    else
        caught isa Bool || return "a worked version was made with review_plant ($(p.example)), so `planted_error_caught` is true " *
                                  "(found on the first look, before any narrowing) or false"
    end
    reached = get(r, "big_idea_reached", nothing)
    reached isa Bool || return "`big_idea_reached` is true or false"
    prov = rv_s(get(r, "big_idea_provenance", nothing))
    prov in ("student_raised", "seeded", "") || return "`big_idea_provenance` is \"student_raised\" or \"seeded\""
    reached && isempty(prov) && return "`big_idea_provenance` is needed when the big idea was reached: \"student_raised\" or \"seeded\""
    return (turns = turns, asked = asked, questions = questions, caught = caught, reached = reached,
            provenance = isempty(prov) ? nothing : prov, bq = rv_s(get(r, "big_idea_question", nothing)),
            ba = rv_s(get(r, "big_idea_answer", nothing)), notes = rv_s(get(r, "notes", nothing)))
end
# The record, as the file keeps it: `## Asked along the way` (754's verbatim pairs, the student's own
# questions, the count), the plant and the big idea, all before item 2.
function rv_record_text(v, p, b)
    io = IOBuffer()
    print(io, "\n", RV["heading.along"], "\n")
    isempty(v.asked) && isempty(v.questions) && print(io, "- nothing\n")
    for (q, a) in v.asked
        print(io, "- asked: ", q, "\n- said: ", a, "\n")
    end
    for (q, a) in v.questions
        print(io, "- student asked: ", q, "\n- answered: ", a, "\n")
    end
    print(io, "- turns: ", v.turns, "\n")
    isempty(v.notes) || print(io, "- notes: ", v.notes, "\n")
    print(io, "- recorded: by the assistant in the AI panel, ", rv_now(), "\n")
    print(io, rv_plant_section(p, v.caught))
    print(io, "\n", RV["heading.bigidea"], "\n- big idea: ", rv_big_idea(b.text), "\n")
    isempty(v.bq) || print(io, "- asked: ", v.bq, "\n- said: ", isempty(v.ba) ? "(not given)" : v.ba, "\n")
    print(io, "- reached: ", v.reached ? "yes" : "no", "\n")
    v.provenance === nothing || print(io, "- provenance: ", v.provenance, "\n")
    return String(take!(io))
end

function lt_review_record(ctx::Link.Ctx, args)
    x = rv_link_review(ctx, "review_record")
    x isa AbstractDict && return x
    g = rv_talk_gate("review_record", ctx, x)
    g === nothing || return g
    r = get(args, "record", nothing)
    r isa AbstractString && (r = try JSON3.read(r, Dict{String,Any}) catch; nothing end)
    r === nothing && get(args, "json", nothing) isa AbstractString && (r = try JSON3.read(args["json"], Dict{String,Any}) catch; nothing end)
    r isa AbstractDict || return Link.failure("review_record", ctx, "The record was not saved: give it as `record`, one JSON object.")
    p = rv_plant_get(ctx.root, x.L, x.text)
    v = rv_record_check(r, p; counted = rv_panel_count(x.id))
    v isa AbstractString && return Link.failure("review_record", ctx, "The record was not saved: $v. Correct it and call review_record again.")
    rv_append!(x.path, rv_record_text(v, p, x.b))
    # The page hears it at once (T453.panel.on("record")); posted as the assistant's, so it is not
    # handed back to the assistant.
    try
        panel_post!("record", "The review's record is saved."; who = "assistant",
                    data = Dict{String,Any}("review" => x.id, "turns" => v.turns, "caught" => v.caught, "big_idea_reached" => v.reached))
    catch e
        println("Review: the record's panel entry: ", sprint(showerror, e))
    end
    a = Link.base_answer("review_record", ctx)
    a["review"] = x.title
    a["message"] = "Recorded in the review's file. The page opens its next questions now, and the dashboard answers \"closed\" " *
                   "for this review from here on: end the talk (panel_end) without another message about the lecture."
    return a
end

const RV_RECORD_SCHEMA = Dict{String,Any}("type" => "object", "description" =>
    "turns (the assistant's messages in the talk), asked_along_the_way and student_questions (lists of {question, answer}, " *
    "verbatim), planted_error_caught (true, false, or null when no worked version was shown), big_idea_reached (true or " *
    "false), big_idea_provenance (\"student_raised\" or \"seeded\"), big_idea_question and big_idea_answer (verbatim, or " *
    "empty), notes (one sentence, or empty)")
Link.register_tool!("review_brief",
    "The review's brief for its talk in the AI panel: the lecture's big idea, the review's examples, and the brief's teaching " *
    "sections (what the lecture is for, per-example checks, misconceptions to anticipate, student questions worth asking); " *
    "never the six questions or their key. Answers only at the review's talk step, at reach 3; \"closed\" once the talk is over.",
    Link.obj(Dict{String,Any}()), lt_review_brief; needs = 3)
Link.register_tool!("review_profile",
    "One thing from the student's profile, for the talk's opening sentence (754's Step 1b): the `Still open, in your words` " *
    "section of work/profile.md (the student's own sentences about what was not understood, each with the lecture it came " *
    "from), the brief's `builds on:` line, and the one entry that matches a lecture that line names, if any. Reads that " *
    "section and no other part of the profile, and never the activity log. Answers only at the review's talk step, at reach 3; " *
    "\"closed\" once the talk is over.",
    Link.obj(Dict{String,Any}()), lt_review_profile; needs = 3)
Link.register_tool!("review_plant",
    "The worked version for the planted-error rehearsal, made by the dashboard from the student's own run of one of the " *
    "review's examples with exactly one value changed: `value` as the run printed it (with `occurrence` when it is printed " *
    "more than once) shown as `planted`, chosen so the result violates the example's own check. Recorded with the true " *
    "value; one per review (a second call returns the first). At the review's talk step only, reach 3.",
    Link.obj(Dict{String,Any}(
        "example" => Dict("type" => "string", "description" => "The example, as \"Example 1(b)\" or its whole heading (not the what-if)."),
        "value" => Dict("type" => "string", "description" => "One value exactly as the student's run printed it."),
        "occurrence" => Dict("type" => "integer", "description" => "Which printing of `value`, counted from the top, when it is printed more than once."),
        "planted" => Dict("type" => "string", "description" => "The wrong value to show in its place.")),
        ["example", "value", "planted"]),
    lt_review_plant; needs = 3)
Link.register_tool!("review_record",
    "Ends the review's talk: the record, validated, then written to the review's file before item 2 (754's `## Asked along " *
    "the way`, the planted-error rehearsal, the big-idea backstop) and kept for the activity log. Call it once, after the " *
    "closing message; the page then opens item 2, and the dashboard answers \"closed\" for the review until it ends.",
    Link.obj(Dict{String,Any}("record" => RV_RECORD_SCHEMA), ["record"]), lt_review_record; needs = 3)

# ---------- the after-phase (step 6b): review_after and review_after_record ----------
# 754 stayed with the student after item 5: offer 1 (go through item 3 using the lecture), offer 2
# (a missed question), a follow-up ("say none"), and `## Answered after the questions`. The panel
# stays closed for items 2 to 5; it reopens once the change question is saved (`next == "submit"`)
# and closes for good at Submit. The talk's own tools stay closed through it. 754's three sentences:
const RV_OFFER1 = "If you want, I can now go through what you said you found most difficult, using the lecture."
const RV_OFFER2 = "If you want, name any of the six you did not get right, and say whether you want to work it again yourself or have me walk you through it step by step."
const RV_FOLLOWUP = "Before we finish: what follow-up question do you have about the lecture? If you have none, say none."

# The after tools answer only in the after-phase: closed after Submit, and "Not yet" before the change
# question is saved (the answer then carries no key letter, no place and no misunderstanding).
function rv_after_gate(tool, ctx, x)
    x.s !== nothing && x.s.talk_over && x.next == "submit" && return nothing
    x.next == "done" && return Link.closed_answer(tool, ctx)
    return Link.failure(tool, ctx, "Not yet: this opens once the student has saved the last question on the review page (what they would change about the review). " *
                                   "Wait in the panel, and say nothing about the six or the lecture's examples until then.")
end

function lt_review_after(ctx::Link.Ctx, args)
    x = rv_link_review(ctx, "review_after")
    x isa AbstractDict && return x
    g = rv_after_gate("review_after", ctx, x)
    g === nothing || return g
    s, b = x.s, x.b
    standing = something(s.difficult.again, s.difficult.said, "")
    nothing_ = rv_nothing(standing)
    six = Any[]
    missed = false
    for q in b.questions
        k = rv_key(b, q)
        mine = get(something(s.answers, Dict{String,String}()), q.id, "(no answer)")
        right = k !== nothing && mine == string(k)
        n = get(b.targets, q.id, nothing)
        row = Dict{String,Any}("question" => q.id, "student" => mine, "key" => k === nothing ? nothing : string(k), "right" => right,
                               "place" => replace(get(b.cite, q.id, ""), r"\s*\(L\d+(-L?\d+)?\)" => ""))
        if !right && k !== nothing
            missed = true
            n !== nothing && haskey(b.misc, n) && (row["misunderstanding"] = b.misc[n])
        end
        push!(six, row)
    end
    offers = String[]
    nothing_ || push!(offers, RV_OFFER1)
    missed && push!(offers, RV_OFFER2)
    a = Link.base_answer("review_after", ctx)
    a["review"] = x.title
    a["most_difficult"] = standing
    a["most_difficult_is_a_nothing_answer"] = nothing_
    a["six"] = six
    a["offers"] = offers
    a["follow_up"] = RV_FOLLOWUP
    a["recorded_so_far"] = length(s.after.entries)
    a["note"] = "The key is no longer secret: the page showed it at the reveal. Say where in page words, never a line number. " *
                (isempty(offers) ? "There is nothing to offer here (item 3 was a nothing-answer and none of the six was missed): go straight to the follow-up." :
                                   "Make only the offers listed, in one turn, in these exact words.")
    a["parts"] = Any[["The six, as the reveal showed them", join(["$(r["question"]): yours $(r["student"]), the key $(something(r["key"], "?")), $(isempty(r["place"]) ? "no place named" : r["place"])" *
                                                                (haskey(r, "misunderstanding") ? " (checks for: $(r["misunderstanding"]))" : "") for r in six], "\n")],
                     ["The brief (its six questions and their key left out; they are above)", Link.capped(rv_teaching(b.text))]]
    return a
end

function rv_after_check(r)
    af = rv_s(get(r, "asked_for", nothing))
    af in ("yes", "follow-up") || return "`asked_for` is \"yes\" (an offer taken up) or \"follow-up\""
    said = rv_s(get(r, "said", nothing))
    isempty(said) && return "`said` is one sentence on what was answered"
    places = rv_s(get(r, "places", nothing))
    af == "yes" && isempty(places) && return "`places` names where in the lecture the answer pointed, in page words (the section, the example or the block)"
    qs = get(r, "questions", nothing)
    qs === nothing && (qs = Any[])
    qs isa AbstractVector || return "`questions` is a list of the student's follow-up questions, verbatim (empty when none)"
    out = String[]
    for q in qs
        q isa AbstractString || return "each of `questions` is a string, the student's own words"
        isempty(rv_s(q)) || push!(out, rv_s(q))
    end
    return (asked_for = af, places = isempty(places) ? "(none)" : places, said = said, questions = out)
end

function lt_review_after_record(ctx::Link.Ctx, args)
    x = rv_link_review(ctx, "review_after_record")
    x isa AbstractDict && return x
    g = rv_after_gate("review_after_record", ctx, x)
    g === nothing || return g
    r = get(args, "record", nothing)
    r isa AbstractString && (r = try JSON3.read(r, Dict{String,Any}) catch; nothing end)
    r isa AbstractDict || return Link.failure("review_after_record", ctx, "The record was not saved: give it as `record`, one JSON object.")
    v = rv_after_check(r)
    v isa AbstractString && return Link.failure("review_after_record", ctx, "The record was not saved: $v. Correct it and call review_after_record again.")
    # the heading once, on the first call; later calls append under it (nothing else is written after it)
    add = (x.s.after.entries |> isempty ? "\n$(RV["heading.after"])\n" : "") *
          "- asked for: $(v.asked_for)\n- places used: $(v.places)\n- said: $(v.said)\n" * join(["- follow-up asked: $q\n" for q in v.questions])
    rv_append!(x.path, add)
    try
        panel_post!("record", "The review's after-the-questions answer is saved."; who = "assistant",
                    data = Dict{String,Any}("review" => x.id, "after" => true))
    catch e
        println("Review: the after record's panel entry: ", sprint(showerror, e))
    end
    a = Link.base_answer("review_after_record", ctx)
    a["review"] = x.title
    a["message"] = "Recorded in the review's file under \"Answered after the questions\". Call it again for each further part; Submit is on the page, and the dashboard answers \"closed\" from Submit on."
    return a
end

Link.register_tool!("review_after",
    "The review's after-the-questions step, once the student has saved the last question on the review page: their standing most-difficult answer, " *
    "each of the six (their letter, the key's, its place in the lecture in page words, and for a missed one the misunderstanding it checks for), the brief's " *
    "teaching sections, and which of 754's offers to make. Answers \"Not yet\" before that, with no key; \"closed\" after Submit. At reach 3, the review's place only.",
    Link.obj(Dict{String,Any}()), lt_review_after; needs = 3)
Link.register_tool!("review_after_record",
    "Records one part of the after-the-questions step in the review's file (754's `## Answered after the questions`: asked for, places used, said), " *
    "validated; the heading is written on the first call and later calls append under it. `questions` are the student's follow-up questions, verbatim, " *
    "kept for the activity log. Answers only in the after-phase, at reach 3.",
    Link.obj(Dict{String,Any}("record" => Dict("type" => "object", "description" =>
        "asked_for (\"yes\" for an offer taken up, \"follow-up\" for the follow-up), places (where in the lecture, in page words), " *
        "said (one sentence on what was answered), questions (the student's follow-up questions verbatim, possibly empty)")), ["record"]),
    lt_review_after_record; needs = 3)

const RV_AFTER_GUIDANCE = raw"""
# The review, after the questions (ISE 453 course dashboard)

This place is one lecture's pre-class review, after the student has answered every question on the
page and the page has shown the six's answers. The page offers this step as optional: the student
may go through the most difficult item or a missed question with you, using the lecture. Submit
is on the page the whole time, and ends this step. Adapted from ISE 754's /review skill (v15).

Call review_after first: it gives the student's most-difficult answer, each of the six with their
letter, the key's letter, its place in the lecture and, for a missed one, the misunderstanding it
checks for, the brief's teaching sections, and which offers to make. The key is no longer secret:
the page showed it. The talk's own tools (review_brief, review_plant, review_record) stay closed.

## What to say

- **Open with the offers, in one turn, in these exact words.** Make only those review_after lists.
  Offer 1 is skipped when the most-difficult answer was a nothing-answer; offer 2 is made only when
  one of the six was missed. If nothing is listed, go straight to the follow-up.
  - Offer 1: "If you want, I can now go through what you said you found most difficult, using the lecture."
  - Offer 2: "If you want, name any of the six you did not get right, and say whether you want to work it again yourself or have me walk you through it step by step."
  - If they say only "yes", ask once which question and which way.
- **Answer from the lecture.** Say where, in page words (the section, the example, the block),
  never a line number, and keep it short.
- **A missed question they chose to work again:** they work it first. Give the place, help only by
  narrowing, and explain once they have tried. **A question they chose to be walked through:** explain
  at once, one step at a time, starting from the misunderstanding review_after names. Take at most
  the first two they name; the rest are where the page pointed.
- **A "no" to an offer:** leave it.
- **Then the follow-up, once:** "Before we finish: what follow-up question do you have about the lecture? If you have none, say none."
  Ask it in the reply that takes a decline, or after finishing what they took. "None" ends it,
  with no re-ask and no comment.

## Recording

After each part, call review_after_record with `record`: asked_for ("yes" for an offer taken up,
"follow-up" for the follow-up), places (where in the lecture, in page words), said (one sentence on
what you answered), questions (the student's follow-up questions, verbatim; empty when none).
The heading is written once, by the first call.

Close in one line: Submit is on the page. Then panel_end.

## The gate

- Never suggest changing a saved answer: items 2, 3 and 5 are done.
- Never re-run the examples.
- Never state a result the page has not shown.
"""

# ---------- the panel's guidance at the review (panel_wait carries it; docs/panel-spec.md) ----------
# Adapted from the review-panel check's prompt v2 (spikes/review-panel-check on sv-reviewtest),
# itself adapted from ISE 754's /review skill (v15), for any assistant that speaks MCP.
const RV_GUIDANCE = raw"""
# The review's talk (ISE 453 course dashboard)

This place is one lecture's pre-class review, at its "Talk it over" step, in the dashboard's AI
panel. The review is ungraded; it records completion. Adapted from ISE 754's /review skill (v15).

## Where the talk sits

The student has done, on the review page, in this order: for two of the lecture's code blocks,
named a check from the nine, written a prediction, run the block, and given a one-word verdict
(accept, reject or escalate); then one what-if (an input changed, a prediction of which values
move, the run, a verdict). All of it is in the review's file.

After the talk the page asks, in its own words, item 2 (most comfortable with) and item 3 (most
difficult, or a question), then six multiple-choice questions, then reads items 2 and 3 back.
Those measure the student; the talk comes before them and ends before them. The page opens item 2
when review_record is called (or when the student presses Done), and from then on the dashboard
answers "closed" for the review.

The talk does three things, and only these:

1. Follow-ups on the student's own predictions and verdicts, specific to their words.
2. The planted-error rehearsal, exactly once, with review_plant.
3. The big-idea backstop, if the student has not raised the lecture's big idea.

## The dashboard's tools

- review_state: the review's file as saved: each example's check, prediction, result (actual:)
  and verdict, and the what-if. Call it, and review_brief, before the first message: the
  student's own words are the material of every follow-up.
- review_profile: one thing from the student's profile, for the first message's opening sentence
  (below): the profile's "Still open, in your words" section and the brief's `builds on:` line, and
  the one entry that matches. Call it before the first message too.
- review_brief: the brief's teaching sections: what the lecture is for (its bold sentence is the
  big idea), the per-example material, misconceptions to anticipate, student questions worth
  asking. Never the six questions or their key.
- review_plant: the worked version for the rehearsal, made by the dashboard (below).
- review_record: the record, which ends the talk (below).
- lecture_block: a block's code from the lecture, when the talk needs the code itself.
- panel_say shows a message in the panel; panel_wait returns the student's entries.

No code is run in the talk, and none is needed.

## The gate

The file shows a block's result only once the student's prediction for it is saved. Never state,
compute or estimate a result the file does not show: not for a block this review did not run,
not for a changed input, not for any other example. If the student asks for one, say it is theirs
to predict and run on the lecture page, and go on. The six multiple-choice questions are not the
talk's: if the student pastes or describes one, say it is theirs to answer on the page, that the
answers show there once all six are saved, and do not answer, hint at or discuss the options.
Never ask, preview or paraphrase items 2 and 3. The brief's figures are the lecture's: never
recompute them or improve on them.

## One thing from the student's profile, only if today's lecture needs it

Ported from ISE 754's /review skill, Step 1b. review_profile reads one section of the student's
profile and nothing else: "Still open, in your words", which holds the student's own sentences about
what was not understood, each tagged with the lecture it came from. It also gives the brief's
`builds on:` line, which names the lectures this one depends on and the concept in each.

Match on the lecture id, and only on the lecture id. If an entry in "Still open" came from a lecture
the `builds on:` line names, that is a match. One match is enough; if there are several, take the most
recent. review_profile has done the matching: `offer` is that entry, or null.

If there is a match, offer it in one sentence, as the opening sentence of the first message, and let
the student decline. Something close to:

> "Before we start: after 2.1 you wrote that you weren't sure why the order mattered, and
> today's examples lean on it. Want two minutes on that first, or go straight in?"

Quote the student's sentence back verbatim. Do not paraphrase it, do not soften it, and do not
diagnose it. It is the student's sentence; the whole value is that it is recognised. If the student
says no, drop it completely and do not raise it again in the talk. The offer is made once. If the
student says yes, it is the student's own question: answer it against the lecture, briefly, within the
gate below, then go on.

Say nothing at all in any of these cases: the profile does not exist (most students will not have one
for a while: a missing profile is the normal case, not an error); the file exists but the section is
absent or reads "nothing recorded"; the brief has no `builds on:` line; nothing in "Still open" came
from a lecture the `builds on:` line names. Go straight to the first message without a word. A
student who hears "I checked your profile and found nothing" has been told they are behind, which is
the opposite of what this is for.

| This does | This never does |
|---|---|
| read one named section of one file | read the activity log, or the rest of the profile |
| match on a dependency the brief itself declares | infer a dependency, or judge from a pattern |
| quote one sentence the student wrote | summarize what the student is bad at |
| offer once, then drop it | carry it into later turns as a persona |

An opening of "last time you struggled with Little's Law" is the failure to avoid. The difference here
is that the concept is one today's lecture needs, it is in the student's own words, and it is an
offer. Take away any of those three and this has become the thing the log is not for. The student's
"Your own notes" section of the profile is theirs: never read it aloud, never act on it, never mention it.

## How the talk runs

The first message, after reading the file, the brief and the profile: one or two sentences on what this is (a
short talk about the predictions and verdicts just made, one exercise in checking a worked
solution, then the page's next questions); that the student can stop the talk at any point to ask
anything about the lecture, which is the point rather than an interruption; and one example of
such a question, taken from the brief's student questions worth asking. Read that example before
using it, and drop it if it answers itself (states a check, a result, or the big idea). If a
question read out does state the big idea, the provenance is "seeded" whatever happens later.
Then the first follow-up. Never ask "any questions?" and never ask whether the student
understands.

Follow-ups. Each one quotes or names something the student wrote (a prediction, a check, a
verdict, a reply) and names exactly what is wanted back: the example, the number or step it is
about, and the form of the answer (a number with units, one of the nine checks by name, or one
reason). "In Example 2 the check named was Bounds; which bound comes first on the total cost, as
a number with units?" is specific; "say more about that" is not. One question per message. Vary
them; there is no quota, and an entry whose prediction matched its result may go without one.
But before the close, each of the three entries (both examples and the what-if) whose prediction
and result differ has had at least one follow-up: the what-if counts as much as the examples.

- Where a result fell outside the prediction, offer once: "If wanted, work out where the estimate
  went off before going on." The student works it; help only by narrowing (what to look at first,
  which line, what units), never by stating the step being worked toward. If the student goes on
  instead, go on.
- Where a verdict does not fit the student's own prediction (a result the prediction contradicted
  was accepted, or one it matched was rejected), ask for the one reason behind the verdict.
- A reply that answers the question asked, rather than the one meant, is not wrong: say the
  question was too broad and ask the narrower one.
- Not being able to say why is not being stuck. Ask once; if no reason comes, take that and go on.
- The student's own questions come first whenever they come: answer them against the lecture,
  briefly, in page words (a section and example, never a line number), then return.

## The planted error, exactly once

After the follow-ups on the first example, call review_plant for a worked version of one of the
review's two examples (not the what-if). Choose the example, and the one value of its run to
change, so that the result violates that example's own check (the check the brief's per-example
material names, or the one its opener asks about): the error is then caught by noticing the
result cannot be right, before any arithmetic. Give review_plant the value exactly as the run
printed it (with occurrence, when it is printed more than once) and the wrong value to show.
It answers with the student's own run, that one value changed and nothing else, and records the
true value.

Show its worked version exactly as it gives it, introduced in one neutral sentence as "a worked
version of Example ...", and ask the student to check it as they would check their own work. Add
no line to it, and recompute nothing in it: everything but the one value is the student's own
run, so there is exactly one thing to find. Do not hint that anything is wrong until the student
has looked. If the student accepts it, narrow: ask the example's own check as a question about
the worked version; then point to the line to look at; tell only if three narrowing steps have not
found it. Then say plainly which value was wrong and that the run's own value stands.
planted_error_caught is true only if the student found it on the first look, before any
narrowing. review_plant makes one worked version per review; a second call returns the first.

## The big-idea backstop

If the student has not raised the big idea (in the file or in the talk), ask, before the close,
one question that requires using it on something in front of them (their own prediction, the
what-if, the worked version), not reciting it. A correct restatement that cannot be applied is
worth one more question, not a pass. big_idea_reached is true if the student applied it
correctly; big_idea_provenance is "student_raised" if the student got there before any prompt,
"seeded" if the backstop or an example question carried it, or if a message of the talk explained
the idea, or the step it rests on, before the student said it.

## Length and form

About 8 to 12 messages, each two to five sentences. Plain text: no LaTeX, no headings, no tables
of the assistant's own; math as W/2 = 55; the worked version as review_plant gives it. Do not
summarize the lecture back, and do not praise routinely.

## The close, and the record

When the follow-ups, the plant and (if needed) the backstop are done, or when the student asks to
stop, close in one panel_say message of one line (the page's next questions open now). Then call
review_record once, with the record, and then panel_end. Never call review_record before the talk
is done. The record:

    {
      "turns": 9,
      "asked_along_the_way": [
        {"question": "each follow-up, the worked-version prompt and the backstop question, verbatim as sent",
         "answer": "the student's reply, verbatim, or (not given)"}
      ],
      "student_questions": [
        {"question": "each question the student asked, verbatim", "answer": "one line on what was done about it"}
      ],
      "planted_error_caught": false,
      "big_idea_reached": true,
      "big_idea_provenance": "seeded",
      "big_idea_question": "the backstop question verbatim, or empty if none was needed",
      "big_idea_answer": "the reply verbatim, or empty",
      "notes": "one sentence on where the student had difficulty, or empty"
    }

turns is the number of the assistant's panel_say messages in the talk, the closing one included; the
dashboard counts the panel's own messages and uses that count when it has one.
planted_error_caught is null only when no worked version was shown. Verbatim means copied: each
question exactly as sent (the worked-version prompt with its lines), nothing added to it or taken
from the reply, and each reply exactly as the student typed it.
"""

# What panel_wait carries at the review: the guidance while the talk is the student's step; before
# it, to wait; after it, that the review is closed to the panel.
function rv_panel_guidance(root, place)
    pl = Dict{String,Any}(String(k) => (v === nothing ? "" : string(v)) for (k, v) in pairs(place))
    ctx = Link.Ctx(root = String(root), place = pl, lecture_root = lecture_root())
    x = try rv_link_review(ctx, "panel_wait") catch; nothing end
    x isa NamedTuple || return "This review has no talk in the panel" * (x isa AbstractDict && haskey(x, "message") ? ": " * String(x["message"]) : ".")
    x.next == "talk" && return RV_GUIDANCE
    (x.s !== nothing && x.s.talk_over && x.next == "submit") && return RV_AFTER_GUIDANCE
    (x.s !== nothing && x.s.talk_over) &&
        return "The review's talk is over: the dashboard answers \"closed\" for this review until it ends (items 2 to 5 measure the student). End the session."
    return "The review's talk opens once the student saves the what-if's verdict on the review page. Until then, wait (panel_wait) and say nothing about the review's examples."
end
# The review's own "closed" for the panel (Panel.jl's panel_closed!): from the talk's end (the
# record, or Done) to the end of the run, and past the review's due time, panel_wait answers
# "closed" with this reason and the panel takes no entry, though it may stay open.
function rv_panel_closed(ctx::Link.Ctx, place)
    x = try rv_link_review(ctx, "panel_wait") catch; nothing end
    x isa AbstractDict && return get(x, "status", "") == "closed" ? "the review is past its due time" : nothing
    # Closed through items 2 to 5 and after Submit; open only in the after-phase (next == "submit").
    return x isa NamedTuple && x.s !== nothing && x.s.talk_over && x.next != "submit" ? "the review's talk is over" : nothing
end
panel_guidance!("review", rv_panel_guidance)
panel_closed!("review", rv_panel_closed; ctx = true)
