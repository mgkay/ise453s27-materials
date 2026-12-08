# Render-time apparatus helpers for the ISE 754 lecture meta-panels.
#
# `logjam_fns` regenerates the "New Logjam functions used" panel from the
# live docstrings on every render, so it can never fall out of date and
# needs no per-lecture curation. It pulls the one-line summary from each
# function's *primary* docstring (the scalar / keyword signature), skipping
# Logjam's struct-form `(sh, tr)` overload docstrings — which by convention
# open with "Struct-form overload of …".
#
# Included once per lecture from the hidden setup chunk:
#     include("../_common/julia/apparatus.jl")
# and called from an `#| output: asis` chunk inside the panel:
#     logjam_fns(:maxpayld, :rate_ltl, :prt)

_apparatus_raw(ds) = try; join(string.(ds.text)); catch; ""; end

# First prose PARAGRAPH of a docstring: skip the indented signature block and
# any leading blank lines, then take every line up to the next blank one and
# join them with spaces.
#
# WHY A PARAGRAPH AND NOT A LINE (2026-09-04). This read the first *line*, and
# a docstring whose summary sentence wraps therefore reached the panel cut off
# mid-clause. Three of the thirty-one functions declared across the course were
# affected: `wcentroid` ended at "corrected for", `ala` at "among `m`
# weighted", and `dgca` at "between new-facility/point set `X` and". Two of
# those are in lectures already delivered, and nothing detected it, because a
# truncated summary is still a plausible-looking bullet.
#
# The paragraph is the docstring's own summary unit -- Julia's convention puts
# the one-sentence summary in the first paragraph and the detail after a blank
# line -- so this reads what the author meant by "the summary" rather than what
# happened to fit on one line. Fixing a wrapping docstring instead would leave
# the trap for the next long one.
function _apparatus_firstprose(s::AbstractString)
    lines = split(s, '\n')
    i = 1
    while i <= length(lines) && (startswith(lines[i], "    ") || isempty(strip(lines[i])))
        i += 1
    end
    j = i
    while j <= length(lines) && !isempty(strip(lines[j]))
        j += 1
    end
    return i <= length(lines) ? strip(join(strip.(lines[i:j - 1]), " ")) : ""
end

"""
    docline(M, name) -> String

One-line summary from the primary docstring of `name` in module `M`,
skipping Logjam's struct-form overload docstrings. Returns "" if absent.
"""
function docline(M::Module, name::Symbol)
    md = Base.Docs.meta(M)
    b = Base.Docs.Binding(M, name)
    haskey(md, b) || return ""
    for sig in md[b].order
        fp = _apparatus_firstprose(_apparatus_raw(md[b].docs[sig]))
        startswith(fp, "Struct-form overload") && continue
        return fp
    end
    return ""
end

"""
    logjam_fns(names...)

Print (for an `#| output: asis` chunk) a Markdown bullet list of the named
Logjam functions, each with its primary-docstring one-liner.
"""
function logjam_fns(names::Symbol...)
    for n in names
        println("- `", n, "`: ", docline(Logjam, n))
    end
end

"""
    docparams(M, name) -> String

The `# Arguments` bullets from the primary docstring of `name` in module `M`,
as Markdown, or "" if the docstring has no such section.

WHY THIS EXISTS (instructor, 2026-09-01). An implementation rung backed by an
imported Logjam export can only show the bare handle -- `ufladd` -- since there
is no definition to display. That leaves "just a bunch of variables": the
formulation above states the model in set notation, `kᵢ` and `C = (cᵢⱼ)`, and
nothing connects those to the `k`, `C`, `y`, `p` the function actually takes.
The keywords are worse, appearing ONLY in the implementation.

Read LIVE from the loaded module at render, exactly as `docline` is, so it
cannot drift from the pinned Logjam. That is the whole argument for generating
this rather than writing it by hand once per rung.

Arguments only, deliberately: `# Returns` repeats across the UFL family almost
verbatim and the rung's own signature comment already names what comes back.
"""
function docparams(M::Module, name::Symbol)
    md = Base.Docs.meta(M)
    b = Base.Docs.Binding(M, name)
    haskey(md, b) || return ""
    for sig in md[b].order
        raw = _apparatus_raw(md[b].docs[sig])
        startswith(_apparatus_firstprose(raw), "Struct-form overload") && continue
        i = findfirst("# Arguments", raw)
        i === nothing && continue
        rest = raw[(last(i) + 1):end]
        j = findfirst(r"\n#+ ", rest)          # the next section heading, if any
        body = j === nothing ? rest : rest[1:(first(j) - 1)]
        return strip(body)
    end
    return ""
end

