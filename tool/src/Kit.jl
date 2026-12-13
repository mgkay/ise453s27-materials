#=
Kit: the course kit, prototype 3. Standard library only, so it loads anywhere: inside the
tool's worker, or in a plain Julia REPL:

    include("src/Kit.jl")
    Kit.run("path/to/a-script.jl")

It runs a script, or one cell of it, one top-level line at a time and reports each computed
line's value (a line ending in a semicolon stays quiet, MATLAB's rule; a line that only writes
data down shows nothing, since its value is on the line); it explains an error in plain words;
it lists the variables a run left behind; and it carries its own version of Logjam's `prt`
(the Logjam requests L1 and L2, docs/plans/ise453-stack-plan-logjam-requests.md in ISE453-dev),
whose table the tool shows as a table.

An activity file:

    #! title: ...                header lines: title, errors (simple | both | julia),
    #! blocks: x-blocks.jl       the blocks file, the problem text, the lecture script
    ## A cell title              a cell runs from its `##` line to the next
    #? A: availability A         a choice: a pointer row; its options are in the blocks file
    #?> (b)                      the pick, written under the pointer by the tool
    ...the chosen code...
    #?<

A blocks file:

    ## A: the prompt             one section per choice, named by the pointer's id
    # (a)                        each option, plain code, until the next `# (x)` or `##`
    A = ...
=#
module Kit

import REPL, Base64

# ---------- activity header and cells ----------
function header(src::AbstractString)
    opts = Dict{String,String}()
    for line in split(src, '\n')
        m = match(r"^#!\s*([A-Za-z]+)\s*:\s*(.*?)\s*$", line)
        m === nothing && (startswith(line, "#") ? continue : break)
        opts[lowercase(m[1])] = m[2]
    end
    return opts
end

"""
    results_names(src) -> [name]

The names a script's `#! results: a, b` header line lists, in order and without repeats; empty when
the line is absent. A name is a plain Julia name; anything else in the list is dropped.
"""
function results_names(src::AbstractString)
    out = String[]
    for n in split(get(header(src), "results", ""), ',')
        n = String(strip(n))
        occursin(r"^[A-Za-z_][A-Za-z0-9_!]*$", n) && !(n in out) && push!(out, n)
    end
    return out
end

"A results value: a finite number stays a number, anything else becomes a short string."
function result_value(v)
    if v isa Real && !(v isa Bool) && isfinite(v)
        v isa Integer && return typemin(Int) <= v <= typemax(Int) ? Int(v) : Float64(v)
        return Float64(v)
    end
    s = v isa AbstractString ? String(v) : try sprint(show, v; context = IOContext(devnull, :compact => true, :limit => true)) catch; "(cannot be shown)" end
    s = replace(s, '\n' => ' ')
    return length(s) > 40 ? first(s, 37) * "..." : s
end

"""
    results(mod, src) -> nothing | (values, missing)

After a run in `mod`: the values of the names `src`'s `#! results:` line lists (`nothing` when there is
no such line). A name the script never defined is in `missing`, not in `values`.
"""
function results(mod::Module, src::AbstractString)
    names = results_names(src)
    isempty(names) && return nothing
    vals, miss = Dict{String,Any}(), String[]
    for n in names
        s = Symbol(n)
        isdefined(mod, s) ? (vals[n] = result_value(getfield(mod, s))) : push!(miss, n)
    end
    return (values = vals, missing = miss)
end

const CELL = r"^##(?!#)\s?(.*)$"

"""
    cells(src) -> [(first, last, title)]

The cells of a script, by the Julia VS Code extension's `##` convention: a cell runs from its
`##` line to the line before the next; what comes before the first is a cell of its own.
"""
function cells(src::AbstractString)
    lines = split(src, '\n')
    starts = [i for (i, l) in enumerate(lines) if occursin(CELL, l)]
    (isempty(starts) || starts[1] != 1) && pushfirst!(starts, 1)
    out = NamedTuple{(:first, :last, :title),Tuple{Int,Int,String}}[]
    for (k, s) in enumerate(starts)
        e = k < length(starts) ? starts[k+1] - 1 : length(lines)
        m = match(CELL, lines[s])
        push!(out, (first = s, last = e, title = m === nothing ? "" : String(strip(m[1]))))
    end
    return out
