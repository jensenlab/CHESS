"""
    struct Strain <: StockComponent

A lab-named organism: the key of a [`Culture`](@ref)'s biomass entries. A `Strain` holds only its internal
name (`EAL_01`). Everything else known about it (taxon, aliases, parent, genotype, constructs, markers,
properties) is the [`StrainEntry`](@ref) registered under that name, reached with [`strain_entry`](@ref),
[`taxon`](@ref), [`aliases`](@ref), [`lineage`](@ref), [`markers`](@ref) and [`property`](@ref). A strain
with no registered entry is valid: it has no taxon, no markers and no properties.

This mirrors [`Reagent`](@ref) and `ReagentEntry`: the value is cheap to build, copy and use as a
dictionary key, and the data is loaded from the library.

Look a registered strain up by name or alias with `org"NAME"` ([`@org_str`](@ref)) or [`orgparse`](@ref).

See also: [`StockComponent`](@ref) for the dispatch/gathering ancestor `Strain` shares with [`Reagent`](@ref).
"""
struct Strain <: StockComponent
    name::String
    Strain(name::AbstractString) = (isempty(strip(name)) && throw(ArgumentError("a strain needs a name")); new(String(name)))
end

"""
    Property(value, source; note=missing)

One sourced property of a taxon or strain, such as `growth_temperature`. `value` is an integer, a `Bool`, a
string or a `Unitful` quantity depending on the property (see [`property_kinds`](@ref)); `source` is the
`Source` that supports it; `note` is free text, for example the medium a doubling time was measured in.
"""
struct Property
    value::Union{Bool,Int,String,Unitful.AbstractQuantity}
    source::Source
    note::Union{Missing,String}
end
Property(value,source::Source;note=missing) = Property(value,source,note)

"""
    marker_kinds

The kinds of [`Marker`](@ref): `"resistance"` (the organism grows despite the agent), `"auxotrophy"` (the
organism needs the agent supplied) and `"sensitivity"` (the agent counter-selects the organism, as
4-chlorophenylalanine does).
"""
const marker_kinds = ("resistance","auxotrophy","sensitivity")

"""
    Marker(kind, agent, location)

A selectable marker a strain or construct carries. `kind` is one of [`marker_kinds`](@ref). `agent` is the
name of the registered reagent the marker concerns: the selective agent (`"spectinomycin"`) or, for an
auxotrophy, the required nutrient (`"cysteine"`). `location` is `"chromosome"`, the name of the
[`Construct`](@ref) that carries the marker, or `missing` when it is not known.

The agent stands for every species of its reagent's acid-base family, so one marker matches the
protonation forms of an agent; see [`agent_species`](@ref). A marker carries no concentration: the working
concentration of the agent is the property `selection.<agent>` of the taxon or strain; see [`selection`](@ref).
"""
struct Marker
    kind::String
    agent::String
    location::Union{Missing,String}
    function Marker(kind::AbstractString,agent::AbstractString,location::Union{Missing,AbstractString})
        kind in marker_kinds || throw(ArgumentError("unknown marker kind \"$kind\"; the kinds are $(join(marker_kinds,", "))"))
        isempty(strip(agent)) && throw(ArgumentError("a marker needs an agent"))
        new(String(kind),String(agent),ismissing(location) ? missing : String(location))
    end
end

"""
    Alias(kind, value)

An alternative identifier of a strain: a culture collection number (`kind = "ATCC"`), a registry ID
(`"Cellosaurus"`) or a lab shorthand. Every alias resolves to its strain through [`orgparse`](@ref).
"""
struct Alias
    kind::String
    value::String
end

