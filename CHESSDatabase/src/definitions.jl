# Definition snapshots and the library log.
#
# A reagent, species or strain keeps one ID through corrections to its definition. Each time the definition changes,
# `Definitions` gets a dated snapshot: the canonical text of the definition together with everything it
# refers to, at any depth. A reagent's snapshot holds the species it dissolves into; a species refers to
# nothing; a strain's snapshot holds its taxon, its constructs and the species its markers name. The `Reagents`, `Dissolutions` and `Species` tables hold the current definition and the identity
# (reagent name and type, species name and charge); an experiment reconstructed at time T reads the snapshot
# current at T.
#
# `LibraryLog` is an append-only log of the libraries, versions and content hashes that wrote to the database.

const _definition_format = 1

# Canonical JSON: keys sorted, numbers in the shortest form that reads back as the same Float64.
_json(::Union{Nothing,Missing}) = "null"
_json(x::AbstractString) = JSON.json(String(x))
_json(x::Bool) = x ? "true" : "false"
_json(x::Integer) = string(x)
_json(x::Real) = string(Float64(x))
_json(x::AbstractVector) = "["*join(map(_json,x),",")*"]"
function _json(x::AbstractDict)
    "{"*join([_json(String(k))*":"*_json(x[k]) for k in sort!(collect(keys(x));by = string)],",")*"}"
end

_definition_hash(text::AbstractString) = bytes2hex(SHA.sha256(text))

_grams_per_mole(q) = ismissing(q) ? missing : ustrip(uconvert(u"g/mol",q))

function _species_definition(spc::Species)
    key = Dict(_species_key(spc))
    Dict{String,Any}("name" => key["Name"],"charge" => key["Charge"],"formula" => key["Formula"],
        "molecular_weight" => key["MolecularWeight"],"pubchemid" => pubchemid(spc))
end

# The reagent and the species it dissolves into, which are what a reagent refers to.
function _reagent_definition(reagent::Reagent)
    products = [Dict{String,Any}("coefficient" => c,"species" => _species_definition(s)) for (s,c) in dissolution(reagent).products]
    sort!(products;by = p -> (p["species"]["name"],p["species"]["charge"]))
    d = density(reagent)
    Dict{String,Any}("format" => _definition_format,"kind" => "reagent","name" => name(reagent),
        "type" => string(nameof(typeof(reagent))),"molecular_weight" => _grams_per_mole(molecular_weight(reagent)),
        "density" => ismissing(d) ? missing : ustrip(uconvert(u"g/mL",d)),"dissolution" => products)
end

# A strain's definition is the registered entry with everything it refers to, so it can be read without the
# library files: the taxon, the constructs it carries and the species of each marker's agent. A construct
# contributes its `sequence` as written (a path or an accession); the sequence itself is not copied. A strain
# without a registered entry is its name only.
function _source_definition(src::CHESSCore.Source)
    src isa CHESSCore.DocumentSource && return Dict{String,Any}("kind" => "document","document" => src.document,"revision" => src.revision)
    src isa CHESSCore.MeasuredSource && return Dict{String,Any}("kind" => "measured","by" => src.by,"date" => string(src.date))
    Dict{String,Any}("kind" => "estimate","origin" => src.origin)
end

function _property_definition(p::CHESSCore.Property)
    v = p.value
    value = if v isa Unitful.AbstractQuantity
        q = upreferred(v)
        Dict{String,Any}("value" => Float64(ustrip(q)),"unit" => string(unit(q)))
    else
        v
    end
    Dict{String,Any}("value" => value,"note" => p.note,"source" => _source_definition(p.source))
end

_properties_definition(properties) = Dict{String,Any}(String(k) => _property_definition(p) for (k,p) in properties)

function _marker_definition(m::Marker)
    species = try
        [_species_definition(s) for s in CHESSCore.agent_species(m)]
    catch err
        err isa CHESSCore.UnknownEntryError || rethrow()
        Any[]
    end
    sort!(species;by = d -> (d["name"],d["charge"]))
    Dict{String,Any}("kind" => m.kind,"agent" => m.agent,"location" => m.location,"species" => species)
end

_markers_definition(markers) = sort!([_marker_definition(m) for m in markers];by = d -> (d["agent"],d["kind"],something(d["location"],"")))
_aliases_definition(aliases) = sort!([Dict{String,Any}("kind" => a.kind,"value" => a.value) for a in aliases];by = d -> (d["kind"],d["value"]))

