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
    instruction_operation, parse_locref, resolve_role, trace, step_traces, stamp_dict, canonical_json, protocol_hash,
    StepProgress, progress_state, step_progress, mark_step_done!, protocol_trace, protocol_compile,
    protocol_revisions, file_matches, Protocol, _parse_json, _find_cycle, protocol_dependencies, execution_gate,
    ProtocolFormatError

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

# Tables owned by this package. They are created when first needed, since CHESSDatabase has no connect hook for an
# extension; every statement is idempotent.
const _TRACE_STATEMENTS = (
    """
    CREATE TABLE IF NOT EXISTS ProtocolCompiles(
        ProtocolID INTEGER PRIMARY KEY NOT NULL,
        BaseName TEXT NOT NULL,
        Revision INTEGER NOT NULL,
        FileHash TEXT NOT NULL,
        FilePath TEXT,
        StampJSON TEXT NOT NULL,
        RevisesProtocolID INTEGER,
        CompiledAt REAL,
        FOREIGN KEY(ProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(RevisesProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
    "CREATE INDEX IF NOT EXISTS idx_protocolcompiles_base ON ProtocolCompiles(BaseName);",
    """
    CREATE TABLE IF NOT EXISTS ProtocolStepLinks(
        ID INTEGER PRIMARY KEY NOT NULL,
        ProtocolID INTEGER NOT NULL,
        StepID TEXT NOT NULL,
        Position INTEGER NOT NULL,
        StepType TEXT,
        ContentHash TEXT NOT NULL,
        FOREIGN KEY(ProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        UNIQUE(ProtocolID, StepID)
    );
    """,
    """
    CREATE TABLE IF NOT EXISTS ProtocolInstructionLinks(
        ID INTEGER PRIMARY KEY NOT NULL,
        ProtocolID INTEGER NOT NULL,
        StepID TEXT NOT NULL,
        Ordinal INTEGER NOT NULL,
        EncumbranceID INTEGER NOT NULL,
        Path TEXT,
        FOREIGN KEY(ProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        UNIQUE(EncumbranceID)
    );
    """,
    "CREATE INDEX IF NOT EXISTS idx_instructionlinks_step ON ProtocolInstructionLinks(ProtocolID, StepID);",
    """
    CREATE TABLE IF NOT EXISTS ProtocolStepMarks(
        ID INTEGER PRIMARY KEY NOT NULL,
        ProtocolID INTEGER NOT NULL,
        StepID TEXT NOT NULL,
        IsDone INTEGER NOT NULL,
        Time REAL NOT NULL,
        User TEXT,
        FOREIGN KEY(ProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
    "CREATE INDEX IF NOT EXISTS idx_stepmarks_step ON ProtocolStepMarks(ProtocolID, StepID);",
    # one row per edge between protocols of an experiment, by base name; `Kind` leaves room for other kinds of edge
    """
    CREATE TABLE IF NOT EXISTS ProtocolDependencies(
        ID INTEGER PRIMARY KEY NOT NULL,
        ExperimentID INTEGER NOT NULL,
        BaseName TEXT NOT NULL,
        PredecessorBaseName TEXT NOT NULL,
        Kind TEXT NOT NULL DEFAULT 'after',
        FOREIGN KEY(ExperimentID) REFERENCES Experiments(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        UNIQUE(ExperimentID, BaseName, PredecessorBaseName, Kind)
    );
    """,
)

_ensure_trace_tables!() = foreach(execute_db, _TRACE_STATEMENTS)
_have_trace_tables() = !isempty(query_db("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'ProtocolCompiles'"))

function _compile_row(protocol_id::Integer)
    _have_trace_tables() || return nothing
    r = query_db("SELECT * FROM ProtocolCompiles WHERE ProtocolID = ?", (protocol_id,))
    isempty(r) && return nothing
    return r[1, :]
end

function _experiment_of(protocol_id::Integer)
    r = query_db("SELECT ExperimentID FROM Protocols WHERE ID = ?", (protocol_id,))
    isempty(r) && throw(ArgumentError("the database has no protocol $protocol_id"))
    return Int(r.ExperimentID[1])
end

function DatabaseTarget(experiment_id::Integer; roles::Union{AbstractDict,Nothing} = nothing,
        name::Union{AbstractString,Nothing} = nothing, sequence_id::Union{Integer,Nothing} = nothing,
        time::Union{DateTime,Nothing} = nothing, enforce::Bool = true, revises::Union{Integer,Nothing} = nothing)
    if !isnothing(revises)
        _experiment_of(revises) == experiment_id ||
            throw(ArgumentError("protocol $revises belongs to another experiment, so it cannot be revised in experiment $experiment_id"))
        row = _compile_row(revises)
        isnothing(row) && throw(ArgumentError("protocol $revises was not committed by `commit!`, so it has no compile to revise"))
        prior = _parse_json(row.StampJSON)["target"]
        isnothing(roles) && (roles = prior["binding"])
        isnothing(sequence_id) && (sequence_id = prior["sequence_id"])
        isnothing(time) && (time = DateTime(prior["time"]))
    end
    isnothing(roles) && throw(ArgumentError("a database target needs `roles` (or `revises`, to take them from the revised compile)"))
    t = isnothing(time) ? Dates.now() : time
    seq = isnothing(sequence_id) ? get_last_sequence_id(t) : sequence_id
    ismissing(seq) && throw(ArgumentError("the ledger has no entry at or before $t"))
    ids = Dict{String,Int}(String(k) => _role_id(v) for (k, v) in roles)
    return DatabaseTarget(Int(experiment_id), isnothing(name) ? nothing : String(name), ids, Int(seq), t, enforce,
                          MemoryTarget(_reconstruct_roles(ids, seq, t)), isnothing(revises) ? nothing : Int(revises))
end

function _check_revises(t::DatabaseTarget, p::Protocol)
    old = t.revises
    row = _compile_row(old)
    isnothing(row) && throw(ArgumentError("protocol $old was not committed by `commit!`, so it has no compile to revise"))
    row.BaseName == p.name || throw(ArgumentError("protocol $old is \"$(row.BaseName)\", not a revision of \"$(p.name)\""))
    row.Revision < p.revision ||
        throw(ArgumentError("revision $(p.revision) must be higher than revision $(row.Revision) of protocol $old"))
    return row
end

_enforced_now(protocol_id::Integer) = protocol_id in CHESSDatabase.get_all_protocols().ProtocolID

function _write_links!(pid, c::Compilation, traces, ids, file_path)
    s = c.stamp
    execute_db("""INSERT INTO ProtocolCompiles(ProtocolID,BaseName,Revision,FileHash,FilePath,StampJSON,RevisesProtocolID,CompiledAt)
                  Values(?,?,?,?,?,?,?,?)""",
        (pid, s.protocol_name, s.protocol_revision, s.protocol_hash, something(file_path, missing),
         canonical_json(stamp_dict(s)), something(c.target.revises, missing), CHESSDatabase.db_time(Dates.now())))
    tr = trace(c.target)
    for st in traces
        execute_db("INSERT INTO ProtocolStepLinks(ProtocolID,StepID,Position,StepType,ContentHash) Values(?,?,?,?,?)",
            (pid, st.step_id, st.position, st.type, st.content_hash))
        for (k, i) in enumerate(st.instructions)
            path = isnothing(tr[i]) ? String[] : tr[i].path
            execute_db("INSERT INTO ProtocolInstructionLinks(ProtocolID,StepID,Ordinal,EncumbranceID,Path) Values(?,?,?,?,?)",
                (pid, st.step_id, k, ids[i], canonical_json(path)))
        end
    end
    return nothing
end

# Give the steps of the new protocol that match a step of the old one (same ID, same content hash) the old
# step's completions and marks. A completion row is copied as it stands, so the same ledger entry then completes
# the encumbrance of both revisions; a planned read that a real read completes only by order gets that real read
# recorded as an explicit completion.
function _carry_over!(old::Integer, new::Integer, traces)
    old_hash = Dict{String,String}(r.StepID => r.ContentHash
        for r in eachrow(query_db("SELECT StepID, ContentHash FROM ProtocolStepLinks WHERE ProtocolID = ?", (old,))))
    old_encs = Dict{String,Vector{Int}}()
    for r in eachrow(query_db("SELECT StepID, EncumbranceID FROM ProtocolInstructionLinks WHERE ProtocolID = ? ORDER BY StepID, Ordinal", (old,)))
        push!(get!(old_encs, r.StepID, Int[]), r.EncumbranceID)
    end
    new_encs = Dict{String,Vector{Int}}()
    for r in eachrow(query_db("SELECT StepID, EncumbranceID FROM ProtocolInstructionLinks WHERE ProtocolID = ? ORDER BY StepID, Ordinal", (new,)))
        push!(get!(new_encs, r.StepID, Int[]), r.EncumbranceID)
    end
    matched = [st.step_id for st in traces if get(old_hash, st.step_id, nothing) == st.content_hash &&
               length(get(old_encs, st.step_id, Int[])) == length(get(new_encs, st.step_id, Int[]))]
    pair = Dict{Int,Int}()
    for sid in matched
        for (o, n) in zip(get(old_encs, sid, Int[]), get(new_encs, sid, Int[]))
            pair[o] = n
        end
    end
    carried = Set{String}()
    owner = Dict{Int,String}(o => sid for sid in matched for o in get(old_encs, sid, Int[]))
    if !isempty(pair)
        olds = sort!(collect(keys(pair)))
        rows = query_db("SELECT EncumbranceID, LedgerID FROM EncumbranceCompletion WHERE EncumbranceID IN $(CHESSDatabase.query_join_vector(olds)) ORDER BY ID")
        for r in eachrow(rows)
            CHESSDatabase.upload_encumbrance_completion(pair[r.EncumbranceID], r.LedgerID)
            push!(carried, owner[r.EncumbranceID])
        end
        for (o, l) in sort!(collect(CHESSDatabase.planned_read_matches(olds)))
            CHESSDatabase.upload_encumbrance_completion(pair[o], l)
            push!(carried, owner[o])
        end
    end
    matched_set = Set(matched)
    for r in eachrow(query_db("SELECT StepID, IsDone, Time, User FROM ProtocolStepMarks WHERE ProtocolID = ? ORDER BY ID", (old,)))
        r.StepID in matched_set || continue
        execute_db("INSERT INTO ProtocolStepMarks(ProtocolID,StepID,IsDone,Time,User) Values(?,?,?,?,?)",
            (new, r.StepID, r.IsDone, r.Time, r.User))
        r.IsDone == 1 && push!(carried, r.StepID)
    end
    return [st.step_id for st in traces if st.step_id in carried]
end

# The stored edges of the experiment with the edges of `base` replaced by `after`: refused if they form a cycle.
function _check_dependencies(experiment_id::Integer, base::AbstractString, after::AbstractVector{String})
    edges = Dict{String,Vector{String}}()
    if _have_trace_tables()
        for r in eachrow(query_db("SELECT BaseName, PredecessorBaseName FROM ProtocolDependencies WHERE ExperimentID = ? AND Kind = 'after'", (experiment_id,)))
            r.BaseName == base || push!(get!(edges, r.BaseName, String[]), r.PredecessorBaseName)
        end
    end
    edges[String(base)] = collect(after)
    cyc = _find_cycle(edges)
    isnothing(cyc) || throw(ArgumentError("protocol \"$base\" cannot come after " * join(after, ", ") * ": protocols would follow each other in a cycle: " * join(cyc, " -> ")))
    return nothing
end

function _write_dependencies!(experiment_id::Integer, p::Protocol)
    execute_db("DELETE FROM ProtocolDependencies WHERE ExperimentID = ? AND BaseName = ? AND Kind = 'after'", (experiment_id, p.name))
    for a in p.after
        execute_db("INSERT INTO ProtocolDependencies(ExperimentID,BaseName,PredecessorBaseName,Kind) Values(?,?,?,'after')", (experiment_id, p.name, a))
    end
    return nothing
end

function commit!(t::DatabaseTarget, c::Compilation; file_path::Union{AbstractString,Nothing} = nothing)
    p = c.protocol
    name = something(t.name, string(p.name, " r", p.revision))
    isnothing(t.revises) || _check_revises(t, p)
    _ensure_trace_tables!()
    t.enforce && _check_dependencies(t.experiment_id, p.name, p.after)
    traces = step_traces(c)
    # a second reconstruction at the stamped position: `encumber` applies each operation to its objects, and the
    # compile's own objects already hold the planned state
    fresh = MemoryTarget(_reconstruct_roles(t.role_ids, t.sequence_id, t.time))
    locate(x) = (r = parse_locref(x); resolve_role(fresh, r.role, r.path))
    instrs = instructions(t)
    ids = Int[]
    sizehint!(ids, length(instrs))
    carried = String[]
    protocol_id = upload_group() do
        pid = upload_protocol(t.experiment_id, name; enforce = t.enforce)
        for instr in instrs
            fun, args, kw = instruction_operation(instr, locate)
            fun === :plan_read && (fun = plan_read!)
            push!(ids, Int(encumber(pid, fun, args...; kw...)))
        end
        _write_links!(pid, c, traces, ids, file_path)
        t.enforce && _write_dependencies!(t.experiment_id, p)
        if !isnothing(t.revises)
            append!(carried, _carry_over!(t.revises, pid, traces))
            t.enforce && _enforced_now(t.revises) && CHESSDatabase.upload_protocol_enforcement(t.revises, false)
        end
        pid
    end
    return CommitRecord(Int(protocol_id), name, ids, c.stamp, t.revises, carried)
end

function protocol_compile(protocol_id::Integer)
    row = _compile_row(protocol_id)
    isnothing(row) && return nothing
    return (base_name = row.BaseName, revision = Int(row.Revision), file_hash = row.FileHash,
            file_path = ismissing(row.FilePath) ? nothing : row.FilePath, stamp = _parse_json(row.StampJSON),
            revises = ismissing(row.RevisesProtocolID) ? nothing : Int(row.RevisesProtocolID),
            compiled_at = CHESSDatabase.julia_time(row.CompiledAt))
end

file_matches(protocol_id::Integer, p::Protocol) = (r = protocol_compile(protocol_id); !isnothing(r) && r.file_hash == protocol_hash(p))

function protocol_revisions(experiment_id::Integer, base_name::AbstractString)
    _have_trace_tables() || return NamedTuple[]
    rows = query_db("""SELECT c.ProtocolID, p.Name, c.Revision, c.FileHash FROM ProtocolCompiles c
        INNER JOIN Protocols p ON p.ID = c.ProtocolID WHERE p.ExperimentID = ? AND c.BaseName = ? ORDER BY c.Revision, c.ProtocolID""",
        (experiment_id, base_name))
    enforced = isempty(rows.ProtocolID) ? Int[] : intersect(Int.(rows.ProtocolID), Int.(CHESSDatabase.get_all_protocols().ProtocolID))
    return [(protocol_id = Int(r.ProtocolID), name = r.Name, revision = Int(r.Revision), file_hash = r.FileHash,
             enforced = Int(r.ProtocolID) in enforced) for r in eachrow(rows)]
end

function protocol_dependencies(protocol_id::Integer)
    _have_trace_tables() || return NamedTuple[]
    row = _compile_row(protocol_id)
    isnothing(row) && return NamedTuple[]
    rows = query_db("SELECT PredecessorBaseName, Kind FROM ProtocolDependencies WHERE ExperimentID = ? AND BaseName = ? ORDER BY ID",
                    (_experiment_of(protocol_id), row.BaseName))
    return [(predecessor = r.PredecessorBaseName, kind = r.Kind) for r in eachrow(rows)]
end

function execution_gate(protocol_id::Integer; sequence_id::Integer = get_last_sequence_id(), time::DateTime = Dates.now())
    exp_id = _experiment_of(protocol_id)
    waiting = String[]
    for d in protocol_dependencies(protocol_id)
        d.kind == "after" || continue
        r = query_db("""SELECT c.ProtocolID FROM ProtocolCompiles c INNER JOIN Protocols p ON p.ID = c.ProtocolID
            WHERE p.ExperimentID = ? AND c.BaseName = ? ORDER BY c.Revision DESC, c.ProtocolID DESC LIMIT 1""", (exp_id, d.predecessor))
        finished = !isempty(r) && all(s -> s.state === :done, step_progress(Int(r.ProtocolID[1]); sequence_id, time))
        finished || push!(waiting, d.predecessor)
    end
    return (blocked = !isempty(waiting), waiting_on = waiting)
end

function protocol_trace(protocol_id::Integer)
    _have_trace_tables() || return NamedTuple[]
    steps = query_db("SELECT StepID, StepType, ContentHash FROM ProtocolStepLinks WHERE ProtocolID = ? ORDER BY Position", (protocol_id,))
    encs = Dict{String,Vector{Int}}()
    paths = Dict{String,Vector{Vector{String}}}()
    for r in eachrow(query_db("SELECT StepID, EncumbranceID, Path FROM ProtocolInstructionLinks WHERE ProtocolID = ? ORDER BY StepID, Ordinal", (protocol_id,)))
        push!(get!(encs, r.StepID, Int[]), r.EncumbranceID)
        push!(get!(paths, r.StepID, Vector{String}[]), String.(_parse_json(r.Path)))
    end
    return [(step_id = r.StepID, type = r.StepType, content_hash = r.ContentHash,
             encumbrance_ids = get(encs, r.StepID, Int[]), paths = get(paths, r.StepID, Vector{String}[])) for r in eachrow(steps)]
end

function _marks(protocol_id::Integer, time::DateTime)
    out = Dict{String,Bool}()
    _have_trace_tables() || return out
    for r in eachrow(query_db("SELECT StepID, IsDone FROM ProtocolStepMarks WHERE ProtocolID = ? AND Time <= ? ORDER BY Time, ID",
                              (protocol_id, CHESSDatabase.db_time(time))))
        out[r.StepID] = r.IsDone == 1
    end
    return out
end

function mark_step_done!(protocol_id::Integer, step_id::AbstractString; user::AbstractString = "", time::DateTime = Dates.now(), done::Bool = true)
    _have_trace_tables() || throw(ArgumentError("protocol $protocol_id has no stored trace"))
    n = query_db("SELECT COUNT(*) AS n FROM ProtocolStepLinks WHERE ProtocolID = ? AND StepID = ?", (protocol_id, step_id)).n[1]
    n == 0 && throw(ArgumentError("protocol $protocol_id has no step \"$step_id\""))
    m = query_db("SELECT COUNT(*) AS n FROM ProtocolInstructionLinks WHERE ProtocolID = ? AND StepID = ?", (protocol_id, step_id)).n[1]
    m == 0 || throw(ArgumentError("step \"$step_id\" has $m instructions; its progress comes from them, not from a mark"))
    execute_db("INSERT INTO ProtocolStepMarks(ProtocolID,StepID,IsDone,Time,User) Values(?,?,?,?,?)",
        (protocol_id, step_id, Int(done), CHESSDatabase.db_time(time), String(user)))
    return nothing
end

# the encumbrances of `protocol_id` that a ledger entry completes at the position, leaving out completions whose
# operation has since been voided (a completion row stays when its operation is voided)
function _completed_encumbrances(protocol_id::Integer, ledger_id::Integer, time::DateTime)
    rows = query_db("""
        SELECT DISTINCT c.EncumbranceID FROM EncumbranceCompletion c
        INNER JOIN ProtocolInstructionLinks il ON il.EncumbranceID = c.EncumbranceID
        INNER JOIN Ledger cl ON cl.ID = c.LedgerID
        WHERE il.ProtocolID = ? AND c.LedgerID <= ?
          AND NOT EXISTS (SELECT 1 FROM Voids v WHERE v.LedgerID =
                (SELECT MAX(m.ID) FROM Ledger m WHERE m.SequenceID = cl.SequenceID AND m.Time <= ?))""",
        (protocol_id, ledger_id, CHESSDatabase.db_time(time)))
    return Set{Int}(Int.(rows.EncumbranceID))
end

function step_progress(protocol_id::Integer; sequence_id::Integer = get_last_sequence_id(), time::DateTime = Dates.now())
    steps = protocol_trace(protocol_id)
    lid = get_last_ledger_id(sequence_id, time)
    done = ismissing(lid) ? Set{Int}() : _completed_encumbrances(protocol_id, lid, time)
    all_ids = reduce(vcat, (s.encumbrance_ids for s in steps); init = Int[])
    for e in keys(CHESSDatabase.planned_read_matches(all_ids, sequence_id, time))
        push!(done, e)
    end
    marks = _marks(protocol_id, time)
    return [begin
                total = length(s.encumbrance_ids)
                n = count(in(done), s.encumbrance_ids)
                marked = get(marks, s.step_id, false)
                StepProgress(s.step_id, k, total, n, marked, progress_state(n, total, marked))
            end for (k, s) in enumerate(steps)]
end

end # module
