#=
HomeworkJudge: the homework Check's two judgment checks, Mode and Numbers, through the AI panel
(docs/homework-check.md, "The judgment checks"). The Check (src/Homework.jl) runs the mechanical
checks itself and leaves these two as "not run"; here the student asks the assistant, by a button,
and the assistant reads the facts through two link tools and reports one finding:

- `homework_check(item, question)`: the question's script, notes, the Check's latest run of the
  script, and for a by-hand question its match steps and its photos (as pictures), with the rules
  for the check;
- `report_check(item, question, check, ok, says)`: the finding, held in memory and shown in the
  student's Check tab "by the assistant". It is refused when it contains a grading word.

Both need reach 2 (explain only) and only work from the question's own script. Nothing is written
to disk and nothing goes to the course: a finding lasts until the next Check, or until the script
changes (then it shows as stale). The routes: /api/check/judged reads the findings; /api/check
(Work.jl) clears them for the questions it checks and says, per question, whether the assistant can
be asked (hj_clear!, hj_judge).
=#
isdefined(@__MODULE__, :Homework) || include(joinpath(@__DIR__, "..", "Homework.jl"))

const HJ_NAME = r"^[a-z0-9]+$"
const HJ_PHOTO_MAX = 4                          # pictures attached to one answer
const HJ_PHOTO_BYTES = round(Int, 3.5 * 1024^2) # a photo larger than this is not attached

const MODE_RULES = "The Mode check, for a by-hand question: whether the hand work and its checks are on the paper. Look at the photos only for what is there: for each step of the match, whether its hand work is on a photo; for each check the script or notes report, whether it is worked on the paper. Report once with report_check: ok true when every step and each reported check is on the paper; ok false when one is not, naming it; ok null when a photo cannot be read (blurred, cut off or too dark), naming the photo. Say where things are by photo number and step. Never say whether a value, a step or a check is right, never work a step or a value, never name a check the student did not report, and never suggest a fix. A finding is refused if it contains any of: correct, incorrect, right, wrong, good, great, well done, nice, should."

const NUMBERS_RULES = "The Numbers check, for a computational question: whether the numbers the student reports match what the script computes. A reported number is one stated in prose: in the notes, in a comment or in the Checks cell. Set each against the value the Check's run printed for it. Report once with report_check: ok true when every reported number matches a printed value (a number rounded as written is a match); ok false when one does not, or when it names a value the run did not print, giving the line and the number reported and the value printed; ok null when there is no run of the script as it stands (ask the student to press Check again) or when no number is reported. Never say whether a value is right, never state a value the run did not print, and never suggest a fix. A finding is refused if it contains any of: correct, incorrect, right, wrong, good, great, well done, nice, should."

# The findings the assistant reported, in memory: (root, item, question) => (check, ok, says, at, hash).
const JUDGED = Dict{Tuple{String,String,String},NamedTuple}()
push!(SCENARIO_RESET, (t, run) -> (empty!(JUDGED); empty!(Homework.LAST_RUN)))

hj_check_of(kind) = kind == "by-hand" ? "Mode" : "Numbers"
hj_script(root, item, q) = normpath(joinpath(items_dir(root), item, "$item-$q.jl"))
hj_hash(path) = isfile(path) ? hash(read(path)) : UInt(0)
hj_questions(item) = (d = work_defs(); d === nothing ? NamedTuple[] : Homework.item_questions(d, item))

"A picture's type from its first bytes (PNG, JPEG, GIF, WebP), or nothing."
function hj_mime(p)
    b = open(io -> read(io, 16), p)
    n = length(b)
    n >= 8 && b[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a] && return "image/png"
    n >= 3 && b[1:3] == UInt8[0xff, 0xd8, 0xff] && return "image/jpeg"
    n >= 4 && b[1:4] == codeunits("GIF8") && return "image/gif"
    n >= 12 && b[1:4] == codeunits("RIFF") && b[9:12] == codeunits("WEBP") && return "image/webp"
    return nothing
end