function _construct_definition(c::Construct)
    Dict{String,Any}("name" => c.name,"kind" => c.kind,"parent" => c.parent,"origin" => c.origin,"host_range" => c.host_range,
        "sequence" => c.sequence,"markers" => _markers_definition(c.markers),"aliases" => _aliases_definition(c.aliases),"notes" => c.notes)
end

function _taxon_definition(t::Taxon)
    Dict{String,Any}("name" => t.name,"scientific_name" => t.scientific_name,"ncbi_taxon_id" => t.ncbi_taxon_id,
        "gtdb_name" => t.gtdb_name,"properties" => _properties_definition(t.properties))
end

function _strain_definition(s::Strain)
    e = CHESSCore.strain_entry(s)
    e === nothing && return Dict{String,Any}("format" => _definition_format,"kind" => "strain","name" => s.name,"registered" => false)
    Dict{String,Any}("format" => _definition_format,"kind" => "strain","name" => e.name,"registered" => true,
        "display_name" => e.display_name,"taxon" => _taxon_definition(CHESSCore.taxon(e)),"parent" => e.parent,"genotype" => e.genotype,
        "constructs" => sort!([_construct_definition(find_construct(c)) for c in e.constructs];by = d -> d["name"]),
        "markers" => _markers_definition(e.markers),"aliases" => _aliases_definition(e.aliases),"creator" => e.creator,
        "source" => e.source,"notes" => e.notes,"properties" => _properties_definition(e.properties))
end

_species_from_definition(d) = _species_from_row(d["name"],d["charge"],d["formula"],d["molecular_weight"],d["pubchemid"])

_null(x) = ismissing(x) || isnothing(x)

function _species_from_row(name,charge,formula,molecular_weight,cid)
    cid = _null(cid) ? missing : cid
    mw = _null(molecular_weight) ? missing : molecular_weight*u"g/mol"
    if isequal(formula,"opaque")
        return Species(name,charge,ismissing(mw) ? CHESSCore.opaque : CHESSCore.opaque(mw);pubchemid=cid)
    end
    _null(formula) || return Species(name,charge,formula;pubchemid=cid)
    Species(name,charge,mw;pubchemid=cid)
end

# A DNA is stored as a reagent of type "DNA", with no dissolution. Its definition holds what was entered;
# `molecular_weight` is the effective one, entered or calculated.
function _dna_definition(d::DNA)
    Dict{String,Any}("format" => _definition_format,"kind" => "reagent","type" => "DNA","name" => name(d),
        "sequence" => d.sequence,"topology" => ismissing(d.topology) ? missing : string(d.topology),
        "strandedness" => ismissing(d.strandedness) ? missing : string(d.strandedness),"length" => d.length,
        "entered_molecular_weight" => _grams_per_mole(d.entered_weight),"notes" => d.notes,
        "molecular_weight" => _grams_per_mole(molecular_weight(d)))
end

function _dna_from_definition(d)
    value(k) = _null(d[k]) ? missing : d[k]
    symbol_value(k) = _null(d[k]) ? missing : Symbol(d[k])
    weight = value("entered_molecular_weight")
    DNA(d["name"];sequence=value("sequence"),topology=symbol_value("topology"),strandedness=symbol_value("strandedness"),
        length=value("length"),molecular_weight=ismissing(weight) ? missing : weight*u"g/mol",notes=value("notes"))
end

# `new` over `old`: a field left empty in `new` keeps the recorded value. A new sequence replaces the recorded length.
function _merge_dna(old::DNA,new::DNA)
    pick(a,b) = ismissing(b) ? a : b
    sequence = pick(old.sequence,new.sequence)
    length = ismissing(new.sequence) ? pick(old.length,new.length) : new.length
    DNA(new.name;sequence,length,topology=pick(old.topology,new.topology),
        strandedness=pick(old.strandedness,new.strandedness),
        molecular_weight=pick(old.entered_weight,new.entered_weight),notes=pick(old.notes,new.notes))
end

function _reagent_from_definition(d)
    d["type"] == "DNA" && return _dna_from_definition(d)
    typ = getfield(CHESSCore,Symbol(d["type"]))
    mw = _null(d["molecular_weight"]) ? missing : d["molecular_weight"]*u"g/mol"
    rho = _null(d["density"]) ? missing : d["density"]*u"g/mL"
    reagent = typ(d["name"],mw,rho)
    products = Dict(_species_from_definition(p["species"]) => Float64(p["coefficient"]) for p in d["dissolution"])
    isempty(products) || set_dissolution!(reagent,Dissolution(products))
    reagent