"""
    property_kinds

The properties a taxon or strain may carry, mapped to the kind of value each takes: `:level` (an integer from
1 to 4), `:bool`, `:text`, `:temperature` and `:time` (a quantity written as a string with a unit, such as
`"37 °C"` or `"45 min"`).

| property | kind | on |
|---|---|---|
| `biosafety_level` | `:level` | taxon, strain |
| `risk_group` | `:level` | taxon, strain |
| `recombinant` | `:bool` | strain |
| `growth_temperature` | `:temperature` | taxon, strain |
| `atmosphere` | `:text` | taxon, strain |
| `media` | `:text` | taxon, strain |
| `doubling_time` | `:time` | taxon, strain |
| `selection.<agent>` | `:concentration` | taxon, strain |

`selection.<agent>` is the working concentration of a selective agent, given as a mass concentration such as
`"50 µg/mL"`; `<agent>` is the name of a registered reagent. A file writes it as
`[properties.selection.<agent>]`. See [`selection`](@ref).
"""
const property_kinds = Dict{Symbol,Symbol}(
    :biosafety_level => :level,
    :risk_group => :level,
    :recombinant => :bool,
    :growth_temperature => :temperature,
    :atmosphere => :text,
    :media => :text,
    :doubling_time => :time,
)
const _strain_only_properties = (:recombinant,)

_is_selection(key::Symbol) = startswith(string(key),"selection.") && length(string(key)) > length("selection.")
_known_property(key::Symbol) = haskey(property_kinds,key) || _is_selection(key)

function _read_property_value(g::Fields,key::AbstractString,kind::Symbol)
    if kind === :level
        v = read_integer(g,"value";required=true)
        1 <= v <= 4 || fail(g,"value","$key must be from 1 to 4, got $v")
        v
    elseif kind === :bool
        v = _take(g,"value")
        v isa Bool || fail(g,"value","must be true or false, got $(repr(v))")
        v
    elseif kind === :text
        read_string(g,"value")
    elseif kind === :temperature
        read_quantity(g,"value",u"K";required=true)
    elseif kind === :time
        read_quantity(g,"value",u"s";required=true)
    elseif kind === :concentration
        read_quantity(g,"value",u"g/L";required=true)
    end
end

# The `[properties.<name>]` tables of a taxon or strain file. Each is a value group: its `value`, an optional
# `note`, and a `[properties.<name>.source]` table.
function _read_properties(r::Fields;strain::Bool)
    t = read_table(r,"properties")
    t === missing && return Dict{Symbol,Property}()
    out = Dict{Symbol,Property}()
    for key in sort!(collect(keys(t.table)))
        if key == "selection"
            sel = read_table(t,"selection")
            for agent in sort!(collect(keys(sel.table)))
                g = read_group(sel,agent)
                out[Symbol("selection.",agent)] = Property(_read_property_value(g.fields,"selection.$agent",:concentration),g.source,
                    read_string(g.fields,"note";required=false))
            end
            continue
        end
        sym = Symbol(key)
        haskey(property_kinds,sym) || fail(t,key,"unknown property; the properties are $(join(sort!([string.(keys(property_kinds))...;"selection.<agent>"]),", "))")
        !strain && sym in _strain_only_properties && fail(t,key,"$key applies to a strain, not a taxon")
        g = read_group(t,key)
        value = _read_property_value(g.fields,key,property_kinds[sym])
        note = read_string(g.fields,"note";required=false)
        out[sym] = Property(value,g.source,note)
    end
    out
end

# `location` is where a marker without one sits: a construct's markers sit on the construct, and a strain's
# marker without a location has an unknown location.
function _read_markers(r::Fields;location::Union{Missing,AbstractString})
    tables = read_tables(r,"marker")
    tables === missing && return Marker[]
    map(tables) do t
        kind = read_string(t,"kind")
        kind in marker_kinds || fail(t,"kind","unknown marker kind \"$kind\"; the kinds are $(join(marker_kinds,", "))")
        Marker(kind,read_string(t,"agent"),coalesce(read_string(t,"location";required=false),location))
    end
end

function _read_aliases(r::Fields)
    tables = read_tables(r,"alias")
    tables === missing ? Alias[] : [Alias(read_string(t,"kind"),read_string(t,"value")) for t in tables]
end

