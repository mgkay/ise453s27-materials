#=
Start prototype 1:   julia --project=<this folder> src/main.jl <activity.jl> [port]
(start.cmd does this). The server uses only this folder's environment (HTTP, JSON3) and the
standard library; the student's script runs in a separate worker process.
=#
empty!(LOAD_PATH)
append!(LOAD_PATH, ["@", "@stdlib"])

if isempty(ARGS)
    println("usage: julia --project=. src/main.jl ACTIVITY.jl [PORT]")
    exit(1)
end

try
    import HTTP, JSON3
catch
    println("First run: installing the prototype's two packages (HTTP, JSON3)...")
    import Pkg
    Pkg.instantiate()
end

include(joinpath(@__DIR__, "Server.jl"))
# The site view (branch site-view) runs on 8990, beside the current view's 8790.
Server.serve(ARGS[1]; port = length(ARGS) > 1 ? parse(Int, ARGS[2]) : 8990,
             open_browser = !haskey(ENV, "PROTO_NO_BROWSER"))