end

# The library that defines the entry, found by the display name the stock component carries. `missing` when
# no registered entry has it, as for a component made in code outside a library.
function _origin(::Type{E},display_name::AbstractString) where {E<:CHESSCore.RegistryEntry}
    try
        libraries = String[]
        for e in CHESSCore.entries(E)
            e.display_name == display_name && union!(libraries,entry_origins(E,e.name))
        end
        isempty(libraries) ? missing : join(libraries,",")
    catch
        missing
    end
end

# ---- components that several libraries define ----
#
# A component is a reagent or species identified by its display name (and type, or charge). Libraries that define
# one name identically share the component, and its `Origin` lists them. Libraries that define it differently
# have separate components: the first holds the plain name and the others hold `library/name`.

# The libraries whose entry of `E` with the display name `display` satisfies `matches(library, entry)`, in order.
function _defining_libraries(::Type{E},display::AbstractString,matches::Function) where {E<:CHESSCore.RegistryEntry}
    libraries = String[]
    for (_,definitions) in CHESSCore.registry(E).definitions, (library,entry) in definitions
        entry.display_name == display || continue
        ok = try matches(library,entry) catch; false end
        ok && push!(libraries,library)
    end
    sort!(unique!(libraries))
end

_origin_libraries(origin) = ismissing(origin) || isnothing(origin) || isempty(origin) ? String[] : String.(split(origin,","))

# Which stored component the definition of the libraries `libraries` belongs to, among `rows` (the components of
# one display name, each with `id`, `libraries` and the `hash` of its latest definition):
#   (:same, id)    the definition is the one stored; the libraries join the component's origin
#   (:update, id)  the component is theirs and its definition changes
#   (:new, nothing) a new component is needed
function _choose_component(rows,libraries::Vector{String},hash::AbstractString)
    for r in rows
        r.hash == hash && return (:same,r.id)
    end
    mine = [r for r in rows if !isdisjoint(r.libraries,libraries)]
    isempty(mine) && return (:new,nothing)
    r = first(mine)
    others = setdiff(r.libraries,libraries)
    isempty(others) && return (:update,r.id)
    # the libraries diverged: the one the other depends on keeps the component and its history; between
    # libraries that do not depend on one another, the first to write it keeps it
    if all(o -> any(l -> CHESSCore.library_depends_on(o,l),libraries),others)
        return (:update,r.id)
    elseif all(l -> any(o -> CHESSCore.library_depends_on(l,o),others),libraries)
        return (:new,nothing)
    end
    first(r.libraries) in libraries ? (:update,r.id) : (:new,nothing)
end

# The name a new component of display name `display` is stored under.
function _new_component_name(display::AbstractString,libraries,taken::AbstractSet)
    display in taken || return String(display)
    isempty(libraries) ? String(display) : string(first(libraries),"/",display)
end

"""
    record_definition!(kind, subject_id, definition; origin=missing)

Store a snapshot of `definition` (a `Dict` of plain values) for the reagent (`kind = "Reagent"`, a
`Components.ID`), species (`kind = "Species"`, a `Species.ID`) or strain (`kind = "Strain"`, a `Components.ID`)
`subject_id`, unless the latest snapshot
has the same canonical text. Returns `true` if a snapshot was stored. Snapshots are never changed or
deleted.
"""
function record_definition!(kind::AbstractString,subject_id::Integer,definition::AbstractDict;origin=missing)
    text = _json(definition)
    hash = _definition_hash(text)
    latest = query_db("SELECT Hash FROM Definitions WHERE Kind = ? AND SubjectID = ? ORDER BY RecordedAt DESC, ID DESC LIMIT 1",(kind,subject_id))
    nrow(latest) == 1 && latest[1,1] == hash && return false
    execute_db("INSERT INTO Definitions(Kind,SubjectID,Hash,Definition,Origin,RecordedAt) Values(?,?,?,?,?,?)",
        (kind,subject_id,hash,text,origin,db_time(Dates.now())))
    return true
end