"""
    Taxon

The data-file form of a kind of organism, such as *Examplococcus alpha*: one file in a library's `taxa/`
directory, named by the label strains refer to it by (`Examplococcus_alpha.toml`). The counterpart of
`SpeciesEntry` for organisms.

```toml
scientific_name = "Examplococcus alpha"
ncbi_taxon_id = 999999001     # optional
gtdb_name = "..."             # optional; the Genome Taxonomy Database name where it differs from NCBI

[properties.growth_temperature]
value = "37 °C"
[properties.growth_temperature.source]
kind = "document"
document = "XCC-0001 product sheet"
revision = "retrieved 2026-12"
```

A taxon's properties are the defaults of its strains; see [`property`](@ref). An isolate with no formal species
attaches to the lowest rank that exists, such as a genus.
"""
struct Taxon <: RegistryEntry
    name::String
    scientific_name::String
    ncbi_taxon_id::Union{Missing,Int}
    gtdb_name::Union{Missing,String}
    properties::Dict{Symbol,Property}
end

registry_name(::Type{Taxon}) = :taxa

Taxon(name::AbstractString;scientific_name::AbstractString=name,ncbi_taxon_id=missing,gtdb_name=missing,
    properties=Dict{Symbol,Property}()) = Taxon(String(name),String(scientific_name),ncbi_taxon_id,gtdb_name,properties)

function parse_entry(::Type{Taxon},name::String,r::Fields)
    Taxon(name,read_string(r,"scientific_name"),read_integer(r,"ncbi_taxon_id"),
        read_string(r,"gtdb_name";required=false),_read_properties(r;strain=false))
end

"""
    Construct

The data-file form of a DNA construct such as a plasmid: one file in a library's `constructs/` directory.

```toml
kind = "plasmid"
parent = "pEX1"               # optional: the construct it was made from
origin = "pEX0"               # optional
host_range = "Gram-positive and Gram-negative"   # optional
sequence = "sequences/pEX2.gb"                   # optional path or accession of the sequence file
notes = "..."                                    # optional

[[alias]]                                        # optional: other identifiers, such as sheet notation
kind = "sheet"                                   # that is unsafe in a file name
value = "pEX2 (Δcat)"

[[marker]]
kind = "resistance"
agent = "spectinomycin"                          # a registered reagent
```

The markers of a construct have the construct's name as their location. `sequence` is a link; the sequence is
not held in the entry. A construct is found by its name or an alias with [`find_construct`](@ref), which is
how a strain's `constructs` list resolves it.
"""
struct Construct <: RegistryEntry
    name::String
    kind::String
    parent::Union{Missing,String}
    origin::Union{Missing,String}
    host_range::Union{Missing,String}
    sequence::Union{Missing,String}
    markers::Vector{Marker}
    aliases::Vector{Alias}
    notes::Union{Missing,String}
end

registry_name(::Type{Construct}) = :constructs

Construct(name,kind,parent,origin,host_range,sequence,markers,notes) =
    Construct(name,kind,parent,origin,host_range,sequence,markers,Alias[],notes)

function parse_entry(::Type{Construct},name::String,r::Fields)
    Construct(name,read_string(r,"kind"),read_string(r,"parent";required=false),read_string(r,"origin";required=false),
        read_string(r,"host_range";required=false),read_string(r,"sequence";required=false),
        _read_markers(r;location=name),_read_aliases(r),read_string(r,"notes";required=false))
end

function validate(c::Construct)
    for m in c.markers
        m.location == c.name || throw(ArgumentError("construct \"$(c.name)\" has a marker located at \"$(m.location)\"; a construct's markers sit on the construct"))
    end
    ismissing(c.parent) || c.parent != c.name || throw(ArgumentError("construct \"$(c.name)\" is its own parent"))
    taken = Dict{String,String}() # identifier => the construct that owns it
    for other in values(registry(Construct).entries)
        other.name == c.name && continue
        taken[other.name] = other.name
        for a in other.aliases
            taken[a.value] = other.name
        end
    end
    for id in vcat([c.name],[a.value for a in c.aliases])
        owner = get(taken,id,nothing)
        owner === nothing || throw(ArgumentError("\"$id\" already identifies the construct \"$owner\"; names and aliases must be unique"))
    end
    nothing