# The photos of a question: those attached as pictures, and each other one named with its reason.
function hj_photos(dir, stem)
    files = Homework.hand_files(dir, stem)
    attached, named = Any[], String[]
    for (i, f) in enumerate(files)
        p = joinpath(dir, "hand", f)
        ext = lowercase(splitext(f)[2])
        size = filesize(p)
        mime = size == 0 ? nothing : hj_mime(p)
        why = if ext == ".pdf" || (size >= 5 && open(io -> read(io, 5), p) == codeunits("%PDF-"))
            "a PDF is not read as a picture"
        elseif ext in (".heic", ".heif")
            "a HEIC is not read as a picture"
        elseif size == 0
            "the file is empty"
        elseif mime === nothing
            "it does not read as a PNG, JPEG, GIF or WebP picture"
        elseif size > HJ_PHOTO_BYTES
            "the file is too large to attach ($(Homework.mb(size)) MB; the limit is 3.5 MB)"
        elseif length(attached) >= HJ_PHOTO_MAX
            "only $HJ_PHOTO_MAX photos are attached to one answer"
        else
            nothing
        end
        if why === nothing
            push!(attached, (n = i, file = f, mime = mime, data = base64encode(read(p))))
        else
            push!(named, "photo $i: hand/$f, not attached: $why")
        end
    end
    return (attached = attached, named = named, count = length(files))
end

function hj_steps(script, matchf)
    lines = split(read(script, String), '\n')
    rows = isfile(matchf) ? try collect(JSON3.read(read(matchf, String))) catch; Any[] end : Any[]
    steps = Any[]
    for r in rows
        ln = get(r, :line, nothing)
        ln = ln isa Integer ? Int(ln) : something(tryparse(Int, string(something(ln, ""))), 0)
        push!(steps, Dict{String,Any}("step" => string(something(get(r, :lab, ""), "")), "line" => ln,
                                      "by_hand" => string(something(get(r, :val, ""), "")),
                                      "code" => 1 <= ln <= length(lines) ? strip(lines[ln]) : ""))
    end
    return steps
end

"The item, question, the question's definition and its script, or a failure answer."
function hj_ask(tool, ctx::Link.Ctx, args)
    item, q = strip(string(something(get(args, "item", ""), ""))), strip(string(something(get(args, "question", ""), "")))
    (occursin(HJ_NAME, item) && occursin(HJ_NAME, q)) ||
        return Link.failure(tool, ctx, "item and question are lower case letters and digits, such as hw1 and q1.")
    qd = nothing
    for x in hj_questions(item)
        x.id == q && (qd = x)
    end
    qd === nothing && return Link.failure(tool, ctx, "The course lists no question $q for $item.")
    return (item = String(item), q = String(q), qd = qd, script = hj_script(ctx.root, item, q))
end

# Both tools work only with the question's own script open, so the reach in force is that script's.
function hj_not_open(tool, ctx::Link.Ctx, k)
    rel = Link.slash(relpath(k.script, normpath(abspath(ctx.root))))
    open_ = isempty(ctx.script) ? "" : Link.resolve(ctx.root, ctx.script)
    (!isempty(open_) && Link.pathkey(normpath(open_)) == Link.pathkey(k.script)) && return nothing
    return Link.failure(tool, ctx, "The check works only from the question's own script: ask the student to open $rel in the dashboard (the question's script), then call $tool again.")
end