end

# ---------- choices: pointer rows and the blocks file ----------
struct Option
    label::Char
    code::String
end

const POINTER = r"^#\? (\S+): (.+)$"
const PICK    = r"^#\?> \(([a-z])\)"
const PEND    = r"^#\?<\s*$"
const OPTHEAD = r"^# \(([a-z])\)\s*$"

"""
    blocksfile(path) -> Dict(id => (prompt, options))

The options of each choice, from an activity's blocks file.
"""
function blocksfile(path::AbstractString)
    out = Dict{String,NamedTuple{(:prompt, :options),Tuple{String,Vector{Option}}}}()
    isfile(path) || return out
    id, prompt, opts = "", "", Option[]
    label, buf = nothing, String[]
    flush_opt() = (label === nothing || push!(opts, Option(label, rstrip(join(buf, '\n')))); label = nothing; empty!(buf))
    flush_sec() = (flush_opt(); isempty(id) || (out[id] = (prompt = prompt, options = copy(opts))); empty!(opts))
    for line in eachline(path)
        if (m = match(r"^##(?!#)\s?(\S+): (.+)$", line)) !== nothing
            flush_sec()
            id, prompt = String(m[1]), String(m[2])
        elseif (m = match(OPTHEAD, line)) !== nothing && !isempty(id)
            flush_opt()
            label = m[1][1]
        elseif label !== nothing
            push!(buf, line)
        end
    end
    flush_sec()
    return out
end

"""
    choices(src, blocks) -> [(id, prompt, line, picked, options)]

Each pointer row of a script, with its pick (if any) and its options from the blocks file.
"""
function choices(src::AbstractString, blocks = Dict())
    lines = split(src, '\n')
    out = NamedTuple[]
    for (i, l) in enumerate(lines)
        m = match(POINTER, l)
        m === nothing && continue
        id = String(m[1])
        p = i < length(lines) ? match(PICK, lines[i+1]) : nothing
        b = get(blocks, id, nothing)
        push!(out, (id = id, prompt = String(m[2]), line = i, picked = p === nothing ? nothing : p[1][1],
                    options = b === nothing ? Option[] : b.options))
    end
    return out
end

"""
    lectureblocks(path) -> [(title, code)]

A lecture companion script split into its code blocks: at each `##` cell and each
`# Code block N: title` line.
"""
function lectureblocks(path::AbstractString)
    out = NamedTuple{(:title, :code),Tuple{String,String}}[]
    isfile(path) || return out
    title, buf = "", String[]
    done() = (code = strip(join(buf, '\n')); isempty(code) || isempty(title) || push!(out, (title = title, code = code)); empty!(buf))
    for line in eachline(path)
        if (m = match(CELL, line)) !== nothing
            done(); title = String(strip(m[1]))
        elseif (m = match(r"^# (Code block \d+:.*)$", line)) !== nothing
            done(); title = String(strip(m[1]))
        else
            push!(buf, line)
        end
    end
    done()
    return out
end

# Names an option assigns, so "x has no value yet" can point at the choice that would give it one.
const ASSIGN = (:(=), :(.=), :(+=), :(-=), :(*=), :(/=), :(.+=), :(.-=), :(.*=), :(./=))

function assigned(ex::Expr)
    found = Set{Symbol}()
    walk(x) = nothing
    function walk(e::Expr)
        if e.head in ASSIGN
            lhs = e.args[1]
            Meta.isexpr(lhs, :ref) && (lhs = lhs.args[1])
            lhs isa Symbol && push!(found, lhs)
        end
        foreach(walk, e.args)
    end
    walk(ex)
    return found
end

function assigned(code::AbstractString)
    try
        return assigned(Meta.parseall(code))
    catch
        return Set{Symbol}()
    end
end

# ---------- numbers and tables as Logjam's prt formats them ----------
# Copied from Logjam v0.3.2, src/displaytools.jl (_coldigits, _fmtcell, _print_table,
# _groupdigits, _commasep, _formatfixed), so the kit's tables and values match the lectures'
# byte for byte. To be replaced by Logjam's own once requests L1 and L2 are released.

_isnumcell(v) = v isa Real && !(v isa Bool)