end

"""
    find_construct(identifier) -> Construct

The registered construct whose name or alias is `identifier`. Throws `ArgumentError` when there is none.
"""
function find_construct(identifier::AbstractString)
    entries = registry(Construct).entries
    haskey(entries,identifier) && return entries[identifier]
    for e in values(entries), a in e.aliases
        a.value == identifier && return e
    end
    throw(ArgumentError("no construct is registered with the name or alias \"$identifier\""))
end

"""
    StrainEntry

The data-file form of a [`Strain`](@ref): one file in a library's `strains/` directory, named by the strain's
internal name (`EAL_01.toml`).

```toml
display_name = "Examplococcus alpha 01"
taxon = "Examplococcus_alpha"       # a taxa/ file
parent = "EAL_00"                    # optional: the strain it was derived from
genotype = "S3: P1-reporter"       # optional free-text description of the genome modifications
constructs = ["pEX2"]               # optional: constructs/ files the strain carries
creator = "ABC"                      # optional
source = "A. Colleague"              # optional: where the strain came from
notes = "..."                        # optional

[[alias]]
kind = "XCC"
value = "XCC-0001"

[[marker]]                           # markers not carried by a construct
kind = "resistance"                  # resistance, auxotrophy or sensitivity
agent = "spectinomycin"              # a registered reagent
location = "chromosome"              # optional; the location is unknown when it is left out

[properties.selection.spectinomycin] # working concentration of a selective agent
value = "400 µg/mL"
[properties.selection.spectinomycin.source]
kind = "document"
document = "Strains.xlsx"
revision = "retrieved 2026-12"

[properties.recombinant]
value = true
[properties.recombinant.source]
kind = "document"
document = "Strains.xlsx"
revision = "retrieved 2026-12"
```

Markers are not inherited through `parent`: a strain lists the markers it has. See [`markers`](@ref). `constructs`
names constructs by name or alias.
"""
struct StrainEntry <: RegistryEntry
    name::String
    display_name::String
    taxon::String
    parent::Union{Missing,String}
    genotype::Union{Missing,String}
    constructs::Vector{String}
    markers::Vector{Marker}
    aliases::Vector{Alias}
    creator::Union{Missing,String}
    source::Union{Missing,String}
    notes::Union{Missing,String}
    properties::Dict{Symbol,Property}
end

registry_name(::Type{StrainEntry}) = :strains

# For entries built in code (tests, scripts) rather than read from a file; `taxon` must be registered.
StrainEntry(name::AbstractString;taxon::AbstractString,display_name::AbstractString=name,parent=missing,genotype=missing,
    constructs=String[],markers=Marker[],aliases=Alias[],creator=missing,source=missing,notes=missing,
    properties=Dict{Symbol,Property}()) =
    StrainEntry(String(name),String(display_name),String(taxon),parent,genotype,constructs,markers,aliases,creator,source,notes,properties)

function parse_entry(::Type{StrainEntry},name::String,r::Fields)
    aliases = _read_aliases(r)
    StrainEntry(name,read_string(r,"display_name"),read_string(r,"taxon"),read_string(r,"parent";required=false),
        read_string(r,"genotype";required=false),read_strings(r,"constructs"),_read_markers(r;location=missing),aliases,
        read_string(r,"creator";required=false),read_string(r,"source";required=false),read_string(r,"notes";required=false),
        _read_properties(r;strain=true))
end