"""
    docassumes(M, name) -> String

The `# Assumes` bullets from the primary docstring of `name` in module `M`, as
Markdown, or "" if the docstring has no such section.

WHY (CR 66, ruled 2026-12-04; Logjam v0.3.3). A model's concept states its
assumptions, and its implementation either checks each one or tags the line that
builds it in. A Logjam rung shows no code, so neither could reach the student
until v0.3.3 gave each export a lecture shows as a rung an `# Assumes` section in
Logjam's own words, with no lecture letters. The rung prints it, read live like
`# Arguments`, and the lecture supplies only the letters (`logjam_rung`'s
`assumes`).
"""
function docassumes(M::Module, name::Symbol)
    md = Base.Docs.meta(M)
    b = Base.Docs.Binding(M, name)
    haskey(md, b) || return ""
    for sig in md[b].order
        raw = _apparatus_raw(md[b].docs[sig])
        startswith(_apparatus_firstprose(raw), "Struct-form overload") && continue
        i = findfirst(r"(?m)^# Assumes[ \t]*$", raw)
        i === nothing && continue
        rest = raw[(last(i) + 1):end]
        j = findfirst(r"\n#+ ", rest)          # the next section heading, if any
        body = j === nothing ? rest : rest[1:(first(j) - 1)]
        return strip(body)
    end
    return ""
end

"""
    logjam_sig(M, name) -> String

The call form of `name` as `(args; keywords)`, read from its first method.

Derived, not typed. The hand-written signature comments this replaces were wrong
about `pmedian` within a day of being written, because they were copied from the
working-copy source while the PINNED package is what renders.
"""
function logjam_sig(M::Module, name::Symbol; keywords::Bool = true)
    args = String.(Base.method_argnames(_primary_method(M, name))[2:end])
    filter!(a -> !startswith(a, "#"), args)
    kws = keywords ? logjam_kwargs(M, name) : String[]
    return "(" * join(args, ", ") * (isempty(kws) ? "" : "; " * join(kws, ", ")) * ")"
end

"""
    logjam_kwargs(M, name) -> Vector{String}

The keyword names of `name`, which is also what tells a rung's parameter list
which docstring bullets are optional.
"""
function logjam_kwargs(M::Module, name::Symbol)
    kws = String.(Base.kwarg_decl(_primary_method(M, name)))
    return filter(k -> !endswith(k, "..."), kws)
end

"""
    _primary_method(M, name) -> Method

The method the rung's parameters describe: the one its PRIMARY docstring (the first
that is not a struct-form overload, as `docparams` reads) documents, so the signature
line and the parameter list above it are about the same method. `first(methods(f))`
when the docstring names no method.

Why (ISE453-dev, 2026-11-30, under Logjam v0.3.2): this used to be `first(methods(f))`
alone, which is method-table order, not docstring order. While each export had one
documented method the two agreed. v0.3.x documents a second method for `twoopt` and
`ala`, and the rungs then printed `twoopt # (R, C)` under the parameters `r` and
`rTCh`, and `ala # (n, alloc, P; rng)` under `X0`, `w`, `P` and nine keywords.
"""
function _primary_method(M::Module, name::Symbol)
    f = getfield(M, name)
    md = Base.Docs.meta(M)
    b = Base.Docs.Binding(M, name)
    if haskey(md, b)
        for sig in md[b].order
            raw = _apparatus_raw(md[b].docs[sig])
            startswith(_apparatus_firstprose(raw), "Struct-form overload") && continue
            sig === Union{} && break
            m = try
                which(f, sig)
            catch
                nothing
            end
            m === nothing || return m
            break
        end
    end
    return first(methods(f))
end

"""
    logjam_ret(M, name) -> String

The returned form of `name`, taken from the first `# Returns` bullet of its
docstring -- e.g. `(y, TC, W)`.

Instructor, 2026-09-01: "keep the input argument to output argument on the last
line ... currently nothing shows what the output arguments come from the
functions." Derived like everything else in a rung, so `y, TC, W` is the
docstring's own naming rather than a guess, and it cannot drift.
"""
function logjam_ret(M::Module, name::Symbol)
    md = Base.Docs.meta(M)
    b = Base.Docs.Binding(M, name)
    haskey(md, b) || return ""
    for sig in md[b].order
        raw = _apparatus_raw(md[b].docs[sig])
        startswith(_apparatus_firstprose(raw), "Struct-form overload") && continue
        i = findfirst("# Returns", raw)
        i === nothing && continue
        m = match(r"-\s*`([^`]+)`", raw[(last(i) + 1):end])
        return m === nothing ? "" : m.captures[1]
    end
    return ""
end