function coldigits(col, fracdig::Integer = 2, allfrac::Integer = 4)
    nreal = 0; allint = true; alllt1 = true; blank = false
    for v in col
        if ismissing(v) || (_isnumcell(v) && isnan(v))
            blank = true
            continue
        end
        _isnumcell(v) && isfinite(v) || continue
        nreal += 1
        allint &= v == round(v)
        alllt1 &= abs(v) < 1
    end
    nreal == 0 && return Int(fracdig)
    allint && return 0
    alllt1 || return Int(fracdig)
    blank && return Int(allfrac)
    for k in 1:Int(allfrac)
        p = 10.0^k
        all(v -> (x = abs(v) * p; x == round(x)), (v for v in col if _isnumcell(v) && isfinite(v))) && return k
    end
    return Int(allfrac)
end

function fmtcell(v, nd::Int)
    v isa Bool && return v ? "true" : "false"
    if v isa Real
        isnan(v) && return ""
        isinf(v) && return string(v)
        return formatfixed(v, nd)
    end
    ismissing(v) && return ""
    return string(v)
end

function _groupdigits(s::AbstractString, sep::AbstractString)
    n = length(s)
    n <= 3 && return String(s)
    head = n % 3 == 0 ? 3 : n % 3
    io = IOBuffer()
    write(io, SubString(s, 1, head))
    i = head + 1
    while i <= n
        write(io, sep, SubString(s, i, i + 2))
        i += 3
    end
    return String(take!(io))
end

function _commasep(n::Integer; sep::AbstractString = ",")
    s = string(n)
    neg = startswith(s, "-")
    return (neg ? "-" : "") * _groupdigits(neg ? SubString(s, 2) : s, sep)
end

function formatfixed(v::Real, ndig::Integer; sep::AbstractString = ",")
    nd = max(Int(ndig), 0)
    v isa Integer && return _commasep(v; sep = sep) * (nd == 0 ? "" : "." * "0"^nd)
    x = v isa AbstractFloat ? v : float(v)
    isfinite(x) || return string(x)
    trusted = nd == 0 || abs(x) * 10.0^nd < 2.0^50
    r = nd == 0 ? round(x) : trusted ? round(x, digits = nd) : x
    neg = r < 0
    a = abs(r)
    w = floor(a)
    whole = a < 2.0^62 ? Int64(w) : BigInt(w)
    fracstr = ""
    if nd > 0
        f = a - w
        if trusted && nd <= 15
            k = round(Int64, f * 10.0^nd); lim = Int64(10)^nd
        else
            k = round(BigInt, BigFloat(f) * big(10)^nd); lim = big(10)^nd
        end
        if k >= lim
            k -= lim; whole += 1
        end
        fracstr = "." * lpad(string(k), nd, '0')
    end
    return (neg ? "-" : "") * _groupdigits(string(whole), sep) * fracstr
end

"""
    PrtTable

What the kit's `prt` makes (request L1): the formatted cells, labels and title, displayed as
`prt`'s text table in plain text and as a real table where HTML can be shown.
"""
struct PrtTable
    cells::Matrix{String}
    cols::Vector{String}
    rows::Vector{String}
    title::String
    row_title::String
end

function Base.show(io::IO, ::MIME"text/plain", t::PrtTable)
    m, n = size(t.cells)
    w = [maximum(length(t.cells[i, j]) for i in 1:m; init = 0) for j in 1:n]
    isempty(t.cols) || (w = max.(w, length.(t.cols)))
    hasrows = !isempty(t.rows)
    rw = hasrows ? max(maximum(length, t.rows; init = 0), length(t.row_title)) : 0
    isempty(t.title) || println(io, t.title)
    if !isempty(t.cols)
        hasrows && print(io, lpad(t.row_title, rw))
        for j in 1:n
            print(io, "  ", lpad(t.cols[j], w[j]))
        end
        println(io)
        println(io, '─'^(sum(w) + 2n + (hasrows ? rw : 0)))
    end
    for i in 1:m
        hasrows && print(io, lpad(t.rows[i], rw))
        for j in 1:n
            print(io, "  ", lpad(t.cells[i, j], w[j]))
        end
        i < m && println(io)
    end