function validate(e::StrainEntry)
    try
        lookup_entry(Taxon,e.taxon)
        foreach(find_construct,e.constructs)
    catch err
        err isa UnknownEntryError || err isa ArgumentError || rethrow()
        throw(ArgumentError("strain \"$(e.name)\": "*(err isa ArgumentError ? err.msg : sprint(showerror,err))))
    end
    ismissing(e.parent) || e.parent != e.name || throw(ArgumentError("strain \"$(e.name)\" is its own parent"))
    held = Set{String}(["chromosome"])
    for c in e.constructs
        construct = find_construct(c)
        push!(held,c,construct.name,(a.value for a in construct.aliases)...)
    end
    for m in e.markers
        (ismissing(m.location) || m.location in held) ||
            throw(ArgumentError("strain \"$(e.name)\": a marker is located at \"$(m.location)\", which is neither \"chromosome\" nor one of its constructs"))
    end
    taken = Dict{String,String}() # identifier => the strain that owns it
    for other in values(registry(StrainEntry).entries)
        other.name == e.name && continue
        taken[other.name] = other.name
        for a in other.aliases
            taken[a.value] = other.name
        end
    end
    for id in vcat([e.name],[a.value for a in e.aliases])
        owner = get(taken,id,nothing)
        owner === nothing || throw(ArgumentError("\"$id\" already identifies the strain \"$owner\"; names and aliases must be unique"))
    end
    nothing
end

"""
    strain_value(entry::StrainEntry) -> Strain

The [`Strain`](@ref) a [`StrainEntry`](@ref) describes.
"""
function strain_value(e::StrainEntry)
    for (key,v) in registry(StrainEntry).entries
        v === e && return Strain(key)
    end
    Strain(e.name)
end

"""
    check_organism_registries()

Check the references between registered taxa, constructs and strains that cannot be checked as each entry
loads, because an entry may refer to another of its own registry that loads later: every `parent` of a
construct or strain exists, no lineage loops, every strain's construct and taxon exist, and every marker
agent and `selection.<agent>` property names a registered reagent. Throws
`ArgumentError` listing every problem with its file. [`register_lab`](@ref) calls it after loading a library.
"""
function check_organism_registries()
    problems = String[]
    in_file(E,n) = (files = [f for ((_,name),f) in registry(E).files if name == n && !isempty(f)];
        isempty(files) ? "" : " (in $(join(sort!(files),", ")))")
    constructs = registry(Construct).entries
    strains = registry(StrainEntry).entries
    for (set,label,E) in ((constructs,"construct",Construct),(strains,"strain",StrainEntry))
        for (n,e) in set
            ismissing(e.parent) && continue
            haskey(set,e.parent) || push!(problems,"$label \"$n\" has parent \"$(e.parent)\", which is not registered"*in_file(E,n))
        end
        for n in keys(set)
            seen = Set{String}()
            cur = n
            while haskey(set,cur) && !ismissing(set[cur].parent)
                cur in seen && (push!(problems,"the lineage of $label \"$n\" loops through \"$cur\""*in_file(E,n)); break)
                push!(seen,cur)
                cur = set[cur].parent
            end
        end
    end
    for (n,e) in strains
        has_entry(Taxon,e.taxon) || push!(problems,"strain \"$n\" has taxon \"$(e.taxon)\", which is not registered"*in_file(StrainEntry,n))
        for c in e.constructs
            try
                find_construct(c)
            catch err
                err isa ArgumentError || rethrow()
                push!(problems,"strain \"$n\" carries construct \"$c\", which is not registered"*in_file(StrainEntry,n))
            end
        end
    end
    reagents = registry(ReagentEntry).entries
    for (set,label,E) in ((constructs,"construct",Construct),(strains,"strain",StrainEntry))
        for (n,e) in set, m in e.markers
            haskey(reagents,m.agent) || push!(problems,"$label \"$n\" has a marker with agent \"$(m.agent)\", which is not a registered reagent"*in_file(E,n))
        end
    end
    for (n,e) in strains, key in keys(e.properties)
        _is_selection(key) || continue
        agent = String(key)[length("selection.")+1:end]
        haskey(reagents,agent) || push!(problems,"strain \"$n\" has the property $key, but \"$agent\" is not a registered reagent"*in_file(StrainEntry,n))
    end
    for (n,t) in registry(Taxon).entries, key in keys(t.properties)
        _is_selection(key) || continue
        agent = String(key)[length("selection.")+1:end]
        haskey(reagents,agent) || push!(problems,"taxon \"$n\" has the property $key, but \"$agent\" is not a registered reagent"*in_file(Taxon,n))
    end
    isempty(problems) || throw(ArgumentError("organism registries are inconsistent:\n  "*join(sort!(unique(problems)),"\n  ")))
    nothing
