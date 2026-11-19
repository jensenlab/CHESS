"""
    CHESSProtocolsCHESSDatabaseExt

The database target of `CHESSProtocols`. It loads when `CHESSDatabase` is loaded, builds a
[`DatabaseTarget`](@ref CHESSProtocols.DatabaseTarget) from locations reconstructed at a ledger
position, and commits a compile as one protocol of encumbrances. The compiler core does not use
`CHESSDatabase`.
"""
module CHESSProtocolsCHESSDatabaseExt

using CHESSProtocols, CHESSCore, CHESSDatabase, Dates
import CHESSProtocols: commit!, DatabaseTarget, MemoryTarget, Compilation, CommitRecord, instructions,
    instruction_operation, parse_locref, resolve_role

_role_id(x::Integer) = Int(x)
_role_id(x::Location) = Int(location_id(x))
_role_id(x) = throw(ArgumentError("a role is bound to a location ID or a Location, got $(typeof(x))"))

# Fresh, independent locations as of the position, with the planned state of every enforced protocol. Reconstructing
# a location gives its children as bare references, so the locations below it are filled in too: the children of
# every nested location, their lock and activity, and the contents of every well in one bulk reconstruction.
function _reconstruct_root(id, sequence_id, time)
    root = reconstruct_location(id, sequence_id, time; encumbrances = true)
    wells = Well[]
    function fill!(loc)
        if loc isa Well
            push!(wells, loc)
            return
        end
        for child in children(loc)
            if !(child isa Well)
                reconstruct_children!(child, sequence_id, time; encumbrances = true)
                reconstruct_lock!(child, sequence_id, time; encumbrances = true)
                reconstruct_activity!(child, sequence_id, time; encumbrances = true)
            end
            fill!(child)
        end
    end
    fill!(root)
    isempty(wells) || reconstruct_contents!(wells, sequence_id, time; encumbrances = true)
    return root
end

_reconstruct_roles(ids, sequence_id, time) =
    Dict{String,Location}(role => _reconstruct_root(id, sequence_id, time) for (role, id) in ids)

function DatabaseTarget(experiment_id::Integer; roles::AbstractDict, name::Union{AbstractString,Nothing} = nothing,
        sequence_id::Union{Integer,Nothing} = nothing, time::Union{DateTime,Nothing} = nothing, enforce::Bool = true)
    t = isnothing(time) ? Dates.now() : time
    seq = isnothing(sequence_id) ? get_last_sequence_id(t) : sequence_id
    ismissing(seq) && throw(ArgumentError("the ledger has no entry at or before $t"))
    ids = Dict{String,Int}(String(k) => _role_id(v) for (k, v) in roles)
    return DatabaseTarget(Int(experiment_id), isnothing(name) ? nothing : String(name), ids, Int(seq), t, enforce,
                          MemoryTarget(_reconstruct_roles(ids, seq, t)))
end

function commit!(t::DatabaseTarget, c::Compilation)
    p = c.protocol
    name = something(t.name, string(p.name, " r", p.revision))
    # a second reconstruction at the stamped position: `encumber` applies each operation to its objects, and the
    # compile's own objects already hold the planned state
    fresh = MemoryTarget(_reconstruct_roles(t.role_ids, t.sequence_id, t.time))
    locate(x) = (r = parse_locref(x); resolve_role(fresh, r.role, r.path))
    instrs = instructions(t)
    ids = Int[]
    sizehint!(ids, length(instrs))
    protocol_id = upload_group() do
        pid = upload_protocol(t.experiment_id, name; enforce = t.enforce)
        for instr in instrs
            fun, args, kw = instruction_operation(instr, locate)
            fun === :plan_read && (fun = plan_read!)
            push!(ids, Int(encumber(pid, fun, args...; kw...)))
        end
        pid
    end
    return CommitRecord(Int(protocol_id), name, ids, c.stamp)
end

end # module