end
Base.show(io::IO, t::PrtTable) = show(io, MIME("text/plain"), t)

esc(s) = replace(s, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;")

function Base.show(io::IO, ::MIME"text/html", t::PrtTable)
    m, n = size(t.cells)
    hasrows = !isempty(t.rows)
    print(io, "<table class=\"prt\">")
    isempty(t.title) || print(io, "<caption>", esc(t.title), "</caption>")
    if !isempty(t.cols)
        print(io, "<thead><tr>")
        hasrows && print(io, "<th class=\"stub\">", esc(t.row_title), "</th>")
        foreach(c -> print(io, "<th>", esc(c), "</th>"), t.cols)
        print(io, "</tr></thead>")
    end
    print(io, "<tbody>")
    for i in 1:m
        print(io, "<tr>")
        hasrows && print(io, "<th class=\"stub\">", esc(t.rows[i]), "</th>")
        foreach(j -> print(io, "<td>", esc(t.cells[i, j]), "</td>"), 1:n)
        print(io, "</tr>")
    end
    print(io, "</tbody></table>")
end

# Where tables go: printed (a plain REPL), or collected for the tool to show (RICH).
const RICH = Ref(false)
const OUTPUTS = NamedTuple[]
const CURLINE = Ref(0)

"""
    prt(X; rows, cols, title, fracdig = 2, allfrac = 4, row_title = "")

The kit's version of Logjam's `prt` for a matrix or a vector, with Logjam's formatting: in a
plain REPL it prints the same text table; in the tool, the table appears in the Output tab.
"""
function prt(X::AbstractMatrix; rows = 1:size(X, 1), cols = 1:size(X, 2), title::AbstractString = "",
             fracdig::Integer = 2, allfrac::Integer = 4, row_title::AbstractString = "")
    m, n = size(X)
    cells = Matrix{String}(undef, m, n)
    for j in 1:n
        nd = coldigits(view(X, :, j), fracdig, allfrac)
        for i in 1:m
            cells[i, j] = fmtcell(X[i, j], nd)
        end
    end
    t = PrtTable(cells, string.(collect(cols)), string.(collect(rows)), String(title), String(row_title))
    if RICH[]
        push!(OUTPUTS, (line = CURLINE[], kind = "table", text = sprint(show, MIME("text/plain"), t),
                        html = sprint(show, MIME("text/html"), t), size = "$(m)×$(n)"))
    else
        show(stdout, MIME("text/plain"), t); println()
    end
    return nothing
end
prt(v::AbstractVector; rows = 1:length(v), kw...) = prt(reshape(v, :, 1); rows = rows, cols = [""], kw...)
# Anything else (a DataFrame, as the lectures print their tables) goes to Logjam's own prt, which
# the kit's would otherwise hide in the run's module (found in iteration S2: 2.7's Code block 13).
function prt(x, args...; kw...)
    for (id, m) in Base.loaded_modules
        id.name == "Logjam" && isdefined(m, :prt) && return Base.invokelatest(getfield(m, :prt), x, args...; kw...)
    end
    throw(MethodError(prt, (x, args...)))
end

# ---------- figures (iteration 8a, round 16 card 5) ----------
# A figure is anything that can show itself as a PNG (a CairoMakie Figure, a Plots plot). In the
# tool it goes to the Output tab, as VS Code's plot pane does: when a line's value is a figure
# (`fig` on its own, `lines(x, y)`), or when the script calls `display(fig)`. A figure assigned to
# a name (`fig = Figure()`) is not drawn until it is shown, as in a script run in VS Code.
isfigure(v) = !(v isa PrtTable) && !(v isa AbstractString) && !(v isa Number) && !(v isa AbstractArray{<:Number}) &&
              showable(MIME("image/png"), v)

function pngsize(b::Vector{UInt8})
    length(b) >= 24 || return ""
    be(i) = (Int(b[i]) << 24) | (Int(b[i+1]) << 16) | (Int(b[i+2]) << 8) | Int(b[i+3])
    return "$(be(17))×$(be(21))"
end

function capture_figure(v)
    bytes = try
        io = IOBuffer()
        show(io, MIME("image/png"), v)
        take!(io)
    catch
        return false
    end
    push!(OUTPUTS, (line = CURLINE[], kind = "plot", png = Base64.base64encode(bytes), size = pngsize(bytes), text = "", html = ""))
    return true
end

"""
    ToolDisplay()

The tool's display, pushed on the display stack by the worker: a figure shown with `display`
goes to the Output tab; anything else falls through to the plain text display. Makie asks the
display stack whether it can show a figure inline before opening a window of its own, so its
figures come here too.
"""
struct ToolDisplay <: AbstractDisplay end
function Base.display(d::ToolDisplay, x)
    RICH[] && isfigure(x) && capture_figure(x) && return nothing
    throw(MethodError(display, (d, x)))
end
Base.display(d::ToolDisplay, ::MIME"image/png", x) = (capture_figure(x) ? nothing : throw(MethodError(display, (d, x))))
for m in ("image/png", "image/svg+xml", "text/html", "juliavscode/html")
    @eval Base.displayable(::ToolDisplay, ::MIME{Symbol($m)}) = RICH[]
end

# ---------- what a line shows ----------
const SHOW_CTX = (:compact => true, :limit => true, :displaysize => (8, 60))

# A number, or a list of numbers, as prt would show it (request L2); anything else compactly.
function short(v)
    s = try
        if v isa Real && !(v isa Bool)
            fmtcell(v, coldigits((v,)))
        elseif v isa AbstractVector{<:Real} && !(eltype(v) <: Bool) && length(v) <= 12
            nd = coldigits(v)
            "[" * join((fmtcell(x, nd) == "" ? "NaN" : fmtcell(x, nd) for x in v), ", ") * "]"
        elseif v isa AbstractMatrix
            "$(size(v, 1))×$(size(v, 2)) matrix ▸"
        else
            sprint(show, v; context = IOContext(devnull, SHOW_CTX...))
        end
    catch
        "(cannot be shown)"
    end
    s = replace(s, '\n' => ' ')
    return length(s) > 140 ? first(s, 137) * "..." : s
end

function long(v)
    try
        sprint(show, MIME("text/plain"), v; context = IOContext(devnull, :limit => true, :displaysize => (24, 100)))
    catch
        "(cannot be shown)"
    end
end

# A numeric vector or matrix as a grid of prt-formatted cells, for the spreadsheet view.
function grid(v)
    v isa AbstractVecOrMat{<:Real} && !(eltype(v) <: Bool) || return nothing
    X = v isa AbstractVector ? reshape(v, :, 1) : v
    length(X) <= 2000 || return nothing
    cols = Vector{Vector{String}}()
    for j in 1:size(X, 2)
        nd = coldigits(view(X, :, j))
        push!(cols, [fmtcell(x, nd) == "" ? "NaN" : fmtcell(x, nd) for x in view(X, :, j)])
    end
    return (rows = size(X, 1), cols = size(X, 2), cells = cols)
end

# NaN ("not a number") is always a sign something went wrong; an infinity can be data.
isbad(x::Number) = x isa AbstractFloat && isnan(x)
isbad(x::AbstractArray{<:Number}) = eltype(x) <: AbstractFloat && any(isnan, x)
isbad(x::Tuple) = any(isbad, x)
isbad(x) = false

function loopvars(ex::Expr, mod::Module)
    counter = Meta.isexpr(ex, :for) && Meta.isexpr(ex.args[1], :(=)) ? ex.args[1].args[1] : nothing
    vs = sort!([v for v in assigned(ex) if v !== counter && isdefined(mod, v)]; by = string)
    isempty(vs) && return nothing
    vals = [getfield(mod, v) for v in vs]
    names = string.(vs)
    length(vs) == 1 && return (short = short(vals[1]), long = long(vals[1]), bad = isbad(vals[1]), names = names)
    return (short = "updates " * join(vs, ", "),
            long = join(["$v = $(long(x))" for (v, x) in zip(vs, vals)], "\n"),
            bad = any(isbad, vals), names = names)
end

const LITERAL_NAMES = (:Inf, :NaN, :π, :pi, :nothing, :missing)
isliteral(x::Union{Number,AbstractString,Char,QuoteNode}) = true
isliteral(x::Symbol) = x in LITERAL_NAMES
function isliteral(ex::Expr)
    ex.head in (:vect, :hcat, :vcat, :row, :tuple, :nrow) && return all(isliteral, ex.args)
    ex.head === :call && length(ex.args) == 2 && ex.args[1] === :- && return isliteral(ex.args[2])
    return false
end
isliteral(x) = false

function dataonly(ex)
    Meta.isexpr(ex, :toplevel) && return !isempty(ex.args) && all(dataonly, ex.args)
    return Meta.isexpr(ex, :(=)) && ex.args[1] isa Symbol && isliteral(ex.args[2])
end

function target(ex)
    Meta.isexpr(ex, :toplevel) && return isempty(ex.args) ? nothing : target(ex.args[end])
    if ex isa Expr && ex.head in ASSIGN
        lhs = ex.args[1]
        Meta.isexpr(lhs, :ref) && (lhs = lhs.args[1])
        lhs isa Symbol && return lhs
    end
    return nothing
end

quiet(ex) = ex isa Expr && (ex.head in (:for, :while, :function, :macro, :struct, :using, :import, :module) ||
                            (ex.head === :(=) && Meta.isexpr(ex.args[1], :call)) ||
                            (ex.head === :macrocall && ex.args[1] === Symbol("@assert")))

function lastline(lines, first, next)
    k = max(first, min(next - 1, length(lines)))
    while k > first && (isempty(strip(lines[k])) || startswith(lstrip(lines[k]), "#"))
        k -= 1
    end
    return k
end

# ---------- errors, in plain words ----------
opname(f) = try string(nameof(f)) catch; string(f) end
islist(x) = x isa AbstractArray

function explain(e, line::Int, src::AbstractString, blocks = Dict())
    e isa LoadError && (e = e.error)
    w = line > 0 ? "line $line" : "this line"
    e isa InterruptException && return "Stopped at $w. The session keeps its variables: what ran before it is still there."
    W = uppercasefirst(w)
    if e isa UndefVarError
        v = e.var
        for c in choices(src, blocks)
            c.picked === nothing && any(o -> v in assigned(o.code), c.options) &&
                return "`$v` has no value yet: the choice on line $(c.line) hasn't been made. Click it to pick one of its options."
        end
        # A string macro (colorant"#d21f26" is @colorant_str) is named as it is written.
        m = match(r"^@(\w+)_str$", string(v))
        m === nothing || return "`$(m[1])\"…\"` is not defined ($w): it comes from a package this script has not loaded, or is misspelled."
        return "`$v` has no value yet ($w). Check its spelling, and that the line giving it a value comes before this one and has run."
    elseif e isa MethodError
        f, args = e.f, e.args
        name = opname(f)
        if f in (*, /, ^) && any(islist, args)
            return "On $w, `$name` can't be used between lists of numbers this way. To work item by item, put a dot in front of it: `.$name`."
        elseif f in (+, -) && any(islist, args) && any(a -> a isa Number, args)
            return "On $w, `$name` between a list and a single number needs a dot in front of it: `.$name`."
        end
        kinds = join([islist(a) ? "a list" : a isa Number ? "a number" : "a $(typeof(a))" for a in args], " and ")
        return "On $w, `$name` can't be used with $kinds."
    elseif e isa DimensionMismatch
        return "The lists combined on $w have different lengths, so they can't be paired item by item."
    elseif e isa BoundsError
        a = isdefined(e, :a) ? e.a : nothing
        i = isdefined(e, :i) ? e.i : nothing
        if a isa AbstractArray && i !== nothing
            idx = i isa Tuple ? join(i, ", ") : string(i)
            return "$W asks for item $idx of a list that has only $(length(a)) items."
        end
        return "$W asks for an item that isn't there."
    elseif e isa AssertionError
        return "A check on $w failed: $(e.msg)."
    elseif e isa DomainError
        return "On $w, a math function got a value it can't take ($(e.val)), such as the square root of a negative number."
    elseif e isa DivideError
        return "$W divides a whole number by zero."
    elseif e isa InexactError
        return "$W tries to store $(e.val) where only whole numbers fit."
    elseif e isa ArgumentError
        return "$W: $(e.msg)"
    end
    return "Something went wrong on $w."
end

const PARSE_HELP = "Julia couldn't read this line. Look for a missing bracket, comma, `end` or quote."

function julia_message(e, bt)
    e isa LoadError && (e = e.error)
    frames = stacktrace(bt)
    i = findfirst(f -> f.func === Symbol("top-level scope"), frames)
    i === nothing || (frames = frames[1:i])
    return sprint() do io
        showerror(io, e)
        Base.show_backtrace(io, frames)
    end
end

function errline(bt, path, fallback)
    for f in stacktrace(bt)
        string(f.file) == path && f.line > 0 && return f.line
    end
    return fallback
end

# ---------- running ----------
# A lecture's student script starts with a Setup block that finds the course environment from the
# script's own folder (the materials' layout) and activates it. The tool runs every script in that
# environment already; from a copy in the course folder the search finds another project or none
# (S2d). So `steps` skips an expression that calls Pkg.activate, and says so.
function activates(ex)
    Meta.isexpr(ex, :call) && !isempty(ex.args) && ex.args[1] == :(Pkg.activate) && return true
    return ex isa Expr && any(activates, ex.args)
end

"""
    steps(src, path, mod; range = nothing, blocks = Dict()) -> (shown, error)

Run `src` in module `mod` one top-level expression at a time: all of it, or only the
expressions that start inside `range` (one cell). Returns each shown value and, if a line
failed, where and why. Tables made by `prt` go to `OUTPUTS` when `RICH[]` is set.
"""
function steps(src::AbstractString, path::AbstractString, mod::Module; range = nothing, blocks = Dict())
    lines = split(src, '\n')
    ast = Meta.parseall(src; filename = path)
    exprs = Tuple{Int,Any}[]
    line = 1
    for ex in ast.args
        ex isa LineNumberNode ? (line = ex.line) : push!(exprs, (line, ex))
    end
    shown = NamedTuple[]
    for (k, (line, ex)) in enumerate(exprs)
        range === nothing || line in range || continue
        if Meta.isexpr(ex, (:error, :incomplete))
            detail = isempty(ex.args) ? "" : sprint(print, ex.args[1])
            return shown, (line = line, simple = "Line $line: " * PARSE_HELP, julia = detail)
        end
        next = k < length(exprs) ? exprs[k+1][1] : length(lines) + 1
        last = lastline(lines, line, next)
        CURLINE[] = last
        if activates(ex)
            println("Line $line looks for the course environment to activate it. The tool runs every script in the course environment, so it is skipped.")
            continue
        end
        ONSTEP[] === nothing || ONSTEP[](line, loads(ex))
        v = try
            # REPL.softscope: a loop that updates a variable works as in the REPL and in VS Code
            # (iteration 8a, "operating the same way"), where a plain include would make it local.
            task_local_storage(:SOURCE_PATH, path) do
                Core.eval(mod, Expr(:toplevel, LineNumberNode(line, Symbol(path)), REPL.softscope(ex)))
            end
        catch e
            bt = catch_backtrace()
            at = errline(bt, path, line)
            return shown, (line = at, simple = explain(e, at, src, blocks), julia = julia_message(e, bt))
        end
        if Meta.isexpr(ex, (:for, :while))
            # invokelatest: variables the run just created are visible only in the newest world
            lv = Base.invokelatest(loopvars, ex, mod)
            lv === nothing || push!(shown, (line = last, first = line, short = lv.short, long = lv.long,
                                            bad = lv.bad, names = lv.names, data = false))
            continue
        end
        quiet(ex) && continue
        REPL.ends_with_semicolon(join(lines[line:last], '\n')) && continue
        t = target(ex)
        if t === nothing
            v === nothing && continue
            Core.eval(mod, Expr(:(=), :ans, QuoteNode(v)))      # MATLAB's and the REPL's `ans`
            # A figure goes to the Output tab, with a chip beside its line (iteration 8a).
            RICH[] && Base.invokelatest(isfigure, v) && Base.invokelatest(capture_figure, v) && continue
        else
            v = Core.eval(mod, t)
        end
        v === nothing && continue
        push!(shown, (line = last, first = line, short = Base.invokelatest(short, v), long = Base.invokelatest(long, v),
                      bad = isbad(v), names = t === nothing ? String[] : [string(t)], data = dataonly(ex)))
    end
    return shown, nothing
end

"""
    evaluate(code, mod, src) -> (value, error)

A line typed in the console, or the line or selection run with F9, in the session's module.
"""
function evaluate(code::AbstractString, mod::Module, src::AbstractString, blocks = Dict())
    ast = Meta.parseall(code; filename = "console")
    v = nothing
    for ex in ast.args
        ex isa LineNumberNode && continue
        if Meta.isexpr(ex, (:error, :incomplete))
            detail = isempty(ex.args) ? "" : sprint(print, ex.args[1])
            return (value = nothing, error = (line = 0, simple = PARSE_HELP, julia = detail))
        end
        try
            v = Core.eval(mod, REPL.softscope(ex))
        catch e
            bt = catch_backtrace()
            return (value = nothing, error = (line = 0, simple = explain(e, 0, src, blocks), julia = julia_message(e, bt)))
        end
    end
    (v === nothing || REPL.ends_with_semicolon(code)) && return (value = nothing, error = nothing)
    RICH[] && Base.invokelatest(isfigure, v) && Base.invokelatest(capture_figure, v) && return (value = nothing, error = nothing)
    return (value = Base.invokelatest(long, v), error = nothing)
end

"""
    variables(mod) -> [(name, summary, value, bad, grid)]
"""
function variables(mod::Module)
    out = NamedTuple[]
    for n in names(mod; all = true)
        s = string(n)
        (startswith(s, "#") || n in (:eval, :include, :ans, :prt, nameof(mod))) && continue
        isdefined(mod, n) || continue
        v = getfield(mod, n)
        (v isa Function || v isa Module || v isa Type) && continue
        push!(out, (name = s, summary = summary(v), value = short(v), bad = isbad(v), grid = grid(v)))
    end
    return out
end

"""
    newmodule() -> Module

A fresh module for a run, with the kit's `prt` in it, and the `include` and `eval` that every
`module ... end` gets and a module made with `Module()` does not: without them a lecture's
Setup block, which includes the apparatus, fails on its first line. A relative path in
`include` is found beside the script being run.
"""
function newmodule()
    mod = Module(:Activity)
    Core.eval(mod, :(const prt = $(prt)))
    Core.eval(mod, :(eval(x) = Core.eval($mod, x)))
    Core.eval(mod, :(include(path::AbstractString) = Base.include($mod, path)))
    return mod
end

"""
    ONSTEP[] = (line, loading) -> ...

Called by `steps` before each top-level expression runs, with its line and the packages it
loads (empty unless it is a `using` or `import`), so the tool can say what a long run is
doing. Nothing is called in the plain REPL.
"""
const ONSTEP = Ref{Any}(nothing)

# The packages a `using` or `import` line loads, by name.
function loads(ex)
    Meta.isexpr(ex, (:using, :import)) || return String[]
    out = String[]
    for a in ex.args
        Meta.isexpr(a, :(:)) && (a = a.args[1])
        Meta.isexpr(a, :as) && (a = a.args[1])
        Meta.isexpr(a, :.) && push!(out, join(string.(a.args), "."))
    end
    return out
end

"""
    Kit.run(path; errors = "")

Run an activity in the plain REPL: each computed line's value is printed beside its line
number, an error is explained in plain words, and `prt` prints its text table.
"""
function run(path::AbstractString; errors::AbstractString = "")
    path = abspath(path)
    src = read(path, String)
    h = header(src)
    level = isempty(errors) ? get(h, "errors", "simple") : errors
    blocks = haskey(h, "blocks") ? blocksfile(joinpath(dirname(path), h["blocks"])) : Dict()
    RICH[] = false
    mod = newmodule()
    shown, err = steps(src, path, mod; blocks = blocks)
    lines = split(src, '\n')
    for s in shown
        s.data && continue
        code = strip(lines[s.line])
        code = length(code) > 40 ? first(code, 37) * "..." : code
        printstyled(lpad(s.line, 4), " │ ", rpad(code, 40), "  ", s.short, "\n"; color = s.bad ? :red : :normal)
    end
    if err !== nothing
        level == "julia" || printstyled("\n", err.simple, "\n"; color = :red, bold = true)
        level == "simple" || println("\n", err.julia)
    end
    return mod
end

end # module