end

# --- looking strains up -------------------------------------------------------------------------------------

"""
    strain_entry(s::Strain) -> Union{StrainEntry,Nothing}

The registered [`StrainEntry`](@ref) of `s`, or `nothing` for a strain that is not registered.
"""
strain_entry(s::Strain) = get(registry(StrainEntry).entries,s.name,nothing)

"""
    find_strain(identifier) -> Strain

The registered strain whose name or alias is `identifier`. Throws `ArgumentError`, with the closest names,
when there is none.
"""
function find_strain(identifier::AbstractString)
    entries = registry(StrainEntry).entries
    haskey(entries,identifier) && return Strain(identifier)
    # a short name several libraries define differently is an error, and `library/name` names one of them
    has_entry(StrainEntry,identifier) && return Strain(registered_name(StrainEntry,identifier))
    for e in values(entries), a in e.aliases
        a.value == identifier && return Strain(e.name)
    end
    candidates = sort!(collect(keys(entries)))
    close = filter(c -> StringDistances.compare(String(identifier),c,StringDistances.Levenshtein()) >= 0.5,candidates)
    hint = isempty(close) ? "" : "\nDid you mean: $(join(first(close,4),", "))?"
    throw(ArgumentError("no strain is registered with the name or alias \"$identifier\"$hint"))
end

"""
    orgparse(str; org_context=nothing)

The registered [`Strain`](@ref) named or aliased by `str`, ignoring surrounding whitespace and parentheses.
The non-macro form of [`@org_str`](@ref). Strains are registered in one place, so `org_context` is accepted
for compatibility with the other `*parse` functions and has no effect.
"""
function orgparse(str::AbstractString;org_context=nothing)
    s = strip(str)
    while startswith(s,"(") && endswith(s,")")
        s = strip(s[2:end-1])
    end
    find_strain(s)
end

"""
    @org_str(identifier)

String macro to recall a registered [`Strain`](@ref) by name or alias, for example `org"EAL_01"` or
`org"XCC 0001"`. The lookup runs when the expression is evaluated, so the strain must already be
registered by then. Throws `ArgumentError` if none matches.

See also: [`orgparse`](@ref) for the non-macro form.
"""
macro org_str(identifier)
    :($(GlobalRef(CHESSCore,:orgparse))($identifier))
end

# --- reading what is known about a strain -------------------------------------------------------------------

"""
    taxon(s::Strain) -> Union{Taxon,Nothing}
    taxon(e::StrainEntry) -> Taxon

The [`Taxon`](@ref) of a strain, or `nothing` when the strain is not registered.
"""
taxon(e::StrainEntry) = lookup_entry(Taxon,e.taxon)
function taxon(s::Strain)
    e = strain_entry(s)
    e === nothing ? nothing : taxon(e)
end

"""
    aliases(s::Strain) -> Vector{Alias}

The aliases of a registered strain; empty when it is not registered.
"""
function aliases(s::Strain)
    e = strain_entry(s)
    e === nothing ? Alias[] : e.aliases
end

"""
    parent_strain(s::Strain) -> Union{Strain,Nothing}

The strain `s` was derived from, or `nothing`.
"""
function parent_strain(s::Strain)
    e = strain_entry(s)
    (e === nothing || ismissing(e.parent)) ? nothing : Strain(e.parent)
end

"""
    lineage(s::Strain) -> Vector{Strain}

`s` followed by its parent, its parent's parent and so on to the root. Throws `ArgumentError` if the lineage
loops.
"""
function lineage(s::Strain)
    out = [s]
    cur = parent_strain(s)
    while cur !== nothing
        cur in out && throw(ArgumentError("the lineage of strain \"$(s.name)\" loops through \"$(cur.name)\""))
        push!(out,cur)
        cur = parent_strain(cur)
    end
    out
