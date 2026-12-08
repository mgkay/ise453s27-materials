# reach_check.jl: the course plugin's PreToolUse hook for Claude Code's own Edit, Write, MultiEdit
# and NotebookEdit (docs/panel.md, "The edit hook"). Before Claude Code changes a file, it asks the
# running ISE 453 dashboard for the file's AI reach (the course method "ise453/file_reach"); below
# reach 5 (full) it refuses the change and says why, so a reach set "off" or "explain" holds outside
# the link too. A file outside the student's course folder is not the dashboard's to decide.
#
# When the dashboard is not running, the hook applies the dashboard's rule as far as files alone
# allow (src/features/LinkUI.jl, link_script_reach). A course script's reach comes from the course's
# own copy, never from the student's working copy (the TA's trial: "#! ai: 5" in HW 1 Q1's copy):
# work/<item>/<item>-<q>.jl is <item>/<q>.jl in handouts/ or materials/ beside the course folder, or
# in the sample's course/release/; any other script, the same path in handouts/ or materials/, or in
# the sample's originals folder (in the tool's own folder). Where the copy's header sets none, the folder's default holds
# (a project 5; a homework folder and the lectures 2). The student's own script takes that default,
# which its own header may lower but never raise. A study guide's release cannot be known here (a
# file beside the script would be the student's own word), so "0 until released" counts as 0. Any
# other file takes the highest reach of the scripts beside it, as the dashboard reads it; a file
# with no course setting is let through, to Claude Code's own permission prompts.
#
# Claude Code passes the call as JSON on stdin; a refusal is JSON on stdout, exit 0. Standard
# library only.

include(joinpath(@__DIR__, "..", "link_client.jl"))

deny(why) = (println("""{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":$(jstr(why))}}"""); exit(0))

# The dashboard's own folder (the plugin is loaded from its plugin/ise453/), where the sample keeps
# course/release/ and its originals folder.
const TOOL = normpath(joinpath(@__DIR__, "..", "..", ".."))

# A script's header: its leading "#! key: value" lines (src/Link.jl, header).
function header(p)
    h = Dict{String,String}()
    isfile(p) || return h
    for line in eachline(p)
        m = match(r"^#!\s*([A-Za-z]+)\s*:\s*(.*?)\s*$", line)
        m === nothing && (startswith(line, "#") ? continue : break)
        h[lowercase(m[1])] = m[2]
    end
    return h
end

# The reach a header sets, as the dashboard reads it (src/Link.jl, reach_of), or nothing where it
# sets none.
function header_reach(h, whose)
    ai = lowercase(strip(get(h, "ai", "")))
    if !isempty(ai)
        ai in ("off", "none") && return (0, "$whose header sets AI off")
        nums = [parse(Int, x.match) for x in eachmatch(r"\d+", ai)]
        (isempty(nums) || any(n -> !(0 <= n <= 5), nums)) && return (0, "$whose AI setting (\"$ai\") cannot be read")
        return (minimum(nums), "$whose header sets AI \"$ai\"")
    end
    kind = lowercase(strip(get(h, "kind", "")))
    kind == "guide" && return (0, "a study guide's script allows no AI until its answer is released")
    kind == "agent" && return (5, "an agent question: the agent writes and runs the code")
    kind in ("foundation", "by-hand") && return (2, "a homework script in phase A: explain, never edit")
    lowercase(strip(get(h, "mode", ""))) == "in-class" && return (0, "an in-class activity allows no AI")
    return nothing
end

lower(a, b) = a === nothing ? b : b === nothing ? a : (b[1] < a[1] ? b : a)
firstfile(ps) = (i = findfirst(isfile, ps); i === nothing ? "" : ps[i])
slash(p) = replace(p, '\\' => '/')
same(a, b) = (x = rstrip(normpath(a), ['\\', '/']); y = rstrip(normpath(b), ['\\', '/']); Sys.iswindows() ? lowercase(x) == lowercase(y) : x == y)

# The course folder around a path: the nearest folder above it that holds handouts/ or materials/
# (the course's layout) or is the dashboard's own (the sample), and the path below the course
# folder's child (the student root), as the dashboard's relative path reads. nothing outside one.
function course_place(p)
    d = dirname(p)
    while true
        if isdir(joinpath(d, "handouts")) || isdir(joinpath(d, "materials")) || same(d, TOOL)
            parts = split(slash(relpath(p, d)), '/')
            length(parts) >= 2 && return (base = d, rel = join(parts[2:end], '/'), child = String(parts[1]))
        end
        u = dirname(d)
        u == d && return nothing
        d = u
    end
end

