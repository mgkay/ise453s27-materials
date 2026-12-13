#=
The student profile (B1 of the 754-skills plan; docs/profile.md): work/profile.md, rebuilt from the
student's own work/activity-log.jsonl after each Submit that writes a course-log line, and sent with
the submission as the log is (courselog_profile, CourseLog.jl). Ported from 754's
_course/build_profile.jl, whose reasons stand:
  - REWRITTEN, NEVER APPENDED: a summary that is rebuilt costs the same to read in week 2 as in week 15;
  - VERBATIM, NOT TAGGED: the student's own sentence is carried with the lecture it came from;
  - `## Your own notes` is copied through untouched on every rebuild: the one part a rebuild must
    never destroy (anchored to the start of a line, so the heading named in the intro is not taken
    for it).
754's sections and headings are kept as they are. Adapted, and why:
  - the log is read with JSON3 (754's scripts carry no dependency, so they read it by hand);
  - the italic line under the title says "after each submission" (754's said "every time you run a
    review"; here a submission is what rebuilds it);
  - homework, out-of-class activity and study-guide records feed "Still open" and "asked to have
    these gone over" as the study guide's did in 754 (each capped on its own, after the reviews, so
    they never crowd a review's item out: the review's talk matches on lecture ids and a row of these
    carries none). 754 left homework's undecided (build_profile.jl, "REVIEW ONLY, FOR NOW"); the
    dashboard's homework and out-of-class Submit ask the two closing questions, so they are carried;
  - "Checks you reach for" counts the review's checks only (754's rule), and `first_cut_correct` only
    where it is a value: the dashboard writes null where the prediction and the run cannot be
    compared, and 754's reader counted a null as false;
  - the study-guide section keeps the attempted questions and the answers released; the instructor's
    review page and the attempt-file reading are not ported (the staff tool that builds that page,
    exam_review.py, is 754's; this course has none yet);
  - the staff's per-homework summaries (feedback/homework/hw<N>-profile.md) are read as 754 read them.
Included at the end of module Server like the other features, so JSON3 is in scope.
=#
const PROFILE_OUT = "profile.md"
const PROFILE_CARRIED_CAP = 12      # review items kept; older ones stay in the log
const PROFILE_OTHER_CAP = 4         # each other activity's open items, capped on its own
const PROFILE_FEEDBACK_CAP = 8
const PROFILE_NOTES_HEAD = "## Your own notes"
const PROFILE_NOTES_DEFAULT = "_Anything you write below this line is yours and is never overwritten._\n"

# The log's lines, oldest first; an unreadable line is skipped, never fatal: this runs at a Submit and
# must never be the reason one cannot finish.
function profile_records(work)
    out = Any[]
    f = joinpath(work, COURSELOG_OUT)
    isfile(f) || return out
    for l in eachline(f)
        isempty(strip(l)) && continue
        try
            d = JSON3.read(l)
            d isa AbstractDict && push!(out, d)
        catch
        end
    end
    return out
end
pf_str(d, k) = (v = get(d, k, nothing); v === nothing ? "" : String(string(v)))
pf_list(d, k) = (v = get(d, k, nothing); v isa AbstractVector ? [String(string(x)) for x in v if x !== nothing] : String[])
pf_day(d) = String(first(split(pf_str(d, :ended), "T")))
# A verbatim answer of several lines stays one bullet: its later lines are indented two spaces, so no
# line of it can be taken for a heading (the notes heading above all) when the file is read again.
pf_ind(t) = replace(replace(String(t), "\r" => ""), "\n" => "\n  ")
pf_label(m, s, fmt) = (r = match(m, s); r === nothing ? s : fmt(r))

"The student's own section, carried through verbatim; the placeholder when there is none."
function profile_own_notes(path)
    isfile(path) || return PROFILE_NOTES_DEFAULT
    txt = read(path, String)
    r = findfirst(Regex("^" * PROFILE_NOTES_HEAD * "\\s*\$", "m"), txt)
    r === nothing && return PROFILE_NOTES_DEFAULT
    body = strip(txt[nextind(txt, last(r)):end])
    return isempty(body) ? PROFILE_NOTES_DEFAULT : body * "\n"
end

# The staff's per-homework summaries, one body each under one heading, headings in them dropped (a
# block with the notes heading would move the split point, and the next rebuild would carry staff text
# forward as the student's own writing). Not valid UTF-8, or unreadable: skipped.
function profile_homework_blocks(work)
    d = joinpath(work, "feedback", "homework")
    out = Tuple{Int,String}[]
    isdir(d) || return out
    for f in readdir(d)
        m = match(r"^hw(\d+)-profile\.md$", f)
        m === nothing && continue
        try
            txt = String(read(joinpath(d, f)))
            isvalid(txt) || continue
            txt = lstrip(txt, '\ufeff')
            body = strip(join([rstrip(l) for l in split(txt, '\n') if !startswith(lstrip(l), "#")], "\n"))
            isempty(body) || push!(out, (parse(Int, m[1]), String(body)))
        catch
        end
    end
    return sort!(out, by = first)
end

# Answers released, by guide: guide => the question numbers with an answer file.
function profile_sg_answered(work)
    d = joinpath(work, "feedback", "study-guide")
    out = Dict{String,Set{Int}}()
    isdir(d) || return out
    for f in readdir(d)
        m = match(r"^(sg\d+)-q(\d+)-answer\.pdf$", f)
        m === nothing && continue
        q = tryparse(Int, m[2])
        q === nothing || push!(get!(out, String(m[1]), Set{Int}()), q)
    end
    return out
end

"Question numbers with runs of three or more collapsed: 1, 2, 3, 4, 7, 9 -> `1–4, 7, 9`."
function profile_qrange(qs)
    nums = [tryparse(Int, q) for q in qs]
    any(isnothing, nums) && return join(qs, ", ")
    ns = sort(unique(Int[n for n in nums])); out = String[]; i = 1
    while i <= length(ns)
        j = i
        while j < length(ns) && ns[j + 1] == ns[j] + 1; j += 1; end
        j - i >= 2 ? push!(out, "$(ns[i])–$(ns[j])") : append!(out, string.(ns[i:j]))
        i = j + 1
    end
    return join(out, ", ")
end

profile_sg_label(g) = pf_label(r"^sg(\d+)$", g, m -> "Study Guide " * m[1])
profile_hw_label(h) = pf_label(r"^hw(\d+)$", h, m -> "Homework " * m[1])
function profile_act_label(d)
    s = pf_list(d, :submitted)
    return isempty(s) ? "Activity" : "Activity " * splitext(basename(s[1]))[1]
end

"The profile as text, from the log's records, the student's own section and what the staff sent."
function profile_render(recs, notes, hw, answered)
    ss = [d for d in recs if pf_str(d, :activity) == "review"]
    sg = [d for d in recs if pf_str(d, :activity) == "study_guide" && !isempty(pf_str(d, :guide_id))]
    hws = [d for d in recs if pf_str(d, :activity) == "homework"]
    acts = [d for d in recs if pf_str(d, :activity) == "submit"]
    io = IOBuffer()
    println(io, "# What this course knows about your reviews\n")
    println(io, "_Rebuilt from `activity-log.jsonl` after each submission. Everything above")
    println(io, "`$PROFILE_NOTES_HEAD` is derived and will be replaced; edit that section instead._\n")
    if isempty(ss)
        println(io, "No reviews recorded yet. This file fills in as you go.\n")
    else
        println(io, "Reviews recorded: **$(length(ss))**, lectures " *
                    join(unique([pf_str(s, :lecture_id) for s in ss if !isempty(pf_str(s, :lecture_id))]), ", ") * ".\n")
    end

    # Each other activity has a cap of its own and follows the review's items, so none of them can push
    # a review item out (754's rule for the study guide).
    carried = [(pf_str(s, :lecture_id), pf_day(s), t) for s in ss for t in pf_list(s, :not_understood)]
    others = [[(profile_sg_label(pf_str(s, :guide_id)), pf_day(s), t) for s in sg for t in pf_list(s, :not_understood)],
              [(profile_hw_label(pf_str(s, :homework_id)), pf_day(s), t) for s in hws for t in pf_list(s, :not_understood)],
              [(profile_act_label(s), pf_day(s), t) for s in acts for t in pf_list(s, :not_understood)]]
    println(io, "## Still open, in your words\n")
    if isempty(carried) && all(isempty, others)
        println(io, "- nothing recorded\n")
    else
        shown = vcat(carried[max(1, end - PROFILE_CARRIED_CAP + 1):end],
                     [o[max(1, end - PROFILE_OTHER_CAP + 1):end] for o in others]...)
        for (lec, day, t) in shown
            println(io, "- **$lec** ($day) — $(pf_ind(t))")
        end
        hidden = length(carried) + sum(length, others) - length(shown)
        hidden > 0 && println(io, "\n_$(hidden) older item(s) not shown; they are in the log._")
        println(io)
    end

    wants = [[(pf_str(s, :lecture_id), t) for s in ss for t in pf_list(s, :wants_covered)];
             [(profile_sg_label(pf_str(s, :guide_id)), t) for s in sg for t in pf_list(s, :wants_covered)];
             [(profile_hw_label(pf_str(s, :homework_id)), t) for s in hws for t in pf_list(s, :wants_covered)];
             [(profile_act_label(s), t) for s in acts for t in pf_list(s, :wants_covered)]]
    println(io, "## You asked to have these gone over\n")
    println(io, isempty(wants) ? "- nothing recorded\n" : join(["- **$lec** — $(pf_ind(t))" for (lec, t) in wants], "\n") * "\n")

    tally = Dict{String,Int}()
    firstcut = Bool[]
    for s in ss, o in get(s, :examples_verified, [])
        c = pf_str(o, :check)
        isempty(c) || (tally[c] = get(tally, c, 0) + 1)
        v = get(o, :first_cut_correct, nothing)
        v isa Bool && push!(firstcut, v)
    end
    println(io, "## Checks you reach for\n")
    if isempty(tally)
        println(io, "- nothing recorded yet\n")
    else
        for (c, n) in sort(collect(tally), by = x -> (-x[2], x[1]))
            println(io, "- $c — $n")
        end
        isempty(firstcut) ||
            println(io, "\nFirst answer right before computing: **$(count(firstcut)) of $(length(firstcut))**.")
        println(io)
    end

    fb = [t for s in ss for t in pf_list(s, :review_feedback)]
    println(io, "## What you said about the review itself\n")
    println(io, isempty(fb) ? "- nothing recorded\n" :
                join(["- $(pf_ind(t))" for t in fb[max(1, end - PROFILE_FEEDBACK_CAP + 1):end]], "\n") * "\n")

    guides = sort(unique([[pf_str(s, :guide_id) for s in sg]; collect(keys(answered))]))
    if !isempty(guides)
        println(io, "## Study guide\n")
        println(io, "_From your study-guide sessions and the answers released to you. Nothing here is graded._\n")
        for g in guides
            att = sort(unique([q for s in sg if pf_str(s, :guide_id) == g for q in pf_list(s, :attempted)]),
                       by = q -> something(tryparse(Int, q), typemax(Int)))
            n = length(get(answered, g, Set{Int}()))
            ans = "$n answer$(n == 1 ? "" : "s") released"
            println(io, !isempty(att) ?
                "- **$(profile_sg_label(g))**: $(length(att)) question$(length(att) == 1 ? "" : "s") attempted ($(profile_qrange(att))); $ans." :
                "- **$(profile_sg_label(g))**: $ans.")
        end
        println(io)
    end

    if !isempty(hw)
        println(io, "## Homework\n")
        println(io, "_Written by the teaching staff after grading, not taken from the activity log. ",
                    "It is rebuilt from `feedback/homework/` each time._\n")
        for (_, body) in hw
            println(io, body, "\n")
        end
    end

    println(io, PROFILE_NOTES_HEAD, "\n")
    println(io, notes)
    return String(take!(io))
end

"""
    profile_build!(work) -> path or nothing

Rewrite work/profile.md from work/activity-log.jsonl. Never throws: a profile that cannot be built
leaves the one there as it was and returns nothing, and the submission goes on without it.
"""
function profile_build!(work)
    try
        out = joinpath(work, PROFILE_OUT)
        text = profile_render(profile_records(work), profile_own_notes(out), profile_homework_blocks(work), profile_sg_answered(work))
        write(out, text)
        return out
    catch e
        println("Profile: not rebuilt: ", sprint(showerror, e))
        return nothing
    end
end

# The profile after a Submit that wrote a log line, named for the submission to stage with the log
# (courselog_paths): rebuilt first, so the commit carries it. Nothing when there is no log.
function courselog_profile(work)
    isfile(joinpath(work, COURSELOG_OUT)) || return String[]
    profile_build!(work)
    return isfile(joinpath(work, PROFILE_OUT)) ? [PROFILE_OUT] : String[]
end

# One section of the profile, as the review's talk reads it (754's Step 1b reads this one and no
# other): the lines under `heading` up to the next heading; "" when the file or the heading is absent.
function profile_section(work, heading)
    f = joinpath(work, PROFILE_OUT)
    isfile(f) || return ""
    lines = split(read(f, String), '\n')
    i = findfirst(l -> rstrip(l) == heading, lines)
    i === nothing && return ""
    j = findnext(l -> startswith(l, "#"), lines, i + 1)
    return String(strip(join(lines[i+1:(j === nothing ? end : j - 1)], "\n")))
end

# The entries of "Still open, in your words", each as (lecture, day, sentence): "- **2.1** (2026-09-01) — text",
# the sentence's later lines (indented by pf_ind) joined back as it was typed.
function profile_open_items(work)
    out = NamedTuple{(:lecture, :day, :text),Tuple{String,String,String}}[]
    for l in split(profile_section(work, "## Still open, in your words"), '\n')
        m = match(r"^- \*\*(.+?)\*\* \((\d{4}-\d\d-\d\d)\) — (.*)$", l)
        if m !== nothing
            push!(out, (lecture = String(m[1]), day = String(m[2]), text = String(m[3])))
        elseif startswith(l, "  ") && !isempty(out)
            e = out[end]
            out[end] = (lecture = e.lecture, day = e.day, text = e.text * "\n" * l[3:end])
        end
    end
    return out
end
