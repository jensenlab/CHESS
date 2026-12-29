# Multi-stage experiments: protocols that follow each other through `after`. Nothing here uses a database.

# A cycle in `edges` (name => names it follows) as a path of names that closes on its first, or `nothing`.
function _find_cycle(edges::AbstractDict{String,<:AbstractVector{String}})
    state = Dict{String,Symbol}()
    stack = String[]
    function visit(n)
        state[n] = :open
        push!(stack, n)
        for m in sort(get(edges, n, String[]))
            if get(state, m, :new) === :open
                return vcat(stack[findfirst(==(m), stack):end], m)
            elseif get(state, m, :new) === :new
                c = visit(m)
                isnothing(c) || return c
            end
        end
        pop!(stack)
        state[n] = :done
        return nothing
    end
    for n in sort(collect(keys(edges)))
        get(state, n, :new) === :new || continue
        c = visit(n)
        isnothing(c) || return c
    end
    return nothing
end

"""
    stage_order(protocols) -> Vector{Protocol}

Order the stages of one experiment so that every protocol comes after the protocols named in its `after`.
Stages with no order between them keep the order of `protocols`. Throws [`ProtocolFormatError`](@ref) for a
protocol name used twice, an `after` that names no protocol in `protocols`, or a cycle.
"""
function stage_order(protocols::AbstractVector{Protocol})
    names = String[p.name for p in protocols]
    length(unique(names)) == length(names) ||
        throw(ProtocolFormatError("stages: protocol \"$(first(n for n in names if count(==(n), names) > 1))\" is given more than once"))
    for p in protocols, a in p.after
        a in names || throw(ProtocolFormatError("stages: \"$(p.name)\" comes after \"$a\", which is not one of the stages"))
    end
    cyc = _find_cycle(Dict{String,Vector{String}}(p.name => p.after for p in protocols))
    isnothing(cyc) || throw(ProtocolFormatError("stages: protocols follow each other in a cycle: " * join(cyc, " -> ")))
    out = Protocol[]
    placed = Set{String}()
    pending = collect(protocols)
    while !isempty(pending)
        i = findfirst(p -> all(in(placed), p.after), pending)
        p = popat!(pending, i)
        push!(out, p)
        push!(placed, p.name)
    end
    return out
end

"""
    read_stages(dir) -> Vector{Protocol}

Read the protocol files in directory `dir` (files ending in `.json` that hold a protocol; compile records
and other JSON files are skipped). When several revisions of one protocol are present, the highest revision
is used. The result is sorted by name. Throws [`ProtocolFormatError`](@ref) for a malformed protocol file.
"""
function read_stages(dir::AbstractString)
    isdir(dir) || throw(ArgumentError("$dir is not a directory"))
    best = Dict{String,Protocol}()
    for f in sort(readdir(dir))
        endswith(f, ".json") || continue
        path = joinpath(dir, f)
        d = try
            _parse_json(read(path, String))
        catch
            continue
        end
        d isa AbstractDict && get(d, "format", nothing) == FORMAT_NAME || continue
        p = try
            protocol_from_dict(d)
        catch e
            e isa ProtocolFormatError && throw(ProtocolFormatError("$f: $(e.msg)"))
            rethrow()
        end
        haskey(best, p.name) && best[p.name].revision >= p.revision || (best[p.name] = p)
    end
    return Protocol[best[n] for n in sort(collect(keys(best)))]
end

"""
    compile_directory(dir, roles; target=MemoryTarget, stop_after=:lower) -> Vector{Compilation}

Compile the protocols in directory `dir` as the stages of one experiment, without a database. The stages are
read with [`read_stages`](@ref), put in the order of their `after` lists with [`stage_order`](@ref) and
compiled in that order against `target(roles)`, one target per stage over the same `roles`, so a later stage
compiles against the state the earlier stages leave in those objects. Compilation is never blocked by an
unfinished predecessor. A stage with errors does not stop the others; stages after it work against the state
the failed stage left. The result is in compile order.
"""
function compile_directory(dir::AbstractString, roles::AbstractDict; target = MemoryTarget, stop_after::Symbol = :lower)
    return Compilation[compile(p, target(roles); stop_after) for p in stage_order(read_stages(dir))]
end
