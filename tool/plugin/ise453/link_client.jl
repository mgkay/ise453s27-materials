# link_client.jl: what the course plugin's relay (relay.jl) and its hooks (hooks/*.jl) share to
# reach the running ISE 453 dashboard: where it is (dashboard.json, in ~/.ise453 or
# ISE453_LINK_DIR, written by the dashboard on start, outside every repository), just enough JSON
# to route a message without a package, and one POST to its /link route with the link's token.
# Standard library only, so each starts in about a second.

using Sockets

const DIR = get(ENV, "ISE453_LINK_DIR", joinpath(homedir(), ".ise453"))
const DOWN = "The ISE 453 dashboard is not open. Open the ISE 453 dashboard first, then ask again."
const REJECTED = "The ISE 453 dashboard did not accept the link (it may have just restarted). " *
                 "Close and reopen the dashboard, then ask again."
const SLOW = "The ISE 453 dashboard did not answer in time. Ask again."

# ---------- just enough JSON ----------
# The top-level members of a JSON object, each as its raw JSON text: enough to route a message
# (its method and id) without a JSON package; the message itself is passed on untouched.
function members(s::AbstractString)
    b = codeunits(s)
    out = Dict{String,String}()
    depth, instr, esc = 0, false, false
    strstart, vstart, key, iskey = 0, 0, "", true
    for k in eachindex(b)
        c = b[k]
        if instr
            if esc
                esc = false
            elseif c == UInt8('\\')
                esc = true
            elseif c == UInt8('"')
                instr = false
                depth == 1 && iskey && (key = String(b[strstart+1:k-1]))
            end
            continue
        end
        if c == UInt8('"')
            instr, strstart = true, k
        elseif c == UInt8('{') || c == UInt8('[')
            depth == 0 && c == UInt8('[') && return out       # a batch: not routed
            depth += 1
        elseif c == UInt8('}') || c == UInt8(']')
            depth == 1 && vstart > 0 && (out[key] = strip(String(b[vstart:k-1])); vstart = 0)
            depth -= 1
            depth == 0 && break
        elseif depth == 1 && c == UInt8(':')
            iskey, vstart = false, k + 1
        elseif depth == 1 && c == UInt8(',')
            vstart > 0 && (out[key] = strip(String(b[vstart:k-1])); vstart = 0)
            iskey = true
        end
    end
    return out
end
unq(r) = (length(r) >= 2 && r[1] == '"' && r[end] == '"') ? replace(r[2:end-1], "\\\"" => "\"", "\\\\" => "\\", "\\/" => "/") : r
function jstr(s)
    io = IOBuffer()
    print(io, '"')
    for c in s
        c == '"' ? print(io, "\\\"") : c == '\\' ? print(io, "\\\\") : c == '\n' ? print(io, "\\n") :
        c < ' ' ? print(io, "\\u", string(UInt16(c); base = 16, pad = 4)) : print(io, c)
    end
    print(io, '"')
    return String(take!(io))
end

# ---------- the dashboard ----------
function dashboard()
    f = joinpath(DIR, "dashboard.json")
    isfile(f) || return nothing
    m = try
        members(read(f, String))
    catch
        return nothing
    end
    port = tryparse(Int, get(m, "port", ""))
    token = unq(get(m, "token", ""))
    path = unq(get(m, "path", "\"/link\""))
    (port === nothing || isempty(token)) && return nothing
    return (port = port, token = token, path = path)
end

# HTTP.jl may answer in chunks: undo them.
function dechunk(rest::Vector{UInt8})
    out = UInt8[]
    k = 1
    while k <= length(rest)
        j = findnext(codeunits("\r\n"), rest, k)
        j === nothing && break
        n = parse(Int, split(String(rest[k:first(j)-1]), ';')[1]; base = 16)
        n == 0 && break
        append!(out, rest[last(j)+1:last(j)+n])
        k = last(j) + n + 3                       # past the chunk and its CRLF
    end
    return out
end

"""
    post(line; timeout, wait = 0) -> (reply body, "") or (nothing, why it failed)

POST one JSON-RPC message to the dashboard's /link. "" answers a notification. `wait`, when above
0, goes as the X-ISE453-Wait header: how long this client's configuration lets a call wait.
"""
function post(line; timeout::Real = 1200.0, wait::Integer = 0)
    d = dashboard()
    d === nothing && return nothing, DOWN
    sock = try
        connect(ip"127.0.0.1", d.port)
    catch
        return nothing, DOWN
    end
    body = codeunits(line)
    t = @async begin
        write(sock, "POST $(d.path) HTTP/1.1\r\nHost: 127.0.0.1:$(d.port)\r\nAuthorization: Bearer $(d.token)\r\n",
              wait > 0 ? "X-ISE453-Wait: $wait\r\n" : "",
              "Content-Type: application/json\r\nContent-Length: $(length(body))\r\nConnection: close\r\n\r\n")
        write(sock, body)
        read(sock)                                # Connection: close ends the reply
    end
    if timedwait(() -> istaskdone(t), timeout; pollint = 0.05) !== :ok
        try close(sock) catch end
        return nothing, SLOW
    end
    resp = try
        fetch(t)
    catch
        return nothing, DOWN
    end
    try close(sock) catch end
    i = findfirst(codeunits("\r\n\r\n"), resp)
    i === nothing && return nothing, DOWN
    head = String(resp[1:first(i)-1])
    m = match(r"^HTTP/1\.[01] (\d{3})", head)
    code = m === nothing ? 0 : parse(Int, m[1])
    code in (401, 403) && return nothing, REJECTED
    code == 202 && return "", ""
    code == 200 || return nothing, "The ISE 453 dashboard could not answer (HTTP $code). Ask again; if it repeats, reopen the dashboard."
    rest = resp[last(i)+1:end]
    occursin(r"(?i)transfer-encoding:\s*chunked", head) && (rest = dechunk(rest))
    return String(rest), ""
end

"One of the course's own methods (\"ise453/...\"): its result's members, or nothing if the dashboard did not answer."
function ask_dashboard(method, params_json; timeout::Real = 10.0)
    reply, _ = post("""{"jsonrpc":"2.0","id":1,"method":$(jstr(method)),"params":$params_json}"""; timeout = timeout)
    (reply === nothing || isempty(reply)) && return nothing
    m = members(reply)
    haskey(m, "result") || return nothing
    return members(m["result"])
end