# Whether the work items are at the root of the student's folder (src/Server.jl, items_at_root; the
# hook is a standalone script and cannot load the server's, so the rule is repeated here and
# test/course_mode_test.jl holds the two to the same answers). The student's folder is ISE453/work, the
# child of the course folder: its items are at its root when the course's handouts/course.json
# holds, or when it is itself a repository with no work/ in it; otherwise (the sample's folder)
# they are under its work/.
function items_at_root(c)
    c.child == "work" || return false
    isfile(joinpath(c.base, "handouts", "course.json")) && return true
    r = joinpath(c.base, c.child)
    return ispath(joinpath(r, ".git")) && !isdir(joinpath(r, "work"))
end

# A path as the work items' folder's own ("hw1/hw1-q1.jl"), or nothing when it is not under it
# (src/Server.jl, item_rel). A stray nested work/ in the course's layout is an ordinary folder, and
# "personal/hw1/" or "notes-hw1/" is no homework in either layout.
function item_rel(c)
    items_at_root(c) && return c.rel
    return startswith(c.rel, "work/") ? c.rel[length("work/")+1:end] : nothing
end

# The folder's default (LinkUI.jl, link_default).
function folder_default(c)
    ir = item_rel(c)
    ir !== nothing && occursin(r"^proj[^/]*/", ir) && return (5, "a project: full reach all term")
    startswith(c.rel, "lectures/") && return (2, "a lecture's script in phase A: explain, never edit")
    ir !== nothing && occursin(r"^hw\d+/", ir) && return (2, "a homework script in phase A: explain, never edit")
    return nothing
end

# A work item's course script, by item and question.
item_copy(base, item, q) = firstfile([joinpath(base, "handouts", item, "$q.jl"), joinpath(base, "materials", item, "$q.jl"),
                                      joinpath(TOOL, "course", "release", item, "$q.jl")])

# A script's reach with the dashboard not running: (level, why), or nothing where nothing sets one.
function script_reach(p)
    own = header(p)
    c = course_place(p)
    c === nothing && return header_reach(own, "its")        # not in a course folder: its own header, as before
    def = folder_default(c)
    ir = item_rel(c)
    m = ir === nothing ? nothing : match(r"^([a-z0-9]+)/\1-([a-z0-9]+)\.jl$", ir)
    src = m !== nothing ? item_copy(c.base, m[1], m[2]) :
           startswith(c.rel, "lectures/") ? "" :
           firstfile(filter(x -> !same(x, p), [joinpath(c.base, "handouts", c.rel), joinpath(c.base, "materials", c.rel),
                                               joinpath(TOOL, "activities", "originals", c.rel)]))
    if !isempty(src)
        r = header_reach(header(src), "its")
        r === nothing && (r = def)
        return r === nothing ? nothing : (r[1], r[2] * ", as the course's own copy of the script says")
    end
    r = lower(def, header_reach(own, "its"))
    item, q = get(own, "item", ""), get(own, "question", get(own, "pid", ""))
    if occursin(r"^[a-z0-9]+$", item) && occursin(r"^[a-z0-9]+$", q)
        named = item_copy(c.base, item, q)
        isempty(named) || (r = lower(r, header_reach(header(named), "the course script it names: its")))
    end
    return r
end

# Any file's reach: a script's own; any other file the highest of the scripts beside it, else the
# folder's default (PanelScripts.jl, panel_file_reach).
function file_reach(p)
    endswith(lowercase(p), ".jl") && return script_reach(p)
    dir = dirname(p)
    js = isdir(dir) ? [joinpath(dir, f) for f in readdir(dir) if endswith(lowercase(f), ".jl") && isfile(joinpath(dir, f))] : String[]
    isempty(js) && return script_reach(joinpath(dir, "_.jl"))
    rs = filter(r -> r !== nothing, [script_reach(j) for j in js])
    isempty(rs) && return nothing
    return rs[argmax([r[1] for r in rs])]
end

function main()
    m = members(read(stdin, String))
    ti = members(get(m, "tool_input", "{}"))
    path = unq(get(ti, "file_path", get(ti, "notebook_path", "\"\"")))
    isempty(path) && return
    cwd = unq(get(m, "cwd", "\"\""))
    p = isabspath(path) ? path : joinpath(isempty(cwd) ? pwd() : cwd, path)
    r = ask_dashboard("ise453/file_reach", """{"path":$(jstr(p))}""")
    if r !== nothing
        get(r, "may_edit", "true") == "true" && return
        deny(unq(get(r, "message", "\"The ISE 453 dashboard keeps this file below AI reach 5: editing it is the student's.\"")))
    end
    h = file_reach(p)
    h === nothing && return
    level, why = h
    level >= 5 && return
    deny("The ISE 453 dashboard is not running, so the course's files decide: $why (AI reach $level). " *
         "Editing it needs reach 5. Leave the change to the student, or open the dashboard and ask again.")
end

main()