"""
    logjam_rung(name, title; assumes = nothing)

Print (for an `#| output: asis` chunk) a COMPLETE implementation rung as one
fenced Julia block: the model title, the parameter definitions as comments, the
export's `# Assumes` bullets as comments, and the bare handle with its derived
signature.

One block rather than two (instructor, 2026-09-01), so the rung reads as a single
piece of code rather than as a comment box sitting above a separate handle.
Nothing here executes: a rung shows apparatus, and the docstring lookup already
proves the binding exists -- an unknown name yields no parameters at all.

`assumes` pairs the concept's assumptions with Logjam's bullets (CR 66): one entry
per `# Assumes` bullet, in order, either the concept's letter or letters (`"(a)"`,
`"(a), (b)"`), printed beside the bullet as `# assumption (a)`, or `nothing` for a
bullet no concept assumption matches. Its length must equal the bullet count, so
a re-pin that adds, drops or reorders a bullet fails the render instead of moving
a letter onto the wrong line. Without `assumes` the bullets print untagged.
"""
function logjam_rung(name::Symbol, title::AbstractString;
                     width::Int = 74, keywords::Bool = true,
                     assumes::Union{Nothing, AbstractVector} = nothing)
    # `keywords = false` FOR A PROCEDURE'S FIRST PRESENTATION (instructor,
    # 2026-09-01): "the initial one and then the modified one are identical.
    # That's confusing ... when you first present it, not include the two optional
    # keywords. That would make the second one actually different." ADD and
    # Modified ADD are one export, so with every parameter shown both rungs
    # rendered the same line and the second looked like a duplicate. A rung should
    # show what its own formulation describes: plain ADD takes `(k, C)`, and the
    # warm start and the cap arrive with the modified formulation that introduces
    # them.
    skip = keywords ? String[] : logjam_kwargs(Logjam, name)
    tags = _assume_tags(name, assumes)               # checked before printing
    println("```julia")
    println("# Model: ", title)
    _logjam_param_comments(name; width = width, skip = skip)
    _logjam_assume_comments(name, tags; width = width)
    ret = logjam_ret(Logjam, name)
    sigline = rpad(String(name), 10) * " # " *
              logjam_sig(Logjam, name; keywords = keywords) *
              (isempty(ret) ? "" : " -> " * ret)
    foreach(println, _wrap_sig(sigline, width))
    println("```")
    return nothing
end

# A SIGNATURE LINE WRAPS LIKE THE PARAMETERS ABOVE IT (ISE453-dev, 2026-11-30). Logjam
# v0.3.x gave `ala` nine keywords, and 2.3's rung line ran to 85 characters, past the
# code column (check_code_fit). Break after a ", " at or before `width`, and indent each
# continuation as a comment under the opening parenthesis, so it reads as one signature.
function _wrap_sig(line::AbstractString, width::Int)
    length(line) <= width && return [String(line)]
    p = findfirst('(', line)
    p === nothing && return [String(line)]
    pad = " "^(10) * " #" * " "^(textwidth(line[1:p]) - 12)
    out = String[]
    rest = String(line)
    while length(rest) > width
        cut = findlast(", ", first(rest, width))
        cut === nothing && break
        push!(out, rest[1:first(cut)])               # keep the comma
        rest = pad * lstrip(rest[(last(cut) + 1):end])
    end
    push!(out, rest)
    return out
end

function _logjam_param_comments(name::Symbol; width::Int = 74,
                                skip::Vector{String} = String[])
    body = docparams(Logjam, name)
    isempty(body) && return nothing
    # AS JULIA COMMENTS, INSIDE THE SHADED RUNG (instructor, 2026-09-01: "They
    # should be part of the shaded model section. These can be comments in
    # Julia."). A rung is a code block, so the parameter definitions belong in it
    # rather than in a disclosure beneath it -- but they still have to be
    # GENERATED, or they drift from the pinned Logjam the moment a docstring
    # changes. Printing from an `output: asis` chunk gives both.
    for s in _doc_bullets(body)
        nm = strip(first(split(s, ":")))
        nm in skip && continue                          # an optional not shown here
        line = "#"
        for w in split(s)
            if length(line) + 1 + length(w) > width
                println(line); line = "#    " * w      # continuation, indented
            else
                line *= " " * w
            end
        end
        println(line)
    end
    return nothing
end

