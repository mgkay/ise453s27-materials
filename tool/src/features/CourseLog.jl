#=
The course log: one line in work/activity-log.jsonl for each activity a student submits, the
dashboard's counterpart of 754's Stop hook (docs/work-core.md, "The course log"). Included at the end
of module Server like the other features, so JSON3 and Dates are in scope.

SHARED and PER_ACTIVITY are copied from 754's _course/record_activity.jl (SHARED line 56,
PER_ACTIVITY lines 57-160), which also gives the reason each field is required: an empty list or
object is a fine answer, a MISSING key means the activity never asked, and the two must never look
alike in the log. That file is the place to read the reasons; they are not repeated here.

`course_log!(work, rec)` checks that every required key is PRESENT. A missing key writes one line to
work/activity-log.error ("<activity> record missing field(s): a, b", never twice), writes nothing to
the log, and returns false. Otherwise it appends the record as one JSON line and returns true. A
caller still submits its work when the line is refused: the record is a second thing, and a recorder
that stops a submission to complain about its own schema has its priorities backwards (754's rule).

Which activities write a line: review, homework, study guide, project, and any other out-of-class
activity ("submit"). An in-class activity and a workbench stage write none and ask nothing: they are
asked aloud in class, and a line with unasked closing fields would make empty and missing look alike.
=#
const COURSELOG_OUT = "activity-log.jsonl"
const COURSELOG_ERR = "activity-log.error"

const COURSELOG_SHARED = ["activity", "started", "ended"]
const COURSELOG_PER_ACTIVITY = Dict(
    # The review writes 754's v9 keys as well (most_comfortable ... readback_reply): the dashboard's
    # review is the v9 form, so a record without them is incomplete.
    "review" => ["lecture_id", "questions", "examples_verified", "big_idea_reached", "planted_error_caught",
                 "not_understood", "wants_covered", "review_feedback",
                 "most_comfortable", "most_difficult", "mc_answers", "readback_reply"],
    "homework" => ["homework_id", "questions", "checks_named", "not_understood", "wants_covered"],
    "study_guide" => ["guide_id", "questions", "attempted", "not_understood", "wants_covered"],
    "submit" => ["submitted", "not_understood", "wants_covered"],
    "project" => ["project_id", "requests_sent", "items_held", "checks_named"],
)
const COURSELOG_LOCK = ReentrantLock()

# The required keys of a record of this activity: the shared three, then the activity's own.
courselog_required(activity) = vcat(COURSELOG_SHARED, get(COURSELOG_PER_ACTIVITY, String(activity), String[]))

# A closing answer as the log keeps it: a blank box is [], text is one string, verbatim.
courselog_list(x) = (x === nothing || isempty(strip(String(x)))) ? String[] : [String(x)]

# The two closing questions of a request body, {closing: {wants_covered, not_understood}}: a pair of
# lists, or nothing when the page sent none (so the keys stay missing and the log refuses the line).
function courselog_closing(body)
    c = body === nothing || !haskey(body, :closing) ? nothing : body[:closing]
    c === nothing && return (;)
    out = Pair{Symbol,Vector{String}}[]
    for k in (:wants_covered, :not_understood)
        haskey(c, k) && push!(out, k => courselog_list(c[k]))
    end
    return (; out...)
end

courselog_now() = Dates.format(now(), "yyyy-mm-ddTHH:MM:SS")

function courselog_error!(work, msg)
    path = joinpath(work, COURSELOG_ERR)
    isfile(path) && any(l -> endswith(rstrip(l), "  " * msg), eachline(path)) && return false
    open(io -> println(io, round(Int, time()), "  ", msg), path, "a")
    return true
end

"""
    course_log!(work, rec) -> Bool

Append `rec` (a NamedTuple or Dict with an `activity`) to `work/activity-log.jsonl` as one line when
it carries every required key; otherwise note the missing keys in `work/activity-log.error` and
write no log line. Returns whether the line was written.
"""
function course_log!(work, rec)
    d = JSON3.read(JSON3.write(rec))
    act = string(get(d, :activity, ""))
    missing_ = [k for k in courselog_required(act) if !haskey(d, Symbol(k))]
    lock(COURSELOG_LOCK) do
        mkpath(work)
        if !isempty(missing_)
            courselog_error!(work, "$(isempty(act) ? "activity" : act) record missing field(s): " * join(missing_, ", "))
            return false
        end
        open(io -> println(io, JSON3.write(rec)), joinpath(work, COURSELOG_OUT), "a")
        return true
    end
end

# The log's files that exist, as paths a submission names: stage them with the work, by name.
courselog_paths(work) = [f for f in (COURSELOG_OUT, COURSELOG_ERR) if isfile(joinpath(work, f))]

# ---------- the script Submit: homework, or any other out-of-class activity ----------
# Which activity a script's Submit is: a homework question (an item of work.json with questions, the
# script <item>/<item>-<q>.jl), or an out-of-class activity of the course calendar. An in-class
# activity, a workbench activity (its stages are submitted from the workbench) and any other script
# write nothing here.
function courselog_kind(t::Tool, rel)
    ir = item_rel(t, rel)
    m = ir === nothing ? nothing : match(r"^([a-z0-9]+)/\1-([a-z0-9]+)\.jl$", ir)
    if m !== nothing
        defs = work_defs()
        d = defs === nothing ? nothing : get(defs, Symbol(m[1]), nothing)
        d !== nothing && haskey(d, :questions) && return (act = "homework", item = String(m[1]), q = String(m[2]))
    end
    cf = course_file()
    isfile(cf) || return nothing
    here = normpath(joinpath(t.root, split(String(rel), '/')...))
    for mt in JSON3.read(read(cf, String)).meetings
        a = get(mt, :activity, nothing)
        (a === nothing || get(a, :path, nothing) === nothing) && continue
        normpath(joinpath(dirname(t.root), String(a.path))) == here || continue
        string(get(activity_facts(t, a, here), :mode, "")) == "in-class" && return nothing
        wb_def(t, WB_HOSTS["ica"], String(rel)) === nothing || return nothing
        return (act = "submit", item = "", q = "")
    end
    return nothing
end

"""
    courselog_submit!(t, rel, body, sent) -> Vector{String}

Write the course log's line for the script `rel` just submitted (when its Submit is one that writes
one) and return the log's paths to send with the submission. `sent` is the paths the submission
carries; the two closing answers and the time the file was opened come from the request `body`.
"""
function courselog_submit!(t::Tool, rel, body, sent)
    k = courselog_kind(t, rel)
    k === nothing && return String[]
    closing = courselog_closing(body)
    ended = courselog_now()
    started = String(string(get(something(body, (;)), :started, ended)))
    rec = if k.act == "homework"
        names = Homework.reported_names(items_dir(t.root), k.item, k.q, Homework.nine_checks(lecture_root()))
        (activity = "homework", homework_id = k.item, started = started, ended = ended, questions = [k.q],
         checks_named = Dict{String,Vector{String}}(k.q => names))
    else
        (activity = "submit", started = started, ended = ended, submitted = String[String(s) for s in sent])
    end
    course_log!(t.root, merge(rec, closing))
    return courselog_paths(t.root)
end