# The definition of `kind`/`subject_id` current at `time`: the latest snapshot recorded at or before it, or the
# first one when `time` is earlier than all of them (the component was uploaded for an experiment that ran
# before it was recorded). `nothing` when there are no snapshots, as in a database written before they existed.
function _definition_at(kind::AbstractString,subject_id::Integer,time::DateTime)
    _table_exists("Definitions") || return nothing
    rows = query_db("""SELECT Definition FROM Definitions WHERE Kind = ? AND SubjectID = ? AND RecordedAt <= ?
        ORDER BY RecordedAt DESC, ID DESC LIMIT 1""",(kind,subject_id,db_time(time)))
    nrow(rows) == 0 && (rows = query_db("SELECT Definition FROM Definitions WHERE Kind = ? AND SubjectID = ? ORDER BY RecordedAt, ID LIMIT 1",(kind,subject_id)))
    nrow(rows) == 0 && return nothing
    JSON.parse(rows[1,1])
end

"""
    definition_history(kind, subject_id)

The snapshots stored for a reagent (`kind = "Reagent"`, by `Components.ID`), species (`"Species"`, by
`Species.ID`) or strain (`"Strain"`, by `Components.ID`), oldest first: `Hash`, `Definition` (the canonical text), `Origin` and `RecordedAt` (a `DateTime`).
"""
function definition_history(kind::AbstractString,subject_id::Integer)
    rows = query_db("SELECT Hash, Definition, Origin, RecordedAt FROM Definitions WHERE Kind = ? AND SubjectID = ? ORDER BY RecordedAt, ID",(kind,subject_id))
    rows.RecordedAt = julia_time.(rows.RecordedAt)
    rows
end

"""
    get_strain_definition(name::AbstractString; time=Dates.now()) -> Union{Dict,Nothing}

The definition of the recorded strain `name` current at `time`, as plain data read from its snapshot: the strain
entry with its taxon, constructs and the species of its marker agents, so it does not depend on the library
files. Before the first snapshot it gives the first one. `nothing` when no snapshot is recorded. Throws
`ArgumentError` if the strain is not in the database.
"""
function get_strain_definition(name::AbstractString;time::DateTime=Dates.now())
    id = query_db("SELECT ComponentID FROM Strains WHERE Name = ?",(name,))
    nrow(id) == 0 && throw(ArgumentError("no strain named \"$name\" is recorded"))
    _definition_at("Strain",id[1,1],time)
end

# The time a reconstruction reads definitions at. The reconstruction functions set it from their `time`
# argument; outside them a component is read as it is now.
const _definition_time = Base.ScopedValues.ScopedValue{Union{Nothing,DateTime}}(nothing)
_current_definition_time() = something(_definition_time[],Dates.now())

# ---- library log ----

const _logged_libraries = IdDict{SQLite.DB,Set{Tuple{String,String,String}}}()

_version_text(v) = isnothing(v) ? "" : string(v)

"""
    log_libraries!()

Record the libraries loaded in this session in the `LibraryLog` of the connected database, if they are not
logged yet: one row for each library name, version and content hash, with the time of the first write. Every
write to the database calls it. Writing with a version older than the newest one logged for the same library
gives a warning. Does nothing for a database without the table.
"""
function log_libraries!()
    db = _current_db[]
    db === nothing && return nothing
    seen = get!(() -> Set{Tuple{String,String,String}}(),_logged_libraries,db)
    for lib in loaded_libraries()
        key = (lib.name,_version_text(lib.version),lib.hash)
        key in seen && continue
        _table_exists("LibraryLog") || return nothing
        push!(seen,key)
        _log_library!(lib)
    end
    return nothing
end

function _log_library!(lib::LoadedLibrary)
    version = _version_text(lib.version)
    logged = query_db("SELECT Version, Hash FROM LibraryLog WHERE Library = ?",(lib.name,))
    any(r -> r.Version == version && r.Hash == lib.hash,eachrow(logged)) && return nothing
    versions = filter(!isnothing,[tryparse(VersionNumber,v) for v in logged.Version])
    newest = isempty(versions) ? nothing : maximum(versions)
    if !isnothing(newest) && !isnothing(lib.version) && lib.version < newest
        @warn "Writing to this database with $(lib.name) $(lib.version), but it has already been written with $(lib.name) $newest. Update $(lib.name)."
    end
    execute_db("INSERT INTO LibraryLog(Library,Version,Hash,Time) Values(?,?,?,?)",(lib.name,version,lib.hash,db_time(Dates.now())))
    return nothing
end

"""
    library_log()

The `LibraryLog` of the connected database, oldest first: `Library`, `Version`, `Hash` and `Time`.
"""
library_log() = query_db("SELECT Library, Version, Hash, Time FROM LibraryLog ORDER BY ID")