function lt_homework_check(ctx::Link.Ctx, args)
    k = hj_ask("homework_check", ctx, args)
    k isa Dict && return k
    rel = Link.slash(relpath(k.script, normpath(abspath(ctx.root))))
    f = hj_not_open("homework_check", ctx, k)
    f === nothing || return f
    isfile(k.script) || return Link.failure("homework_check", ctx, "$rel is not there.")
    check = hj_check_of(k.qd.kind)
    stem = "$(k.item)-$(k.q)"
    dir = dirname(k.script)
    a = Link.base_answer("homework_check", ctx)
    a["item"], a["question"], a["check"] = k.item, k.q, check
    a["path"] = rel
    parts = Any[]
    lines = split(read(k.script, String), '\n')
    push!(parts, ["The question's script, $rel (line numbers added)", Link.capped(Link.numbered(lines, 1, length(lines)))])
    notes = joinpath(dir, stem * ".md")
    if isfile(notes)
        a["notes"] = "present"
        push!(parts, ["The student's notes, $(stem).md", Link.capped(read(notes, String))])
    else
        a["notes"] = "none"
    end
    lr = get(Homework.LAST_RUN, normpath(abspath(k.script)), nothing)
    if lr === nothing || lr.hash != hj_hash(k.script)
        a["run"] = lr === nothing ? "none" : "stale"
        push!(parts, ["The Check's run of the script",
                      "No run of the script as it stands exists" * (lr === nothing ? " (the Check has not run it in this dashboard session)" : " (it was edited after the Check's run at $(lr.at))") *
                      ". Ask the student to press Check again, and report with ok null where the check depends on the run."])
    else
        a["run"] = "current"
        push!(parts, ["The Check's run of the script, at $(lr.at) ($(lr.timedout ? "stopped at the time limit" : lr.ok ? "ran to the end" : "stopped with an error"))",
                      isempty(strip(lr.text)) ? "(the script printed nothing)" : lr.text])
    end
    if k.qd.kind == "by-hand"
        steps = hj_steps(k.script, joinpath(dir, stem * "-match.json"))
        a["steps"] = steps
        push!(parts, ["The student's match (step, line, the line's code, the value by hand)",
                      isempty(steps) ? "(none yet)" : join(["$(s["step"]): line $(s["line"]) `$(s["code"])`, by hand $(s["by_hand"])" for s in steps], "\n")])
        ph = hj_photos(dir, stem)
        a["photos_attached"], a["photos_not_attached"] = length(ph.attached), length(ph.named)
        push!(parts, ["Photos of the hand work, attached in this order",
                      isempty(ph.attached) ? (ph.count == 0 ? "(no photo yet)" : "(none could be attached)") :
                      join(["photo $(x.n): hand/$(x.file) ($(x.mime))" for x in ph.attached], "\n")])
        isempty(ph.named) || push!(parts, ["Photos not attached", join(ph.named, "\n")])
        isempty(ph.attached) || (a["images"] = [Dict{String,Any}("data" => x.data, "mimeType" => x.mime) for x in ph.attached])
    end
    push!(parts, ["The rules for this check", check == "Mode" ? MODE_RULES : NUMBERS_RULES])
    a["parts"] = parts
    a["note"] = "Report once with report_check (item $(k.item), question $(k.q), check $check). Nothing here is graded or sent to the course."
    return a
end

function lt_report_check(ctx::Link.Ctx, args)
    k = hj_ask("report_check", ctx, args)
    k isa Dict && return k
    f = hj_not_open("report_check", ctx, k)
    f === nothing || return f
    check = hj_check_of(k.qd.kind)
    got = strip(string(something(get(args, "check", ""), "")))
    got == check || return Link.failure("report_check", ctx, "$(k.qd.short) is a $(k.qd.kind) question: its check is $check, not \"$got\".")
    haskey(args, "ok") || return Link.failure("report_check", ctx, "Give ok: true, false or null.")
    ok = args["ok"]
    (ok === nothing || ok isa Bool) || return Link.failure("report_check", ctx, "ok is true, false or null.")
    says = strip(string(something(get(args, "says", ""), "")))
    (1 <= length(says) <= 600) || return Link.failure("report_check", ctx, "says is 1 to 600 characters; this one is $(length(says)).")
    m = match(Homework.GRADING_WORDS, says)
    m === nothing || return Link.failure("report_check", ctx, "Refused: the finding contains \"$(m.match)\". A finding says what is on the paper or what was printed, never whether work is right or wrong, and never what to do. Rewrite it without that word and report again.")
    isfile(k.script) || return Link.failure("report_check", ctx, "$(k.qd.short) has no script.")
    JUDGED[(String(ctx.root), k.item, k.q)] = (check = check, ok = ok, says = String(says), at = Dates.format(now(), "HH:MM"), hash = hj_hash(k.script))
    panel_post!("record", "The assistant's $check check on $(k.qd.short) is in the Check tab."; who = "assistant",
                data = Dict{String,Any}("feature" => "check", "item" => k.item, "question" => k.q, "check" => check))
    a = Link.base_answer("report_check", ctx)
    a["item"], a["question"], a["check"] = k.item, k.q, check
    a["note"] = "Shown in the student's Check tab. Tell the student in one line in the panel."
    return a