end

"""
    genotype(s::Strain) -> Union{String,Missing}

The free-text description of the genome modifications of a registered strain, or `missing`.
"""
function genotype(s::Strain)
    e = strain_entry(s)
    e === nothing ? missing : e.genotype
end

"""
    constructs(s::Strain) -> Vector{Construct}

The [`Construct`](@ref)s a registered strain carries; empty when it is not registered.
"""
function constructs(s::Strain)
    e = strain_entry(s)
    e === nothing ? Construct[] : [find_construct(c) for c in e.constructs]
end

"""
    markers(s::Strain) -> Vector{Marker}
    markers(c::Construct) -> Vector{Marker}

The markers of a strain: those its constructs declare followed by its own explicit markers. They are not
inherited from the parent strain, since an edit can remove a marker the parent carried. A strain that is not
registered has none.
"""
markers(c::Construct) = c.markers
function markers(s::Strain)
    e = strain_entry(s)
    e === nothing && return Marker[]
    vcat([markers(find_construct(c)) for c in e.constructs]...,e.markers)
end

function entry_warnings(e::StrainEntry)
    problems = String[]
    ismissing(e.creator) && push!(problems,"has no creator")
    ismissing(e.source) && push!(problems,"has no source")
    ismissing(property(e,:biosafety_level)) && push!(problems,"has no biosafety level")
    problems
end

"""
    property(x, key::Symbol) -> Union{Property,Missing}

The [`Property`](@ref) `key` (see [`property_kinds`](@ref); `Symbol("selection.kanamycin")` is the working
concentration of kanamycin) of a strain, taxon or strain entry. A strain's own
value overrides its taxon's; the result is `missing` when neither states it. Properties are never defaulted.
"""
property(t::Taxon,key::Symbol) = get(t.properties,key,missing)
function property(e::StrainEntry,key::Symbol)
    _known_property(key) || throw(ArgumentError("unknown property :$key"))
    haskey(e.properties,key) ? e.properties[key] : property(taxon(e),key)
end
function property(s::Strain,key::Symbol)
    e = strain_entry(s)
    if e === nothing
        _known_property(key) || throw(ArgumentError("unknown property :$key"))
        return missing
    end
    property(e,key)
end

"""
    selection(x, agent) -> Union{Property,Missing}

The working concentration of the selective `agent` (a reagent name) for a strain, taxon or strain entry, as
a [`Property`](@ref) of mass concentration: the strain's own value, else its taxon's, else `missing`.
Equivalent to `property(x, Symbol("selection.", agent))`.
"""
selection(x,agent::AbstractString) = property(x,Symbol("selection.",agent))

"""
    agent_species(m::Marker; lab=CHESSCore) -> Vector{Species}

The species a [`Marker`](@ref)'s agent can take in a medium: the species of its reagent's acid-base family
when the reagent has one (ampicillin: cation, neutral and anion), otherwise the species the reagent
dissolves into. A marker matches a medium that holds any of them. `lab` is the lab module the reagent's
chemistry is built in. Throws `UnknownEntryError` when the agent is not a registered reagent.
"""
function agent_species(m::Marker;lab::Module=CHESSCore)
    e = lookup_entry(ReagentEntry,m.agent)
    own = collect(keys(last(reagent_chemistry(lab,e)).products))
    ismissing(e.acid_base) && return own
    map(e.acid_base.species) do label
        if label == "@identity"
            only(own)
        elseif startswith(label,"@identity:")
            only(keys(last(reagent_chemistry(lab,lookup_entry(ReagentEntry,label[length("@identity:")+1:end]))).products))
        else
            _registered_species(label)
        end
    end
end

"""
    name(s::Strain)

The display name of a strain: its entry's `display_name` when registered, otherwise its internal name.
"""
function name(s::Strain)
    e = strain_entry(s)
    e === nothing ? s.name : e.display_name
end

Base.show(io::IO,s::Strain) = print(io,s.name)
