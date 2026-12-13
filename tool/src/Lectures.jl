#=
Lectures: the course site's lectures, read for the site view (iteration S1, round 24 cards 2 to 4).

- The registry is the site's own sidebar (_quarto.yml): its topics and their lectures, in order.
- A lecture's page is built from its two machine-readable twins: <stem>.reading.md (the prose,
  LaTeX math, tables and captions, generated from the rendered page) and <stem>.student.jl (its
  runnable code, cell by cell). The student script is the authority for code: a julia block of
  the reading twin is replaced by the student block with the same title, and a student block the
  twin lacks (1.3's twin predates the rework) is placed in its section or example, before that
  region's first table caption, else at the region's end.
- Note 52's rule: Copy and Insert bring all a block needs, so the copy runs alone. Each block's
  defined and free names are read from the code (a scope-aware walk of Meta.parseall); a block
  takes every earlier block defining a name it uses (the latest definition; x[i] = ..., x.f = ...
  and f!(x, ...) count as redefining x), and the Setup statements it uses: a package's `using`
  only if one of its exported names is used, the apparatus include only if one of its names is,
  and the Pkg install block never (the tool runs in the course environment already).
- Cross-references use the site's own index (_site/xref-index.json), so a raw {{< xref >}}
  shortcode reads as the page does ("Ex. 4 in Lecture 1.1").
Nothing here writes under the lecture folder.
=#
module Lectures

import JSON3

slash(p) = replace(p, '\\' => '/')

# ---------- a small cache, by file and modification time ----------
const CACHE = Dict{Any,Any}()
function cached(f, key, paths...)
    stamp = Tuple(isfile(p) ? mtime(p) : 0.0 for p in paths)
    hit = get(CACHE, key, nothing)
    hit !== nothing && hit[1] == stamp && return hit[2]
    v = f()
    CACHE[key] = (stamp, v)
    return v
end

# ---------- the registry: the site's sidebar ----------
struct Lec
    id::String
    short::String
    topic::String
    dir::String
    stem::String
end

function registry(root)
    f = joinpath(root, "_quarto.yml")
    cached(("registry", root), f) do
        topics = Any[]
        lecs = Lec[]
        isfile(f) || return (topics = topics, lectures = lecs)
        lines = readlines(f)
        topic = ""
        for (i, l) in enumerate(lines)
            if (m = match(r"^\s*- section:\s*\"(.+?)\"", l)) !== nothing
                topic = m[1]
                push!(topics, (name = topic, lectures = String[]))
            elseif (m = match(r"^\s*- text:\s*\"(\d+\.\d+):\s*(.+?)\"\s*$", l)) !== nothing && !isempty(topic) && i < length(lines)
                h = match(r"^\s*href:\s*(\S+)/(\S+)\.qmd", lines[i+1])
                h === nothing && continue
                push!(lecs, Lec(m[1], m[2], topic, h[1], h[2]))
                push!(topics[end].lectures, m[1])
            end
        end
        return (topics = topics, lectures = lecs)
    end
end
lec(root, id) = (r = registry(root); i = findfirst(l -> l.id == id, r.lectures); i === nothing ? nothing : r.lectures[i])
twin_path(root, L::Lec) = joinpath(root, L.dir, L.stem * ".reading.md")
script_path(root, L::Lec) = joinpath(root, L.dir, L.stem * ".student.jl")

# The site's cross-reference index: lecture => anchor => (label, word, name).
function xindex(root)
    f = joinpath(root, "_site", "xref-index.json")
    cached(("xindex", root), f) do
        isfile(f) || return Dict{String,Any}()
        d = JSON3.read(read(f, String))
        return Dict{String,Any}(String(k) => Dict{String,Any}(String(a) => v for (a, v) in pairs(x)) for (k, x) in pairs(d))
    end
end
nbsp(s) = replace(String(s), '\u00a0' => ' ')
# A reference in the page's words: "Ex. 4 in Lecture 1.1".
function xref_words(root, lecid, anchor)
    e = get(get(xindex(root), lecid, Dict()), anchor, nothing)
    e === nothing && return "Lecture $lecid"
    return nbsp(e.label) * " in Lecture " * lecid
end
# The site's anchor for a label as the page shows it ("Table 3" -> "tbl-pizza").
function site_anchor(root, lecid, label)
    for (a, e) in get(xindex(root), lecid, Dict())
        nbsp(e.label) == label && return a
    end
    return ""
end
# Raw shortcodes, as the generator copies them into the scripts' comments (sometimes split across a
# wrapped comment line), become the page's words.
const XREF = r"\{\{<(?:\s|\n#)*xref(?:\s|\n#)+(\d+\.\d+)(?:\s|\n#)+([A-Za-z0-9_:-]+)(?:\s|\n#)*>\}\}"
function render_xrefs(root, text)
    replace(text, XREF => s -> (m = match(XREF, s); xref_words(root, m[1], m[2])))
end

# ---------- the student script: cells and blocks ----------
const HEAD = r"^##(?!#)\s?(.*)$"
const CBLOCK = r"^#\s*Code block (\d+):\s*(.*?)\s*$"
const CBTRAIL = r"#\s*Code block (\d+):\s*(.*?)\s*$"
const MODEL = r"^#\s*Model:\s*(.*?)\s*$"
const SECLINE = r"^#\s*Sec\.\s*(\d+)\.\s*(.*?)\s*$"
const DISPLAY = "# Shown in the lecture only, so not run here."

mutable struct Block
    id::String           # "b3" (Code block 3), "m-<name>" (a model rung), "setup"
    kind::Symbol         # :code, :model, :display, :setup
    n::Int               # the code block's number (0 otherwise)
    title::String
    cell::String         # the cell's header: "Example 5: Pizza delivery time"
    cellkind::Symbol     # :setup, :sec, :example, :model, :other
    sec::Int
    sectitle::String
    example::String      # "5", "1(a)": the example in force, in an example cell
    statement::String    # the example's statement, in the page's words
    code::String
    line::Int            # its first line in the student script
    defs::Set{Symbol}
    free::Set{Symbol}
    pkgs::Vector{Symbol} # packages its own `using` lines load
    intro::String        # the sentence that introduces it on the page
end

slug(s) = lowercase(replace(strip(s), r"[^A-Za-z0-9]+" => "-"))

function parse_script(root, path)
    lines = readlines(path)
    heads = [i for (i, l) in enumerate(lines) if occursin(HEAD, l)]
    blocks = Block[]
    sec, sectitle = 0, ""
    seen = Set{String}()
    for (k, h) in enumerate(heads)
        last = k < length(heads) ? heads[k+1] - 1 : length(lines)
        # A section line just above the next header belongs to that header, not to this cell.
        while last > h && (isempty(strip(lines[last])) || occursin(SECLINE, lines[last]))
            last -= 1
        end
        # The section in force: this cell's own header, or a section line just above it.
        j = h - 1
        while j > 0 && (isempty(strip(lines[j])) || occursin(SECLINE, lines[j]))
            (m = match(SECLINE, lines[j])) !== nothing && ((sec, sectitle) = (parse(Int, m[1]), m[2]))
            j -= 1
        end
        cell = String(match(HEAD, lines[h])[1])
        if (m = match(r"^Sec\.\s*(\d+)\.\s*(.*)$", cell)) !== nothing
            sec, sectitle = parse(Int, m[1]), String(m[2])
        end
        kind = cell == "Setup" ? :setup : startswith(cell, "Sec.") ? :sec : startswith(cell, "Example") ? :example :
               startswith(cell, "Model") ? :model : :other
        example = kind === :example ? String(something(match(r"^Example\s+(\d+(?:\([a-z]\))?)", cell), (; captures = [""])).captures[1]) : ""
        body = lines[h+1:last]
        if kind === :setup
            code = strip(join(body, "\n"), '\n')
            push!(blocks, Block("setup", :setup, 0, "Setup", cell, kind, 0, "", "", "", code, h + 1,
                                Set{Symbol}(), Set{Symbol}(), Symbol[], ""))
            continue
        end
        # The example's statement: the comment lines before the first block.
        starts = Int[]
        for (i, l) in enumerate(body)
            (occursin(CBLOCK, l) || occursin(MODEL, l) || (!startswith(lstrip(l), "#") && occursin(CBTRAIL, l))) && push!(starts, i)
        end
        stmt = String[]
        upto = isempty(starts) ? length(body) : starts[1] - 1
        for i in 1:upto
            l = body[i]
            startswith(l, "#") ? push!(stmt, replace(l, r"^#\s?" => "")) : break
        end
        statement = render_xrefs(root, replace(join(stmt, "\n"), r"\s*\n\s*" => " "))
        if isempty(starts)     # code with no block line (not expected): one unnamed block
            any(l -> !isempty(strip(l)) && !startswith(lstrip(l), "#"), body) || continue
            starts = [findfirst(l -> !isempty(strip(l)) && !startswith(lstrip(l), "#"), body)]
        else
            # Code before the cell's first block line (2.5's Sec. 5 opens with its figures' code)
            # is an unnamed block of its own, not dropped (S2e).
            k0 = findfirst(l -> !isempty(strip(l)) && !startswith(lstrip(l), "#"), body[1:starts[1]-1])
            k0 === nothing || pushfirst!(starts, k0)
        end
        for (q, s) in enumerate(starts)
            e = q < length(starts) ? starts[q+1] - 1 : length(body)
            seg = body[s:e]
            while !isempty(seg) && isempty(strip(seg[end])); pop!(seg); end
            l1 = body[s]
            n, title, bkind = 0, "", :code
            if (m = match(CBLOCK, l1)) !== nothing || (m = match(CBTRAIL, l1)) !== nothing
                n, title = parse(Int, m[1]), String(m[2])
            elseif (m = match(MODEL, l1)) !== nothing
                title, bkind = String(m[1]), :model
            else
                title = cell
            end
            length(seg) > 1 && strip(seg[2]) == DISPLAY && (bkind = :display)
            id = bkind === :model ? "m-" * slug(title) : n > 0 ? "b$n" : "c$(h + s)"
            while id in seen; id *= "x"; end
            push!(seen, id)
            code = join(seg, "\n")
            push!(blocks, Block(id, bkind, n, title, cell, kind, sec, sectitle, example, statement, code, h + s,
                                Set{Symbol}(), Set{Symbol}(), Symbol[], ""))
        end
    end
    for b in blocks
        b.kind in (:code, :model) || continue
        r = scan(b.code)
        b.defs, b.free, b.pkgs = r.defs, r.free, r.pkgs
    end
    return blocks
end

# ---------- names: what a piece of code defines, and what it reads before defining ----------
# A walk of the parsed code, by Julia's scope rules as far as they matter here: functions, let,
# comprehensions and generators are hard scopes (every name assigned in them is theirs); a
# top-level for, while or try is the REPL's soft scope (assigning a name the code already
# defined, or read first, is the global; anything else stays in the loop).
mutable struct Names
    defs::Set{Symbol}
    free::Set{Symbol}
    pkgs::Vector{Symbol}
    provides::Set{Symbol}   # names an explicit `using X: a, b` or `import X` brings in
end

const SKIP = Set([:end, :begin, :nothing, :true, :false, :ccall])
const UPDATE = Set([:+=, :-=, :*=, :/=, :^=, :÷=, :%=, :.+=, :.-=, :.*=, :./=, :.^=, :.=, :|=, :&=, :<<=, :>>=])

function scan(code::AbstractString)
    N = Names(Set{Symbol}(), Set{Symbol}(), Symbol[], Set{Symbol}())
    ex = try
        Meta.parseall(code)
    catch
        return (defs = N.defs, free = N.free, pkgs = N.pkgs, ok = false)
    end
    for a in ex.args
        a isa LineNumberNode && continue
        walk!(N, a, Set{Symbol}[], true)
    end
    union!(N.defs, N.provides)
    return (defs = N.defs, free = N.free, pkgs = N.pkgs, ok = true)
end

islocal(scopes, s) = any(sc -> s in sc, scopes)
function use!(N, s::Symbol, scopes)
    s in SKIP && return
    islocal(scopes, s) || s in N.defs || push!(N.free, s)
end
# Define a name: in the innermost hard scope if there is one; at the top (soft) level, a global.
function def!(N, s::Symbol, scopes, top)
    if isempty(scopes)
        push!(N.defs, s)
    elseif top          # soft scope: the global only if the code already has it
        (s in N.defs || s in N.free) ? push!(N.defs, s) : push!(scopes[end], s)
    else
        push!(scopes[end], s)
    end
end

# Every name assigned anywhere inside a hard scope (a function body, a let): its locals.
function assigned_in(ex, out = Set{Symbol}())
    ex isa Expr || return out
    if ex.head in (:(=),) || ex.head in UPDATE
        lhs_names(ex.args[1], out)
    elseif ex.head === :local
        for a in ex.args; lhs_names(a isa Expr && a.head === :(=) ? a.args[1] : a, out); end
    elseif ex.head === :for
        spec = ex.args[1]
        for it in (Meta.isexpr(spec, :block) ? spec.args : [spec])
            Meta.isexpr(it, :(=)) && lhs_names(it.args[1], out)
        end
    end
    ex.head in (:function, :->, :quote) && return out
    for a in ex.args; assigned_in(a, out); end
    return out
end
function lhs_names(x, out)
    if x isa Symbol
        push!(out, x)
    elseif x isa Expr
        if x.head in (:tuple, :parameters)
            for a in x.args; lhs_names(a, out); end
        elseif x.head === :(::)
            lhs_names(x.args[1], out)
        elseif x.head === :(=)            # a named destructuring piece
            lhs_names(x.args[1], out)
        end
    end
    return out
end

function argnames(x, out = Set{Symbol}())
    if x isa Symbol
        push!(out, x)
    elseif x isa Expr
        h = x.head
        if h in (:tuple, :parameters, :block)
            for a in x.args; argnames(a, out); end
        elseif h === :(::)
            length(x.args) == 2 ? argnames(x.args[1], out) : nothing
        elseif h === :kw || h === :(=)
            argnames(x.args[1], out)
        elseif h === :...
            argnames(x.args[1], out)
        elseif h === :call      # a function's signature: its name is not an argument
            for a in x.args[2:end]; argnames(a, out); end
        elseif h === :where
            argnames(x.args[1], out)
            for a in x.args[2:end]; argnames(a isa Expr && a.head === :<: ? a.args[1] : a, out); end
        end
    end
    return out
end
fname(sig) = sig isa Symbol ? sig :
             Meta.isexpr(sig, :where) ? fname(sig.args[1]) :
             Meta.isexpr(sig, :(::)) ? fname(sig.args[1]) :
             Meta.isexpr(sig, :call) ? (sig.args[1] isa Symbol ? sig.args[1] :
                                        Meta.isexpr(sig.args[1], :curly) ? sig.args[1].args[1] : nothing) : nothing
# Defaults and types in a signature are read where the function is defined.
function sigdefaults!(N, sig, scopes, top)
    sig isa Expr || return
    for a in (Meta.isexpr(sig, :call) ? sig.args[2:end] : sig.args)
        if Meta.isexpr(a, :kw) || (Meta.isexpr(a, :(=)) && !Meta.isexpr(sig, :call))
            walk!(N, a.args[2], scopes, top)
        elseif Meta.isexpr(a, :(::)) && length(a.args) == 2
            walk!(N, a.args[2], scopes, top)
        elseif Meta.isexpr(a, :parameters)
            sigdefaults!(N, a, scopes, top)
        end
    end
end

function fundef!(N, sig, body, scopes, top)
    f = fname(sig)
    f isa Symbol && def!(N, f, scopes, top && isempty(scopes))
    sigdefaults!(N, Meta.isexpr(sig, :where) ? sig.args[1] : sig, scopes, top)
    inner = union(argnames(sig), assigned_in(body))
    f isa Symbol && push!(inner, f)
    walk!(N, body, [scopes; [inner]], false)
end

function walk!(N, ex, scopes, top)
    if ex isa Symbol
        use!(N, ex, scopes)
        return
    end
    ex isa Expr || return
    h, a = ex.head, ex.args
    if h === :(=)
        lhs = a[1]
        if Meta.isexpr(lhs, :call) || Meta.isexpr(lhs, :where) || (Meta.isexpr(lhs, :(::)) && Meta.isexpr(lhs.args[1], :call))
            fundef!(N, lhs, a[2], scopes, top)        # f(x) = ...
        else
            walk!(N, a[2], scopes, top)
            assign!(N, lhs, scopes, top)
        end
    elseif h in UPDATE
        lhs = a[1]
        walk!(N, a[2], scopes, top)
        if lhs isa Symbol
            use!(N, lhs, scopes)
            def!(N, lhs, scopes, top)
        else
            assign!(N, lhs, scopes, top)
        end
    elseif h === :function
        length(a) == 1 ? (fname(a[1]) isa Symbol && def!(N, fname(a[1]), scopes, top)) : fundef!(N, a[1], a[2], scopes, top)
    elseif h === :->
        inner = union(argnames(a[1]), assigned_in(a[2]))
        walk!(N, a[2], [scopes; [inner]], false)
    elseif h === :do
        walk!(N, a[1], scopes, top)
        walk!(N, a[2], scopes, top)
    elseif h === :let
        inner = Set{Symbol}()
        sc = [scopes; [inner]]
        binds = Meta.isexpr(a[1], :block) ? a[1].args : [a[1]]
        for b in binds
            b isa LineNumberNode && continue
            if Meta.isexpr(b, :(=))
                walk!(N, b.args[2], sc, false)
                lhs_names(b.args[1], inner)
            elseif b isa Symbol
                push!(inner, b)
            end
        end
        union!(inner, assigned_in(a[2]))
        walk!(N, a[2], sc, false)
    elseif h === :for || h === :while
        loopv = Set{Symbol}()
        if h === :for
            spec = a[1]
            for it in (Meta.isexpr(spec, :block) ? spec.args : [spec])
                it isa LineNumberNode && continue
                Meta.isexpr(it, :(=)) || continue
                walk!(N, it.args[2], scopes, top)
                lhs_names(it.args[1], loopv)
            end
        else
            walk!(N, a[1], scopes, top)
        end
        if top
            walk!(N, a[2], [scopes; [loopv]], true)       # the REPL's soft scope
        else
            union!(loopv, assigned_in(a[2]))
            walk!(N, a[2], [scopes; [loopv]], false)
        end
    elseif h in (:comprehension, :typed_comprehension, :generator, :flatten)
        gen!(N, ex, scopes)
    elseif h === :try
        walk!(N, a[1], scopes, top)
        if length(a) >= 3
            cv = a[2] isa Symbol ? Set([a[2]]) : Set{Symbol}()
            walk!(N, a[3], [scopes; [cv]], top)
        end
        length(a) >= 4 && walk!(N, a[4], scopes, top)
    elseif h === :macrocall
        a[1] isa Symbol && use!(N, a[1], scopes)
        Meta.isexpr(a[1], :.) && walk!(N, a[1].args[1], scopes, top)
        for x in a[2:end]; walk!(N, x, scopes, top); end
    elseif h === :.
        if length(a) == 2 && a[2] isa QuoteNode
            walk!(N, a[1], scopes, top)            # x.field
        else
            for x in a; walk!(N, x, scopes, top); end    # f.(args)
        end
    elseif h === :call
        for x in a
            if Meta.isexpr(x, :kw)
                walk!(N, x.args[2], scopes, top)
            elseif Meta.isexpr(x, :parameters)
                for p in x.args; walk!(N, Meta.isexpr(p, :kw) ? p.args[2] : p, scopes, top); end
            else
                walk!(N, x, scopes, top)
            end
        end
        # f!(x, ...) at the top changes x: a later block reading x needs this one.
        f = a[1]
        fs = f isa Symbol ? f : Meta.isexpr(f, :.) && f.args[end] isa QuoteNode ? f.args[end].value : nothing
        if fs isa Symbol && endswith(string(fs), "!") && length(a) >= 2
            x = findfirst(y -> y isa Symbol, a[2:end])
            x !== nothing && x == 1 && (isempty(scopes) || (top && !islocal(scopes, a[2]))) && push!(N.defs, a[2])
        end
    elseif h === :tuple || h === :parameters
        for x in a
            if Meta.isexpr(x, :(=)) && x.args[1] isa Symbol     # a named tuple's field
                walk!(N, x.args[2], scopes, top)
            elseif Meta.isexpr(x, :kw)
                walk!(N, x.args[2], scopes, top)
            else
                walk!(N, x, scopes, top)
            end
        end
    elseif h === :using || h === :import
        usings!(N, ex)
    elseif h === :const || h === :global
        for x in a
            if Meta.isexpr(x, :(=))
                walk!(N, x.args[2], scopes, top)
                lhs_names(x.args[1], N.defs)
            elseif x isa Symbol
                push!(N.defs, x)
            else
                walk!(N, x, scopes, top)
            end
        end
    elseif h === :local
        for x in a
            if Meta.isexpr(x, :(=))
                walk!(N, x.args[2], scopes, top)
                isempty(scopes) || lhs_names(x.args[1], scopes[end])
            elseif x isa Symbol && !isempty(scopes)
                push!(scopes[end], x)
            end
        end
    elseif h === :struct
        name = a[2] isa Symbol ? a[2] : Meta.isexpr(a[2], :curly) ? a[2].args[1] :
               Meta.isexpr(a[2], :<:) ? (a[2].args[1] isa Symbol ? a[2].args[1] : a[2].args[1].args[1]) : nothing
        name isa Symbol && push!(N.defs, name)
    elseif h in (:abstract, :primitive)
        x = a[1]
        while x isa Expr; x = x.args[1]; end
        x isa Symbol && push!(N.defs, x)
    elseif h === :module
        a[2] isa Symbol && push!(N.defs, a[2])
    elseif h in (:quote, :inert, :meta, :line)
        return
    elseif h === :kw
        walk!(N, a[2], scopes, top)
    else
        for x in a; walk!(N, x, scopes, top); end
    end
end

# The left of an assignment: names defined; x[i] = and x.f = read x and, at the top, change it.
function assign!(N, lhs, scopes, top)
    if lhs isa Symbol
        def!(N, lhs, scopes, top)
    elseif Meta.isexpr(lhs, :ref) || Meta.isexpr(lhs, :.)
        for x in lhs.args
            x isa QuoteNode && continue
            walk!(N, x, scopes, top)
        end
        base = lhs.args[1]
        while Meta.isexpr(base, :ref) || (Meta.isexpr(base, :.) && length(base.args) == 2); base = base.args[1]; end
        base isa Symbol && (isempty(scopes) || (top && !islocal(scopes, base))) && push!(N.defs, base)
    elseif Meta.isexpr(lhs, :tuple) || Meta.isexpr(lhs, :parameters)
        for x in lhs.args; assign!(N, Meta.isexpr(x, :(=)) ? x.args[1] : x, scopes, top); end
    elseif Meta.isexpr(lhs, :(::))
        walk!(N, lhs.args[2], scopes, top)
        assign!(N, lhs.args[1], scopes, top)
    else
        walk!(N, lhs, scopes, top)
    end
end

function gen!(N, ex, scopes)
    if ex.head in (:comprehension, :flatten)
        for x in ex.args; walk!(N, x, scopes, false); end
        return
    elseif ex.head === :typed_comprehension
        walk!(N, ex.args[1], scopes, false)
        for x in ex.args[2:end]; walk!(N, x, scopes, false); end
        return
    end
    # (:generator, body, iter...) where an iter is var = range, or (:filter, cond, iters...)
    inner = Set{Symbol}()
    sc = [scopes; [inner]]
    iters = ex.args[2:end]
    conds = Any[]
    flat = Any[]
    for it in iters
        if Meta.isexpr(it, :filter)
            push!(conds, it.args[1])
            append!(flat, it.args[2:end])
        else
            push!(flat, it)
        end
    end
    for it in flat
        if Meta.isexpr(it, :(=))
            walk!(N, it.args[2], sc, false)
            lhs_names(it.args[1], inner)
        else
            walk!(N, it, sc, false)
        end
    end
    union!(inner, assigned_in(ex.args[1]))
    for c in conds; walk!(N, c, sc, false); end
    walk!(N, ex.args[1], sc, false)
end

function usings!(N, ex)
    for p in ex.args
        if Meta.isexpr(p, :(:))           # using X: a, b
            for q in p.args[2:end]
                Meta.isexpr(q, :.) && push!(N.provides, q.args[end])
                Meta.isexpr(q, :as) && push!(N.provides, q.args[2])
            end
            Meta.isexpr(p.args[1], :.) && push!(N.provides, p.args[1].args[end])
        elseif Meta.isexpr(p, :.)
            m = p.args[end]
            m isa Symbol || continue
            m === :. && continue
            ex.head === :using ? push!(N.pkgs, m) : push!(N.provides, m)
            push!(N.provides, m)
        elseif Meta.isexpr(p, :as)
            Meta.isexpr(p.args[1], :.) && push!(N.provides, p.args[2])
        end
    end
end

# ---------- the Setup cell, statement by statement ----------
struct SetupStmt
    text::String
    kind::Symbol            # :pkg (never taken), :apparatus, :using, :stmt
    pkgs::Vector{Symbol}
    defs::Set{Symbol}
    free::Set{Symbol}
end

function setup_statements(code)
    out = SetupStmt[]
    pos = 1
    n = ncodeunits(code)
    while pos <= n
        ex, nxt = try
            Meta.parse(code, pos; greedy = true, raise = false)
        catch
            break
        end
        ex === nothing && break
        text = strip(code[pos:prevind(code, nxt)], '\n')
        pos = nxt
        isempty(strip(text)) && continue
        if Meta.isexpr(ex, :import) && occursin("Pkg", string(ex)) && !occursin(",", string(ex))
            push!(out, SetupStmt(text, :pkg, Symbol[], Set{Symbol}(), Set{Symbol}()))
        elseif occursin("Pkg.activate", text) || occursin("Pkg.instantiate", text)
            push!(out, SetupStmt(text, :pkg, Symbol[], Set{Symbol}(), Set{Symbol}()))
        elseif occursin("apparatus.jl", text)
            push!(out, SetupStmt(text, :apparatus, Symbol[], Set{Symbol}(), Set{Symbol}()))
        elseif Meta.isexpr(ex, :using) && all(p -> Meta.isexpr(p, :.), ex.args)
            push!(out, SetupStmt(text, :using, [p.args[end] for p in ex.args], Set{Symbol}(), Set{Symbol}()))
        else
            r = scan(text)
            push!(out, SetupStmt(text, :stmt, r.pkgs, r.defs, r.free))
        end
    end
    return out
end

# The apparatus's top-level names.
function apparatus_names(root)
    f = joinpath(root, "_common", "julia", "apparatus.jl")
    cached(("apparatus", root), f) do
        isfile(f) ? scan(read(f, String)).defs : Set{Symbol}()
    end
end

# ---------- packages' exported names, from the course environment, cached ----------
const EXPORTS = Dict{Symbol,Set{Symbol}}()
# A function whose every method a package extension defines (Logjam's makemap, which GeoMakie's
# loading brings): the packages that trigger the extension, which a copy using it must load.
const EXTNEEDS = Dict{Symbol,Vector{Symbol}}()
const EXPORTS_LOCK = ReentrantLock()
exports_file(cachedir) = joinpath(cachedir, "exports-v2.json")
function load_exports!(cachedir)
    f = exports_file(cachedir)
    isfile(f) || return
    try
        d = JSON3.read(read(f, String))
        for (k, v) in pairs(d.exports); EXPORTS[Symbol(k)] = Set(Symbol.(v)); end
        for (k, v) in pairs(d.extneeds); EXTNEEDS[Symbol(k)] = Symbol.(v); end
    catch
    end
end
# Asks a Julia in the course environment for each package's exported names; cached in run/.
function ensure_exports!(pkgs, env, cachedir)
    lock(EXPORTS_LOCK) do
        isempty(EXPORTS) && load_exports!(cachedir)
        need = [p for p in unique(pkgs) if !haskey(EXPORTS, p)]
        isempty(need) && return
        julia = joinpath(Sys.BINDIR, Base.julia_exename())
        list = join(string.(need), ", ")
        prog = """
            using $list; import JSON3, TOML
            ms = [$(join(":" .* string.(need), ", "))]
            ex = Dict(string(m) => string.(names(getfield(Main, m))) for m in ms)
            xn = Dict{String,Vector{String}}()
            for m in ms
                mod = getfield(Main, m); pd = pkgdir(mod)
                (pd === nothing || !isfile(joinpath(pd, "Project.toml"))) && continue
                for (e, deps) in get(TOML.parsefile(joinpath(pd, "Project.toml")), "extensions", Dict{String,Any}())
                    em = Base.get_extension(mod, Symbol(e)); em === nothing && continue
                    for n in names(mod)
                        isdefined(mod, n) || continue
                        f = getfield(mod, n); f isa Function || continue
                        mt = methods(f); isempty(mt) && continue
                        all(x -> x.module === em, mt) && (xn[string(n)] = deps isa String ? [deps] : String.(deps))
                    end
                end
            end
            print("\x1eEXPORTS:", JSON3.write(Dict("exports" => ex, "extneeds" => xn)))
            """
        sep = Sys.iswindows() ? ";" : ":"
        cmd = addenv(Cmd(`$julia --startup-file=no --project=$env -e $prog`; windows_hide = true), "JULIA_LOAD_PATH" => "@$(sep)@stdlib")
        out = try
            read(cmd, String)
        catch
            ""
        end
        i = findlast("\x1eEXPORTS:", out)
        if i === nothing
            for p in need; EXPORTS[p] = Set{Symbol}(); end      # unknown: never satisfies a name
        else
            d = JSON3.read(out[last(i)+1:end])
            for (k, v) in pairs(d.exports); EXPORTS[Symbol(k)] = Set(Symbol.(v)); end
            for (k, v) in pairs(d.extneeds); EXTNEEDS[Symbol(k)] = Symbol.(v); end
            mkpath(cachedir)
            write(exports_file(cachedir), JSON3.write(Dict("exports" => Dict(string(k) => string.(collect(v)) for (k, v) in EXPORTS),
                                                           "extneeds" => Dict(string(k) => string.(v) for (k, v) in EXTNEEDS))))
        end
    end
end
provided(p::Symbol) = union(get(EXPORTS, p, Set{Symbol}()), Set([p]))

# The course package a name comes from, for a run that stopped on it (his test of S2d: a figure's
# code pasted under a Setup without `using CairoMakie`): of several, the one most lectures load.
function package_for(root, cachedir, s::Symbol)
    lock(EXPORTS_LOCK) do
        isempty(EXPORTS) && load_exports!(cachedir)
    end
    ps = sort([p for (p, ns) in EXPORTS if s in ns])
    length(ps) <= 1 && return isempty(ps) ? nothing : ps[1]
    n = Dict(p => 0 for p in ps)
    if !isempty(root)
        for L in registry(root).lectures, p in lecture_packages(root, L)
            haskey(n, p) && (n[p] += 1)
        end
    end
    return first(sort(ps; by = p -> -n[p]))
end

# Every package a lecture's scripts load (its Setup and its blocks).
function lecture_packages(root, L)
    bs = blocks(root, L)
    out = Symbol[]
    for b in bs
        if b.kind === :setup
            for s in setup_statements(b.code); append!(out, s.pkgs); end
        else
            append!(out, b.pkgs)
        end
    end
    return unique(out)
end

# ---------- the lecture: its blocks, and its page ----------
function blocks(root, L::Lec)
    p = script_path(root, L)
    isfile(p) || return Block[]
    tw = twin_path(root, L)
    cached(("blocks", root, L.id), p, joinpath(root, "_site", "xref-index.json"), tw) do
        bs = parse_script(root, p)
        isfile(tw) ? split_figures(bs, read(tw, String)) : bs
    end
end

# ---------- the lectures a student's script draws on (My scripts; his test of S2d) ----------
# A script uses a lecture's code when it holds a copy's trace line ("## From Lecture 2.5, ..."),
# names it in its header (#! lecture: 2.2), or has three code lines of at least 24 characters
# found in that lecture's student script and no other's (code pasted from the site's own copy
# button, or typed from the page). Read silently: nothing is asked of the student.
keyline(l) = (s = replace(strip(l), r"\s+" => " "); length(s) >= 24 && !startswith(s, "#") ? s : nothing)
function line_index(root)
    reg = registry(root)
    paths = [script_path(root, L) for L in reg.lectures if isfile(script_path(root, L))]
    cached(("lineindex", root), paths...) do
        ix = Dict{String,String}()
        for L in reg.lectures
            p = script_path(root, L)
            isfile(p) || continue
            for l in eachline(p)
                k = keyline(l)
                k === nothing || (ix[k] = get(ix, k, L.id) == L.id ? L.id : "")
            end
        end
        ix
    end
end
function lectures_used(root, text)
    ids = Set{String}()
    for m in eachmatch(r"(?m)^##?\s*From Lecture (\d+\.\d+)", text); push!(ids, m[1]); end
    for m in eachmatch(r"(?m)^#!\s*lecture:\s*(\d+\.\d+)", text); push!(ids, m[1]); end
    ix = line_index(root)
    n = Dict{String,Int}()
    for l in split(text, '\n')
        k = keyline(l)
        k === nothing && continue
        id = get(ix, k, "")
        isempty(id) || (n[id] = get(n, id, 0) + 1)
    end
    for (id, c) in n
        c >= 3 && push!(ids, id)
    end
    return sort(collect(ids); by = s -> parse.(Int, split(s, '.')))
end

# ---------- a figure's own code (round 2, card 3; his test of S2d) ----------
# On the page, the code that draws a figure (or builds a table) is folded under "Show the code
# ..."; in the student script it runs on from the code block before it (Code block 2, then the
# four maps of 2.5's Sec. 3) or is a cell of its own (2.5's Sec. 1). Each folded listing of the
# reading twin becomes a block of its own, "the code for Fig. 4", cut from the block that holds
# it by its lines, so the page gives it Run and Copy like any other block, and a copy of it brings
# what it needs (2.5's figures need `using CairoMakie` for colorant"..."). A listing not found in
# the script (a twin older than its script) is left as it is: folded, without buttons.
const FOLD = r"^Show the code\b"
function folded_listings(text)
    cs = twin_chunks(text)
    out = Any[]
    for (k, c) in enumerate(cs)
        (c.t === :fence && c.lang == "julia" && k > 1 && cs[k-1].t === :md && occursin(FOLD, strip(cs[k-1].text))) || continue
        what = ""
        for j in k+1:min(k + 3, length(cs))
            cs[j].t === :md || continue
            m = match(r"^(Figure|Table)\s+(\d+)", strip(cs[j].text))
            m === nothing || (what = (m[1] == "Figure" ? "Fig. " : "Table ") * m[2])
            break
        end
        push!(out, (lines = [rstrip(l) for l in split(c.text, '\n') if !isempty(strip(l))], what = what))
    end
    return out
end
# Where `want` runs, line for line, in `have` (both without blank lines), at or after `from`.
function findrun(have, want, from)
    n = length(want)
    for s in from:length(have)-n+1
        all(k -> have[s+k-1][2] == want[k], 1:n) && return s
    end
    return nothing
end
function split_figures(bs::Vector{Block}, text)
    fl = folded_listings(text)
    isempty(fl) && return bs
    cuts = Dict{Int,Vector{Any}}()      # block index => (first line, last line, what), in its code
    j, after = 1, 1
    for f in fl
        # Its opening comments may be the cell's statement in the script, outside the block.
        k1 = findfirst(l -> !startswith(lstrip(l), "#"), f.lines)
        k1 === nothing && continue
        for i in j:length(bs)
            bs[i].kind === :code || continue
            have = [(k, rstrip(l)) for (k, l) in enumerate(split(bs[i].code, '\n')) if !isempty(strip(l))]
            want = f.lines
            s = findrun(have, want, i == j ? after : 1)
            s === nothing && k1 > 1 && (want = f.lines[k1:end]; s = findrun(have, want, i == j ? after : 1))
            s === nothing && continue
            # matched without its opening comments: they lead its code, as on the page
            lead = length(want) < length(f.lines) ? f.lines[1:k1-1] : String[]
            push!(get!(cuts, i, Any[]), (have[s][1], have[s+length(want)-1][1], f.what, lead))
            j, after = i, s + length(want)
            break
        end
    end
    isempty(cuts) && return bs
    out = Block[]
    seen = Set(b.id for b in bs)
    uid(s) = (while s in seen; s *= "x"; end; push!(seen, s); s)
    piece(b, id, kind, title, ls, at) = (r = scan(join(ls, "\n"));
        Block(id, kind, kind === :figure ? 0 : b.n, title, b.cell, b.cellkind, b.sec, b.sectitle, b.example,
              b.statement, join(ls, "\n"), b.line + at - 1, r.defs, r.free, r.pkgs, ""))
    for (i, b) in enumerate(bs)
        cs = get(cuts, i, nothing)
        cs === nothing && (push!(out, b); continue)
        lines = split(b.code, '\n')
        cur, rest = 1, 0
        # The code around it keeps the block's own name first (what the page shows as Code block 2).
        own(ls, at) = (push!(out, piece(b, rest == 0 ? b.id : uid(b.id * "-$rest"), b.kind, b.title, ls, at)); rest += 1)
        f1 = findfirst(l -> !isempty(strip(l)), lines)
        for (a, z, what, lead) in cs
            pre = lines[cur:a-1]
            any(l -> !isempty(strip(l)), pre) && own(pre, cur)
            if a == f1 && b.n > 0
                # The fold opens with the block's own "# Code block 5:" line: the page folds that
                # numbered block itself (2.2's surface plot), which keeps its name and number.
                own(vcat(lead, lines[a:z]), a)
            else
                id = isempty(what) ? "f-$(b.line + a - 1)" : lowercase(replace(what, r"[^A-Za-z0-9]+" => ""))
                push!(out, piece(b, uid(id), :figure, what, vcat(lead, lines[a:z]), a))
            end
            cur = z + 1
        end
        post = lines[cur:end]
        # what follows the last figure, unless only comments (the next cell's heading lines)
        any(l -> !isempty(strip(l)) && !startswith(lstrip(l), "#"), post) && own(post, cur)
    end
    return out
end

# ---------- note 52: what a block needs, so its copy runs alone ----------
# `ids` the blocks wanted (in page order); `ran` blocks and Setup statements already run in the
# session the code goes to (the lecture page's own), which are left out.
function assemble(root, L::Lec, ids; ran = String[], env = "", cachedir = "")
    bs = blocks(root, L)
    idx = Dict(b.id => i for (i, b) in enumerate(bs))
    want = sort([idx[i] for i in ids if haskey(idx, i)])
    isempty(want) && return (ok = false, reason = "No such block in lecture $(L.id).")
    setupb = findfirst(b -> b.kind === :setup, bs)
    stmts = setupb === nothing ? SetupStmt[] : setup_statements(bs[setupb].code)
    allpk = unique(vcat([s.pkgs for s in stmts]..., [b.pkgs for b in bs]...))
    isempty(env) || ensure_exports!(allpk, env, cachedir)
    take = Set(want)
    need = Set{Symbol}()
    # A block's free names are those it reads before defining, so they stand even when it also
    # defines them (x[i] = ... reads x); only its own `using` lines answer them.
    pk(b) = union(Set{Symbol}(), [provided(p) for p in b.pkgs]...)
    # A package a block loads itself (2.7's linear program: `using JuMP, HiGHS`) is no reason to
    # bring that block when the Setup loads the package too: the Setup's line answers it (S2).
    setup_pkgs = Set{Symbol}(vcat(Symbol[], [s.pkgs for s in stmts if s.kind === :using]...))
    pdefs(b) = setdiff(b.defs, intersect(Set(b.pkgs), setup_pkgs))
    # Latest first: a wanted block answers what later wanted blocks need; an earlier block that
    # defines a needed name comes, with what it needs in turn.
    for i in reverse(1:maximum(want))
        b = bs[i]
        b.kind in (:code, :model, :figure) || continue
        (i in take || !isempty(intersect(pdefs(b), need))) || continue
        push!(take, i)
        setdiff!(need, b.defs)
        union!(need, setdiff(b.free, pk(b)))
    end
    # The Setup statements: definitions first, then the apparatus, then each package.
    stake = Set{Int}()
    for (k, s) in Iterators.reverse(collect(enumerate(stmts)))
        s.kind === :stmt || continue
        if !isempty(intersect(s.defs, need))
            push!(stake, k)
            setdiff!(need, s.defs)
            union!(need, setdiff(s.free, union(Set{Symbol}(), [provided(p) for p in s.pkgs]...)))
        end
    end
    for (k, s) in enumerate(stmts)
        s.kind === :apparatus && !isempty(intersect(apparatus_names(root), need)) && (push!(stake, k); setdiff!(need, apparatus_names(root)))
    end
    usepk = Dict{Int,Vector{Symbol}}()
    for (k, s) in enumerate(stmts)
        s.kind === :using || continue
        # In the line's order, each package only for what an earlier one leaves (colorant"..." is
        # CairoMakie's and GeoMakie's both: CairoMakie alone answers it; S2e).
        got = Symbol[]
        for p in s.pkgs
            isempty(intersect(provided(p), need)) && continue
            push!(got, p)
            setdiff!(need, provided(p))
        end
        isempty(got) || (usepk[k] = got)
    end
    # A function a package extension defines needs the extension's trigger packages loaded too
    # (makemap draws only once GeoMakie is loaded), from the Setup line that loads them.
    used = union(Set{Symbol}(), [bs[i].free for i in take]...)
    for (fn, trig) in EXTNEEDS
        fn in used || continue
        for t in trig
            (any(t in v for v in values(usepk)) || any(t in bs[i].pkgs for i in take)) && continue
            k = findfirst(s -> s.kind === :using && t in s.pkgs, stmts)
            k === nothing || push!(get!(usepk, k, Symbol[]), t)
        end
    end
    taken_pkgs = Set(vcat(values(usepk)...))
    # A statement that only acts on a package being loaded (CairoMakie.activate!(...)) comes with it.
    for (k, s) in enumerate(stmts)
        s.kind === :stmt && isempty(s.defs) && !isempty(intersect(s.free, taken_pkgs)) && push!(stake, k)
    end
    # Leave out what the session has already run.
    ranset = Set(ran)
    parts = String[]
    ranout = String[]
    for (k, s) in enumerate(stmts)
        key = "setup:$k"
        if haskey(usepk, k)
            # per package, so a later copy needing another package of the same line still loads it
            pk = [p for p in usepk[k] if !("$key:$p" in ranset)]
            isempty(pk) || push!(parts, "using " * join(string.(pk), ", "))
            for p in pk; push!(ranout, "$key:$p"); end
        elseif k in stake
            key in ranset || (push!(parts, s.text); push!(ranout, key))
        end
    end
    lecdir = slash(joinpath(root, L.dir))
    prereq = String[]
    for i in sort(collect(take))
        b = bs[i]
        b.id in ranset && continue
        push!(ranout, b.id)
        i in want || push!(prereq, label(b))
        # The lecture's data folder by its full path, so the copy runs from any folder: "data/..."
        # and a bare "data" (cache_dir = "data", as 4.2's street maps are read).
        code = replace(b.code, r"\"data/" => "\"" * lecdir * "/data/", r"\"data\"" => "\"" * lecdir * "/data\"")
        code = render_xrefs(root, code)
        push!(parts, code)
    end
    # Names still open that Julia itself does not define: a sign the copy may not run alone.
    open_ = sort([string(s) for s in need if !(isdefined(Base, s) || isdefined(Core, s)) &&
                  (Base.isidentifier(s) || startswith(string(s), "@"))])
    return (ok = true, code = join(parts, "\n"), blocks = [bs[i].id for i in sort(collect(take))], ran = ranout,
            prereq = prereq, unresolved = open_)
end

label(b::Block) = b.kind === :model ? "Model: " * b.title : b.kind === :figure ? "the code for " * (isempty(b.title) ? "a figure" : b.title) :
                  b.n > 0 ? "Code block $(b.n)" : b.cell

# The code a student copies or inserts: a trace line, the example's statement as comments, then
# the assembled code. It runs alone. The trace line is a cell line (##), so pasted or inserted the
# copy is a cell of its own, with its Run button, here and in VS Code (his test of S2d: a new
# cell had to be made by hand); it also names the lecture, which My scripts reads.
function snippet(root, L::Lec, ids; env = "", cachedir = "")
    a = assemble(root, L, ids; env, cachedir)
    a.ok || return a
    bs = blocks(root, L)
    b1 = bs[findfirst(b -> b.id == ids[1], bs)]
    what = b1.kind === :figure ? label(b1) : b1.cellkind in (:example, :model) ? b1.cell : label(b1) * (b1.n > 0 ? ": " * b1.title : "")
    head = ["## From Lecture $(L.id), " * what]
    if !isempty(a.prereq)
        append!(head, wrapc("with what it needs from the lecture (" * join(a.prereq, ", ") * "), so it runs alone"))
    end
    if b1.cellkind === :example && b1.kind !== :figure && !isempty(b1.statement)
        # inline math reads as plain text in a comment ("$m$ delivery drivers" as "m delivery drivers")
        append!(head, wrapc(replace(b1.statement, r"\$([^$\n]{1,40})\$" => s"\1")))
    end
    return (ok = true, code = join(vcat(head, [a.code]), "\n") * "\n", blocks = a.blocks, prereq = a.prereq,
            unresolved = a.unresolved, label = "Lecture $(L.id), " * what)
end
function wrapc(text; width = 76)
    out = String[]
    line = "#"
    for w in split(text)
        if length(line) + 1 + length(w) > width && line != "#"
            push!(out, line)
            line = "#"
        end
        line *= " " * w
    end
    line == "#" || push!(out, line)
    return out
end

# ---------- the page: the reading twin merged with the student script ----------
# Chunks of the twin: paragraphs (blank-line separated), fenced code, display math.
function twin_chunks(text)
    lines = split(replace(text, "\r\n" => "\n"), "\n")
    out = Any[]
    para = String[]
    flush!() = (isempty(para) || push!(out, (t = :md, text = join(para, "\n"))); empty!(para))
    i = 1
    while i <= length(lines)
        l = lines[i]
        if startswith(l, "```")
            flush!()
            lang = strip(l[4:end])
            j = i + 1
            while j <= length(lines) && !startswith(lines[j], "```"); j += 1; end
            push!(out, (t = :fence, lang = String(lang), text = join(lines[i+1:min(j-1, end)], "\n")))
            i = j + 1
            continue
        elseif strip(l) == "\$\$" || (startswith(strip(l), "\$\$") && !endswith(strip(l)[3:end], "\$\$"))
            flush!()
            j = i + 1
            while j <= length(lines) && !endswith(strip(lines[j]), "\$\$"); j += 1; end
            push!(out, (t = :math, text = join(lines[i:min(j, end)], "\n")))
            i = j + 1
            continue
        elseif isempty(strip(l))
            flush!()
        else
            push!(para, l)
        end
        i += 1
    end
    flush!()
    return out
end

normtitle(s) = lowercase(replace(String(s), r"[^\p{L}\p{N}]+" => " ")) |> strip

function page(root, L::Lec; siteurl = "")
    tp = twin_path(root, L)
    sp = script_path(root, L)
    cached(("page", root, L.id, siteurl), tp, sp, joinpath(root, "_site", "xref-index.json")) do
        build_page(root, L, siteurl)
    end
end

function build_page(root, L::Lec, siteurl)
    text = isfile(twin_path(root, L)) ? read(twin_path(root, L), String) : ""
    bs = blocks(root, L)
    # By title; blocks that share a title (4.3's "production, then demand", 5.3's "the routes on a
    # map") are told apart by number: a twin block takes the one of its number, else the next unplaced.
    byname = Dict{String,Vector{Block}}()
    for b in bs
        b.kind === :setup && continue
        push!(get!(byname, normtitle(b.title) * "|" * string(b.kind === :model), Block[]), b)
    end
    segs = Any[]
    title = "Lecture $(L.id)"
    sec, ex = 0, ""
    skipnext = false
    placed = Set{String}()
    intro_done = false
    for c in twin_chunks(text)
        if c.t === :fence
            if c.lang == "julia"
                l1 = first(split(c.text, "\n"))
                # A one-line block carries its header as a trailing comment ("yᵒ  # Code block 10: inventory"),
                # as parse_script reads it in the script.
                m = match(CBLOCK, l1)
                m === nothing && !startswith(lstrip(l1), "#") && (m = match(CBTRAIL, l1))
                mm = match(MODEL, l1)
                key = m !== nothing ? normtitle(m[2]) * "|false" : mm !== nothing ? normtitle(mm[1]) * "|true" : ""
                cands = [x for x in get(byname, key, Block[]) if !(x.id in placed)]
                i = isempty(cands) ? nothing : something(findfirst(x -> m !== nothing && x.n == parse(Int, m[1]), cands), 1)
                b = i === nothing ? nothing : cands[i]
                if b !== nothing
                    push!(placed, b.id)
                    push!(segs, (t = "code", block = b.id, sec = sec, ex = ex))
                else
                    push!(segs, (t = "static", lang = "julia", text = c.text, sec = sec, ex = ex))
                end
            elseif c.lang == "text" && !isempty(segs) && segs[end].t in ("code", "static")
                push!(segs, (t = "output", text = c.text, sec = sec, ex = ex))
            else
                push!(segs, (t = "static", lang = c.lang, text = c.text, sec = sec, ex = ex))
            end
            continue
        end
        if c.t === :math
            tag = match(r"\\tag\{(\d+)\}", c.text)
            push!(segs, (t = "math", text = c.text, id = tag === nothing ? "" : "eq-" * tag[1], sec = sec, ex = ex))
            continue
        end
        s = strip(c.text)
        startswith(s, "*Generated by") && continue
        if skipnext
            skipnext = false
            continue
        end
        if (m = match(r"^# (.+)$", s)) !== nothing && sec == 0 && !intro_done
            title = String(m[1])
            intro_done = true
            continue
        end
        if s == "Companion script"
            skipnext = true
            continue
        end
        startswith(s, "ISE 754: Logistics Engineering") && continue
        if (m = match(r"^## (\d+)\.\s*(.+)$", s)) !== nothing
            sec, ex = parse(Int, m[1]), ""
            push!(segs, (t = "h2", n = sec, text = String(m[2]), id = "sec-$sec", sec = sec, ex = ex))
        elseif (m = match(r"^## (.+)$", s)) !== nothing
            sec, ex = 99, ""
            push!(segs, (t = "h2", n = 0, text = String(m[1]), id = slug(m[1]), sec = sec, ex = ex))
        elseif (m = match(r"^### (.+)$", s)) !== nothing
            ex = ""
            push!(segs, (t = "h3", text = String(m[1]), id = "sec-$sec-" * slug(m[1]), sec = sec, ex = ex))
        elseif (m = match(r"^Example (\d+(?:\([a-z]\))?):\s*(.*)$", s)) !== nothing && !occursin('\n', s)
            ex = String(m[1])
            anchor = "example-" * replace(ex, r"\(([a-z])\)" => s"-\1")
            push!(segs, (t = "example", n = ex, text = String(m[2]), id = "ex-" * replace(ex, r"\(([a-z])\)" => s"-\1"),
                         site = isempty(siteurl) ? "" : siteurl * "#" * anchor, sec = sec, ex = ex))
        elseif (m = match(r"^Model (\d+)( implementation)?:\s*(.*)$", s)) !== nothing && !occursin('\n', s)
            ex = ""
            impl = m[2] !== nothing
            a = site_anchor(root, L.id, "Model " * m[1])
            push!(segs, (t = impl ? "modelimpl" : "model", n = String(m[1]), text = String(m[3]),
                         id = impl ? "mdl-$(m[1])-impl" : "mdl-$(m[1])",
                         site = isempty(siteurl) || isempty(a) ? "" : siteurl * "#" * a, sec = sec, ex = ex))
        elseif (m = match(r"^(Figure|Table) (\d+):\s*(.*)$"s, s)) !== nothing
            word = m[1] == "Figure" ? "Fig." : "Table"
            a = site_anchor(root, L.id, word * " " * m[2])
            push!(segs, (t = "caption", kind = String(m[1]), n = String(m[2]), text = String(m[3]),
                         id = (m[1] == "Figure" ? "fig-" : "tbl-") * m[2],
                         site = isempty(siteurl) ? "" : siteurl * (isempty(a) ? "" : "#" * a), sec = sec, ex = ex))
        else
            push!(segs, (t = "md", text = String(c.text), sec = sec, ex = ex))
        end
    end
    # Student blocks the twin lacks: in their region, before its first table caption, else at its end.
    for b in bs
        (b.kind in (:setup, :figure) || b.id in placed) && continue     # a figure's code: the twin's own listing
        lo, hi = region(segs, b)
        at = hi
        for k in lo:hi-1
            segs[k].t == "caption" && segs[k].kind == "Table" && (at = k; break)
        end
        # after any block already put before the same anchor, so script order holds
        insert!(segs, at, (t = "code", block = b.id, sec = b.sec, ex = b.example, placed = true))
        push!(placed, b.id)
    end
    # Each block's introducing sentence: the page's sentence just before it.
    for (k, s) in enumerate(segs)
        s.t == "code" || continue
        b = bs[findfirst(x -> x.id == s.block, bs)]
        b.intro = intro_before(segs, k, b)
    end
    outline = (sections = [(id = s.id, n = s.n, text = s.text) for s in segs if s.t == "h2" && s.n != 0],
               models = [(id = s.id, n = s.n, text = s.text) for s in segs if s.t == "model"],
               examples = [(id = s.id, n = s.n, text = s.text) for s in segs if s.t == "example"])
    return (title = title, segments = segs, outline = outline)
end

# Where a block belongs: its example's span, else its section's.
function region(segs, b::Block)
    n = length(segs) + 1
    if b.cellkind === :example && !isempty(b.example)
        for target in (b.example, replace(b.example, r"\([a-z]\)" => ""))
            k = findfirst(s -> s.t == "example" && s.n == target, segs)
            k === nothing && continue
            e = findnext(s -> s.t in ("example", "model", "h2", "h3"), segs, k + 1)
            return (k + 1, e === nothing ? n : e)
        end
    end
    if b.kind === :model
        k = findfirst(s -> s.t == "modelimpl" && normtitle(s.text) == normtitle(b.title), segs)
        k === nothing && (k = findfirst(s -> s.t == "model" && normtitle(s.text) == normtitle(b.title), segs))
        k !== nothing && return (k + 1, k + 1)
    end
    k = findfirst(s -> s.t == "h2" && s.n == b.sec, segs)
    k === nothing && return (n, n)
    e = findnext(s -> s.t == "h2", segs, k + 1)
    return (k + 1, e === nothing ? n : e)
end

# A paragraph's last sentence; an abbreviation ("Sec. 4", "ed.", "A. M.") does not end one.
const ABBREV = r"(?:\b(?:Sec|Secs|Eq|Eqs|Ex|Fig|Figs|ed|eds|vs|al|No|Vol|pp|cf|approx|e\.g|i\.e)|\b[A-Z])\.$"
function last_sentence(t)
    parts = String.(split(t, r"(?<=[.:?])\s+(?=[A-Z(])"))
    k = length(parts)
    while k > 1 && occursin(ABBREV, parts[k-1])
        parts[k-1] = parts[k-1] * " " * parts[k]
        k -= 1
    end
    return parts[k]
end

function intro_before(segs, k, b)
    for j in k-1:-1:max(1, k - 8)
        s = segs[j]
        s.t in ("output", "code", "static", "caption", "math", "model", "modelimpl") && continue
        if s.t in ("example", "h2", "h3")
            return b.cellkind === :example && !isempty(b.statement) ? b.statement : ""
        end
        if s.t == "md"
            t = replace(strip(s.text), r"\s+" => " ")
            # a model's return and assumptions lines are its spec, not the sentence introducing it
            occursin(r"^(return:|assumptions:|\([a-z]\) )", t) && continue
            # a citation ("see A. M. Law ..., 2nd ed. (McGraw-Hill, 1991), Sec. 8.2.1") introduces nothing
            occursin(r"\(\D{0,60}\b(1[89]|20)\d\d\)", t) && continue
            startswith(t, "|") && return ""
            last = last_sentence(t)
            return length(last) > 300 ? last[1:prevind(last, 300)] * "…" : last
        end
    end
    return b.cellkind === :example ? b.statement : ""
end

# What the Lectures tab lists, by section, in page order: each example (its blocks together), each
# model, and each code block of a section's own.
function entries(root, L::Lec)
    pg = page(root, L)          # sets each block's introducing sentence
    bs = blocks(root, L)
    out = Any[]
    seen = Dict{String,Int}()
    for b in bs
        b.kind in (:code, :model) || continue
        key = b.cellkind === :example ? "ex:" * b.example : b.kind === :model ? b.id : b.id
        if haskey(seen, key)
            push!(out[seen[key]].blocks, b.id)
            continue
        end
        kind = b.cellkind === :example ? "example" : b.kind === :model ? "model" : "block"
        mname = String(strip(replace(b.cell, r"^Model:\s*" => "")))
        mseg = kind == "model" ? findfirst(s -> s.t == "model" && normtitle(s.text) == normtitle(mname), pg.segments) : nothing
        lab = kind == "example" ? "Example " * b.example : kind == "model" ? (mseg === nothing ? "Model" : "Model " * pg.segments[mseg].n) : "Code block $(b.n)"
        ttl = kind == "example" ? String(strip(replace(b.cell, r"^Example\s+\S+?:\s*" => ""))) : kind == "model" ? mname : b.title
        push!(out, (key = key, kind = kind, label = lab, title = ttl, sec = b.sec, sectitle = b.sectitle,
                    blocks = [b.id], intro = kind == "example" && !isempty(b.statement) ? b.statement : b.intro,
                    anchor = kind == "example" ? "ex-" * replace(b.example, r"\(([a-z])\)" => s"-\1") :
                             mseg !== nothing ? pg.segments[mseg].id : "blk-" * b.id))
        seen[key] = length(out)
    end
    return out
end

end # module
