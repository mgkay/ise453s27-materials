#=
ProjectAdvice: project judgment through the AI panel (B3 of the 754-skills plan; docs/project-judgment.md).

754's project skill is a courier with one piece of advice, about words and never method: the client is
not a logistics engineer; the request is in the student's own words; what arrives is checked against
what was asked. Here the judgment is Claude's, in the shared panel; the dashboard supplies facts and
rules through two link tools, and sends nothing:

- `project_draft`: the request as typed in the box and not yet sent (the page reports it with its focus),
  the weak gate's verdict, how many requests the client carries, what was sent before and the items held;
- `project_arrival`: a request sent, with the replies that answer it and the records that arrived after it,
  each file's first lines, so that what arrived can be set against what was asked.

Both need reach 2 (explain only), so below it the tools refuse by name (Link's own refusal). Neither
writes, commits, pushes or updates the repository: the student presses Send, and Update brings in the
client's replies. Reading only, from Project.requests.
=#

const PJ_HEAD_LINES = 6          # the first lines of a record shown, so its field names can be read
const PJ_HEAD_CHARS = 400
const PJ_REPLY_CHARS = 3000

"The first lines of a record the client released, for its field names and what a row looks like."
function pj_head(root, rel)
    p = joinpath(root, split(rel, '/')...)
    isfile(p) || return nothing
    lowercase(splitext(p)[2]) in Project.TEXT_EXTS || return nothing
    filesize(p) < 2_000_000 || return nothing
    ls = String[]
    try
        for l in eachline(p)
            push!(ls, first(l, PJ_HEAD_CHARS))
            length(ls) >= PJ_HEAD_LINES && break
        end
    catch
        return nothing
    end
    return join(ls, "\n")
end

"The project in question: the box's own, else the place's, else the one assigned most recently."
function pj_proj(ctx::Link.Ctx, args)
    d = get(ctx.focus, "draft", nothing)
    cands = (String(get(args, "proj", "")), d === nothing ? "" : String(get(d, "proj", "")),
             String(get(ctx.place, "id", "")), isdefined(@__MODULE__, :current_project) ? string(something(current_project(), "")) : "")
    for c in cands
        Project.valid_proj(c) && return c
    end
    return ""
end

pj_rules() = "The client carries at most $(Project.LIMIT) requests at a time; a third is refused until something comes back for one of " *
             "them. A request is refused when it is empty, under 12 characters, or still has a <placeholder> in it; nothing else is " *
             "judged by the dashboard. The request goes as the student's own words, confirmed on the project page, and the log keeps " *
             "it verbatim; the student sends it, never the assistant."

function pj_sent(s)
    Dict{String,Any}("file" => s.name, "asked" => s.made_at, "state" => s.state, "text" => s.text)
end

function pj_holdings(root, r)
    [Dict{String,Any}("item" => h.item, "arrived" => h.arrived,
                      "files" => [Dict{String,Any}("file" => f, "head" => pj_head(root, f)) for f in h.files]) for h in r.holdings]
end

function lt_project_draft(ctx::Link.Ctx, args)
    proj = pj_proj(ctx, args)
    isempty(proj) && return Link.failure("project_draft", ctx, "No project is in front: open a project's page in the dashboard (or give proj).")
    r = Project.requests(ctx.root, proj)
    r.ok || return Link.failure("project_draft", ctx, r.error)
    d = get(ctx.focus, "draft", nothing)
    text = d === nothing ? "" : String(get(d, "text", ""))
    a = Link.base_answer("project_draft", ctx)
    a["project"] = proj
    a["draft"] = text
    a["draft_reported"] = d !== nothing
    a["reviewing"] = d !== nothing && get(d, "reviewing", false) === true
    why = isempty(strip(text)) ? nothing : Project.unusable(text)
    a["refused_by_the_gate"] = why
    a["outstanding"] = r.outstanding
    a["limit"] = r.limit
    a["can_ask"] = r.can_ask
    a["words"] = r.words
    a["sent"] = [pj_sent(s) for s in r.sent]
    a["items_held"] = [h.item for h in r.holdings]
    a["holdings"] = pj_holdings(ctx.root, r)
    a["rules"] = pj_rules()
    a["note"] = isempty(strip(text)) ?
        "The student has typed no request yet. Nothing is sent by this tool; the student sends." :
        "Advice about the words only: whether the client would recognize what is asked for in the business's own terms. Never write or " *
        "reword the request for the student, never say what the records are for or how to use them, and send nothing: the student sends."
    return a
end

function lt_project_arrival(ctx::Link.Ctx, args)
    proj = pj_proj(ctx, args)
    isempty(proj) && return Link.failure("project_arrival", ctx, "No project is in front: open a project's page in the dashboard (or give proj).")
    r = Project.requests(ctx.root, proj)
    r.ok || return Link.failure("project_arrival", ctx, r.error)
    isempty(r.sent) && return Link.failure("project_arrival", ctx, "No request has been sent for $proj yet, so there is nothing to set an arrival against.")
    which = strip(String(get(args, "request", "")))
    s = isempty(which) || which == "latest" ? last(r.sent) :
        let m = [x for x in r.sent if occursin(which, x.name)]
            isempty(m) ? nothing : first(m)
        end
    s === nothing && return Link.failure("project_arrival", ctx, "No request of $proj has \"$which\" in its file name; the sent ones are: " *
                                          join([x.name for x in r.sent], ", ") * ".")
    made = Project.unix_of(s.made_at)
    replies = [Dict{String,Any}("file" => x.name, "arrived" => x.arrived, "text" => Link.capped(first(x.text, PJ_REPLY_CHARS)),
                                "names_this_request" => x.file in s.replies) for x in r.replies if x.file in s.replies]
    after = [h for h in r.holdings if made !== nothing && !isempty(h.arrived) && something(Project.unix_of(h.arrived), 0.0) > made]
    a = Link.base_answer("project_arrival", ctx)
    a["project"] = proj
    a["request"] = pj_sent(s)
    a["replies"] = replies
    a["arrived_after_the_request"] = [Dict{String,Any}("item" => h.item, "arrived" => h.arrived,
        "files" => [Dict{String,Any}("file" => f, "head" => pj_head(ctx.root, f)) for f in h.files]) for h in after]
    a["items_held"] = [h.item for h in r.holdings]
    a["state"] = s.state
    a["note"] = isempty(replies) && isempty(after) ?
        "Nothing has arrived for this request yet (state: $(s.state)). The client answers in their own time, possibly the next day; " *
        "that is normal. Update brings in what has been sent. Say so, and do not advise a new request on the strength of silence alone." :
        "Set what arrived against the request's own words: read the field names and what each row counts (a column may not mean what " *
        "its name suggests), check that it is what was asked for (a busy client can send the wrong records), and treat anything missing " *
        "as information: it may not exist, be costly, or not have been asked in words the client understood. Say what each record is, " *
        "never what it is for, whether the student's answer is right, or what method to use."
    return a
end

Link.register_tool!("project_draft",
    "The client project's request as typed in the project page's box and not yet sent, with what the dashboard knows around it: " *
    "whether the dashboard's weak gate would refuse it (empty, under 12 characters, a placeholder), how many requests the client " *
    "carries (two), the requests already sent with their states and the items held with each file's first lines. For advice about " *
    "the words of a request before the student sends it: whether the client would recognize it in the business's own terms. " *
    "Reads only and sends nothing: the student sends. Refused where the AI reach is below 2.",
    Link.obj(Dict{String,Any}("proj" => Dict{String,Any}("type" => "string", "description" => "proj1, proj2, ...; the project in front when omitted"))),
    lt_project_draft; needs = 2)
Link.register_tool!("project_arrival",
    "A request already sent and what arrived for it: the replies that name or quote it and the records that came after it, each " *
    "file's first lines, for checking what came against what was asked. request is part of the request file's name (the latest " *
    "when omitted). Reads only; Update brings in what the client has sent. Refused where the AI reach is below 2.",
    Link.obj(Dict{String,Any}("proj" => Dict{String,Any}("type" => "string", "description" => "proj1, proj2, ...; the project in front when omitted"),
                              "request" => Dict{String,Any}("type" => "string", "description" => "part of the request file's name; the latest when omitted"))),
    lt_project_arrival; needs = 2)

# The AI panel's guidance at the project's page (docs/panel.md, panel_guidance!), from 754's project skill.
const PJ_GUIDANCE =
    "The client project's page, at AI reach 2 or more: the student writes to the client here, and the assistant advises about the " *
    "words of the request, never about method. The student's client is not a logistics engineer: the client runs a business and " *
    "knows it by the names they use for it, what they sell, what they keep receipts for, what their staff records at the end of a " *
    "shift. A request can be technically perfect and still fail:\n\n" *
    "| The student writes | What happens |\n|---|---|\n" *
    "| \"send me all the data for the problem\" | too broad; the client is busy and will say so |\n" *
    "| \"your parameters for the customer-response coefficient\" | the client does not know these words and will say so |\n" *
    "| \"do you know roughly where your customers live, and how much they spend?\" | the client recognizes their own records and goes and gets them |\n\n" *
    "That middle row is the point: knowing what is needed is not the same as being able to ask for it, and translating one into the " *
    "other is the skill this project tests. It is not in any lecture.\n\n" *
    "Before a request is sent, read it with project_draft and say, in a few lines, which of its words the client would not " *
    "recognize and what the business calls the thing instead, if the student's own request or brief shows it. If a request comes back " *
    "not understood, the advice is to rephrase it, not to escalate it: saying the same thing louder or in more technical language moves " *
    "away from an answer. Never write or reword the request for the student: it goes in the student's own words, and the log keeps " *
    "it verbatim. The student presses Send; nothing is sent from here.\n\n" *
    "After a reply, read it with project_arrival and help check what arrived against what was asked: read the field names and what " *
    "each row counts, and do not assume a column means what its name suggests; check that it is what was asked for, since a busy " *
    "client can send the wrong records and noticing is the student's job, not the client's; if something is missing, that is " *
    "information: it may not exist, it may be costly, or it may not have been asked in a way the client understood. A reply that asks " *
    "the student something is not a refusal: it is the next step, answered with a new request. A reply that promises to look into " *
    "something is not a failure; it means the student was close, and waiting is normal. The client carries two requests at a time: two " *
    "good questions are worth more than six vague ones.\n\n" *
    "What the assistant will not do: say what a record is for (the client says what a record is, what it counts and its unit; " *
    "choosing the method is the project, and two students with identical records who choose different methods have both done the " *
    "work); say whether the student's answer is right (there is no single right answer; what is assessed is what was assumed, what " *
    "the approach does and how it was checked); or solve the problem, which is to be said plainly and returned to the project. " *
    "Where the dashboard's tools answer with facts (the request's state, what is held, what the gate refuses), give them as facts " *
    "and add no judgment of the client's side that they do not carry."
function pj_panel_guidance(c::Link.Ctx, place)
    String(get(c.place, "kind", "")) == "project" || return nothing
    c.reach.level >= 2 && return PJ_GUIDANCE * " For the project's scripts the reach's own rule applies as well: " * PANEL_REACH_GUIDANCE[c.reach.level+1]
    return PANEL_REACH_GUIDANCE[c.reach.level+1] * " At this reach project_draft and project_arrival are refused by name: give no advice about the request or what arrived."
end
panel_guidance!("project", pj_panel_guidance; ctx = true)