# The bullets of a docstring section, each joined onto one line and read as plain
# text. JOIN EACH BULLET FIRST. A docstring bullet may run over several lines, and
# treating every line as its own bullet mangles the long ones -- `ala`'s `alloc`
# came out as three comments, two of them starting mid-sentence with no name. Only
# a line beginning "- " starts a new bullet.
function _doc_bullets(body::AbstractString)
    bullets = String[]
    for b in split(body, "\n")
        s = strip(b)
        isempty(s) && continue
        if startswith(s, "-") || isempty(bullets)
            push!(bullets, s)
        else
            bullets[end] *= " " * s
        end
    end
    out = String[]
    for s in bullets
        s = replace(s, r"^-\s*" => "", "`" => "")      # bullet and code ticks
        # A Documenter cross-reference reads as the plain name in a comment: v0.3.x
        # docstrings write `[dists](@ref)`, which the rung printed as markup
        # (ISE453-dev, 2026-11-30). Bold markers likewise, and a Markdown-escaped
        # dollar: `minTLC`'s "(unit value, \$/ton)" printed its backslash (12/04, the
        # migration list's K13-1 note).
        s = replace(s, r"\[([^\]]+)\]\(@ref\)" => s"\1", "**" => "", "\\\$" => "\$")
        push!(out, s)
    end
    return out
end

# The comment each `# Assumes` bullet carries, checked against the bullets the
# pinned docstring has: "" for an untagged bullet. An entry is `nothing` or the
# concept's letters, "(a)" or "(a), (b)".
function _assume_tags(name::Symbol, assumes)
    n = length(_doc_bullets(docassumes(Logjam, name)))
    assumes === nothing && return fill("", n)
    length(assumes) == n || error("logjam_rung(:$name): `assumes` has " *
        "$(length(assumes)) entries, but the pinned docstring's `# Assumes` has " *
        "$n bullets; match each bullet again, in order.")
    tags = String[]
    for a in assumes
        if a === nothing
            push!(tags, "")
        elseif a isa AbstractString && occursin(r"^\([a-z]\)(, \([a-z]\))*$", a)
            push!(tags, (occursin(",", a) ? "# assumptions " : "# assumption ") * a)
        else
            error("logjam_rung(:$name): an `assumes` entry is `nothing` or the " *
                  "concept's letters, \"(a)\" or \"(a), (b)\"; got $(repr(a)).")
        end
    end
    return tags
end

# THE ASSUMES BULLETS AS COMMENTS, after the parameters (CR 66). A tagged bullet
# wraps short enough that its tag fits at the right of its first line, where the
# ruled illustration put it (Assumption Checks Rulings, `assume-r2/logjam`).
function _logjam_assume_comments(name::Symbol, tags::Vector{String}; width::Int = 74)
    bullets = _doc_bullets(docassumes(Logjam, name))
    isempty(bullets) && return nothing
    println("# Assumes:")
    for (s, tag) in zip(bullets, tags)
        w = isempty(tag) ? width : width - length(tag) - 2
        lines = String[]
        line = "# -"
        for word in split(s)
            if length(line) + 1 + length(word) > w
                push!(lines, line); line = "#   " * word  # continuation, indented
            else
                line *= " " * word
            end
        end
        push!(lines, line)
        isempty(tag) || (lines[1] = rpad(lines[1], width - length(tag)) * tag)
        foreach(println, lines)
    end
    return nothing
end

"""
    mdtable(headers, rows; align, caption, label, colwidths)

Print (for an `#| output: asis` chunk) a Markdown table from already-
formatted string cells, with an optional cross-referenceable caption.

Use this for a table whose generating code is **hidden** (`#| echo: false`):
the hidden Julia keeps the numbers reproducible-on-edit, while Markdown gives
clean output — no DataFrame type-row or index column, real math in cells and
caption, and `--:` column alignment. When the generating code is **visible**,
show a `DataFrame` (or Logjam's `prt`) instead, so a student reading the code
can reproduce the result; the DataFrame's extra chrome is worth it only then.

`headers` and each element of `rows` are vectors of strings; `align` is a
per-column vector of `:l` / `:c` / `:r` (default all `:r`). `colwidths`, if
given, is a per-column vector of relative widths emitted as Quarto's
`tbl-colwidths` (e.g. `[40, 12, 12, 12, 12, 12]` to widen a long label column
and shrink the rest so the table fits). A `\$` in a cell or caption must be
escaped (`\\\$`) in the Julia source so it is not interpolated.
"""
function mdtable(headers, rows; align=nothing, caption="", label="", colwidths=nothing)
    al = align === nothing ? fill(:r, length(headers)) : align
    sep(a) = a === :l ? ":---" : a === :c ? ":---:" : "---:"
    println("| ", join(headers, " | "), " |")
    println("| ", join(sep.(al), " | "), " |")
    for r in rows
        println("| ", join(r, " | "), " |")
    end
    if !isempty(caption) || !isempty(label)
        attrs = String[]
        isempty(label) || push!(attrs, "#$label")
        colwidths === nothing ||
            push!(attrs, "tbl-colwidths=\"[" * join(colwidths, ",") * "]\"")
        println()
        print(": ", caption)
        isempty(attrs) || print(" {", join(attrs, " "), "}")
        println()
    end
    return nothing
end

nothing