end

Link.register_tool!("homework_check",
    "The facts for a homework question's judgment check, for the check the student asked for in the Check tab: the question's " *
    "script with line numbers, its notes, the Check's latest run of the script, and for a by-hand question its match steps and its " *
    "photos as pictures (PNG, JPEG, GIF or WebP; a PDF or HEIC is named, not read), with the rules for the check (Mode for a " *
    "by-hand question, Numbers for a computational one). Works only from the question's own script, open in the dashboard. " *
    "Reads only. Refused where the AI reach is below 2.",
    Link.obj(Dict{String,Any}("item" => Dict{String,Any}("type" => "string", "description" => "The work item, such as hw1."),
                              "question" => Dict{String,Any}("type" => "string", "description" => "The question, such as q1.")),
             ["item", "question"]),
    lt_homework_check; needs = 2)
Link.register_tool!("report_check",
    "Report the one finding of a homework question's judgment check, after homework_check: check is Mode or Numbers as " *
    "homework_check named it; ok is true, false or null; says is 1 to 600 characters, never saying whether work is right or " *
    "wrong (a finding with a grading word is refused, and the refusal names it). The finding is shown in the student's Check " *
    "tab, held in memory only, and goes nowhere else. Refused where the AI reach is below 2.",
    Link.obj(Dict{String,Any}("item" => Dict{String,Any}("type" => "string", "description" => "The work item, such as hw1."),
                              "question" => Dict{String,Any}("type" => "string", "description" => "The question, such as q1."),
                              "check" => Dict{String,Any}("type" => "string", "enum" => ["Mode", "Numbers"], "description" => "The question's check, as homework_check named it."),
                              "ok" => Dict{String,Any}("type" => ["boolean", "null"], "description" => "true, false, or null when the check could not be decided."),
                              "says" => Dict{String,Any}("type" => "string", "description" => "The finding, 1 to 600 characters.")),
             ["item", "question", "check", "ok", "says"]),
    lt_report_check; needs = 2)

# ---------- the routes ----------
"The findings reported for `item` (one question, or all), each with whether the script changed since."
function hj_findings(root, item, q = "")
    out = NamedTuple[]
    for ((r, i, qq), j) in JUDGED
        (r == String(root) && i == item && (isempty(q) || qq == q)) || continue
        push!(out, (question = qq, check = j.check, ok = j.ok, says = j.says, at = j.at, by = "assistant",
                    stale = j.hash != hj_hash(hj_script(root, item, qq))))
    end
    return sort!(out; by = x -> x.question)
end

"The Check ran for these questions: what the assistant reported for them is cleared."
function hj_clear!(root, item, q = "")
    for k in collect(keys(JUDGED))
        k[1] == String(root) && k[2] == item && (isempty(q) || k[3] == q) && delete!(JUDGED, k)
    end
    return nothing
end

"Per question: its judgment check, and whether the assistant can be asked for it (its script's own reach is 2 or more)."
function hj_judge(root, item, q = "")
    out = Dict{String,Any}()
    for x in hj_questions(item)
        (isempty(q) || x.id == q) || continue
        s = hj_script(root, item, x.id)
        r = isfile(s) ? Link.reach_of_file(s) : nothing
        can = r !== nothing && r.level >= 2
        why = can ? "" : r === nothing ? "$(x.short) has no script yet." :
              "The assistant runs this check only where AI is 2 or more; $(x.short)'s script is AI $(r.level): $(r.why)."
        out[x.id] = Dict{String,Any}("check" => hj_check_of(x.kind), "can" => can, "why" => why)
    end
    return out
end

route!("/api/check/judged", (t, req, body) -> begin
    item, q = wstr(body, :item), wstr(body, :q)
    occursin(HJ_NAME, item) || return (ok = false, reason = "Not a work item.")
    isempty(q) || occursin(HJ_NAME, q) || return (ok = false, reason = "Not a question.")
    return (ok = true, item = item, q = q, findings = hj_findings(t.root, item, q))
end)
