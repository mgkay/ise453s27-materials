#=
The worker: runs the student's script in its own Julia process, so the page stays responsive
and Stop can end a run without losing the page. Adapted from JuliaNotebook's worker
(github.com/compleathorseplayer/JuliaNotebook, MIT; see LICENSE-JuliaNotebook).

Protocol, one request at a time:
  server -> worker   stdin:  serialize((:run, src, path, first, last, fresh, blockspath))
                             serialize((:eval, code, src, blockspath))
                             serialize((:help, query))                 ?name, as the REPL's help
                             serialize((:interrupt,))                  Stop, during a request
  worker -> server   stdout: whatever the script prints, interleaved with framed messages
                             ending in a newline:  FRAME * base64(serialize((:done, result)))
                             and, before each line of a run, (:status, (line, loading))
The session persists between requests, as in Spyder, MATLAB and the REPL: a cell runs in it;
running the whole file (`fresh`) starts a new one. Everything the course kit does is in
Kit.jl, which works the same in a plain REPL.

Stop (iteration 8a, round 17 card 1): a reader task takes requests off stdin while one runs, so
an :interrupt reaches the running request as an InterruptException the moment the student's code
waits (sleep, input, output, a download): the run stops at that line and the session keeps its
variables, as Ctrl+C does in the REPL. Code that computes without ever waiting cannot be reached
this way; the server then restarts the worker after a short grace.
=#
module ProtoWorker

using Base64, Serialization, Logging
import REPL, Markdown

include(joinpath(@__DIR__, "Kit.jl"))

const FRAME = "\x1eJNB:"

function send(msg)
    io = IOBuffer()
    serialize(io, msg)
    write(stdout, FRAME, base64encode(take!(io)), "\n")
    flush(stdout)
end

const CURRENT = Ref{Module}(Kit.newmodule())

# Before each line of a run, tell the server which line it is and what it loads, so the page
# can say "loading CairoMakie" rather than nothing during a long first load.
Kit.ONSTEP[] = (line, loading) -> send((:status, (line = line, loading = loading)))

blocksof(p) = isempty(p) ? Dict() : Kit.blocksfile(p)

function do_run(src, path, first, last, fresh, blockspath)
    t0 = time()
    isdir(dirname(path)) && cd(dirname(path))    # a script reads its data from its own folder
    fresh && (CURRENT[] = Kit.newmodule())
    mod = CURRENT[]
    Kit.RICH[] = true
    empty!(Kit.OUTPUTS)
    range = first > 0 ? (first:last) : nothing
    shown, err = reenable_sigint() do
        Kit.steps(src, path, mod; range = range, blocks = blocksof(blockspath))
    end
    # The values a `#! results:` header names, after a whole fresh run (the Live view's; nothing without the line).
    res = fresh && first == 0 ? Base.invokelatest(Kit.results, mod, src) : nothing
    base = (steps = shown, error = err, outputs = copy(Kit.OUTPUTS),
            vars = Base.invokelatest(Kit.variables, mod), seconds = round(time() - t0; digits = 2),
            first = first, last = last, fresh = fresh)
    return res === nothing ? base : merge(base, (results = res,))
end

function do_eval(code, src, blockspath)
    Kit.RICH[] = true
    empty!(Kit.OUTPUTS)
    Kit.CURLINE[] = 0
    r = reenable_sigint() do
        Kit.evaluate(code, CURRENT[], src, blocksof(blockspath))
    end
    return (value = r.value, error = r.error, outputs = copy(Kit.OUTPUTS),
            vars = Base.invokelatest(Kit.variables, CURRENT[]))
end

# `?name` in the console: the REPL's own help mode, run in the session's module so a function the
# script defined shows its docstring too. What the REPL prints before the docs (a LaTeX hint, "search:"
# lines, "Couldn't find ... Perhaps you meant") comes first, as there.
function do_help(query)
    mod = CURRENT[]
    io = IOBuffer()
    ctx = IOContext(io, :color => false, :displaysize => (200, 92))
    ex = try
        REPL.helpmode(ctx, String(query), mod)
    catch
        REPL.helpmode(ctx, String(query))
    end
    md = Base.invokelatest(Core.eval, mod, ex)
    md === nothing || show(ctx, MIME("text/plain"), md)
    return (help = rstrip(String(take!(io))), error = nothing)
end

function handle(cmd)
    try
        cmd[1] === :run  ? do_run(cmd[2:end]...) :
        cmd[1] === :eval ? do_eval(cmd[2:end]...) :
        cmd[1] === :help ? do_help(cmd[2]) :
                           (error = (line = 0, simple = "Unknown request.", julia = ""),)
    catch e
        e isa InterruptException && return (error = (line = 0, simple = "Stopped. The session keeps its variables.", julia = ""),)
        (error = (line = 0, simple = "Something went wrong in the tool itself.", julia = sprint(showerror, e)),)
    end
end

# Requests arrive on stdin. The reader runs as its own task, so it can take an :interrupt while
# a request is running and throw it into that request's task.
const REQUESTS = Channel{Any}(Inf)
const RUNNING = Ref{Union{Task,Nothing}}(nothing)

function reader()
    while true
        cmd = try
            deserialize(stdin)
        catch e
            put!(REQUESTS, nothing)
            e isa EOFError && return
            rethrow()
        end
        if cmd isa Tuple && !isempty(cmd) && cmd[1] === :interrupt
            t = RUNNING[]
            t === nothing || istaskdone(t) || schedule(t, InterruptException(); error = true)
        else
            put!(REQUESTS, cmd)
        end
    end
end

function main()
    Base.exit_on_sigint(false)
    global_logger(ConsoleLogger(stderr))
    # Figures go to the tool rather than to an image viewer (Kit.ToolDisplay).
    pushdisplay(Kit.ToolDisplay())
    errormonitor(@async reader())
    disable_sigint() do
        while true
            cmd = take!(REQUESTS)
            cmd === nothing && return
            # A request's own task, so Stop can reach it; SIGINT stays off in it as in main, and
            # Kit's reenable_sigint turns it on only while the student's code runs.
            t = Task(() -> disable_sigint(() -> handle(cmd)))
            RUNNING[] = t
            schedule(t)
            result = try
                fetch(t)
            catch e
                inner = e isa TaskFailedException ? e.task.exception : e
                inner isa InterruptException ? (error = (line = 0, simple = "Stopped. The session keeps its variables.", julia = ""),) :
                    (error = (line = 0, simple = "Something went wrong in the tool itself.", julia = sprint(showerror, inner)),)
            end
            RUNNING[] = nothing
            flush(stdout)
            send((:done, result))
        end
    end
end

end # module
