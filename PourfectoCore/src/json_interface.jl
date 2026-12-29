const TYPEKEY = "__type__"

type_tag(T::Type) = string(T)

# BE SURE TO EDIT THESE WHEN DEFINING NEW INSTRUMENTS!!
const INSTRUMENT_TYPES = Dict{String,DataType}(
    "Cobra" => Cobra ,
    "EightChannel"=> EightChannel,
    "Human" => Human,
    "Mantis" => Mantis,
    "Nimbus" => Nimbus,
    "NimbusFourChannel" => NimbusFourChannel,
    "PlateMaster" => PlateMaster,
    "SingleChannel" => SingleChannel,
    "Tempest" => Tempest,
)

for T in subtypes(InstrumentModel)
  INSTRUMENT_TYPES[type_tag(T)] = T
end

# The table above holds what was defined when PourfectoCore loaded. An instrument from another package
# or a script is found among the current subtypes, by the name it was written under or else by its bare
# type name, which has to be unique.
function instrument_type(tag::AbstractString)
    haskey(INSTRUMENT_TYPES,tag) && return INSTRUMENT_TYPES[tag]
    models = subtypes(InstrumentModel)
    matches = filter(T -> type_tag(T) == tag, models)
    if isempty(matches)
        bare = last(split(tag,'.'))
        matches = filter(T -> string(nameof(T)) == bare, models)
    end
    length(matches) == 1 && return only(matches)
    throw(ArgumentError(isempty(matches) ?
        "no instrument model named \"$tag\" is defined; load the package that defines it before loading the file" :
        "several instrument models are named \"$tag\": $(join(matches,", "))"))
end

# Whether `tag` names an instrument model that is defined now, including models defined by packages loaded
# after PourfectoCore. Library data files name their instrument model, and are checked against this.
function is_instrument_model(tag::AbstractString)
    try
        instrument_type(tag)
        true
    catch e
        e isa ArgumentError || rethrow()
        false
    end
end

# The names of the instrument models defined now, for error messages.
instrument_model_names() = join(sort!(unique!([string(nameof(T)) for T in subtypes(InstrumentModel)])),", ")

const ACTUATOR_TYPES = Dict{String,DataType}(
    "ContinuousActuator" => ContinuousActuator,
    "DiscreteActuator"   => DiscreteActuator,
)

const REPEATER_TYPES = Dict{String,DataType}(
    "SingleRepeater" => SingleRepeater,
    "MultiRepeater"  => MultiRepeater,
)

# ConstrainedPosition's `labware` field holds product names (Symbol) directly, so no type registry is needed.


# ----------------------------
# Unitful.Volume helpers
# ----------------------------
function lower_volume(v::Unitful.Volume)
    #convert to ul for consistency
    vμL = uconvert(u"µL", v)
    return Dict(TYPEKEY => "Unitful.Volume",
                "value" => float(ustrip(vμL)),
                "unit"  => "µL")
end

function raise_volume(d::JSON.Object{String,Any})
    d[TYPEKEY] == "Unitful.Volume" || error("Not a Unitful.Volume dict")
    return d["value"] * uparse(d["unit"])
end

# Piston limits are volumes for a liquid piston and masses for a powder piston.
function lower_mass(m::Unitful.Mass)
    #convert to mg for consistency
    return Dict(TYPEKEY => "Unitful.Mass",
                "value" => float(ustrip(uconvert(u"mg", m))),
                "unit"  => "mg")
end

lower_amount(v::Unitful.Volume) = lower_volume(v)
lower_amount(m::Unitful.Mass) = lower_mass(m)

function raise_amount(d::JSON.Object{String,Any})
    d[TYPEKEY] in ("Unitful.Volume","Unitful.Mass") || error("Not a Unitful.Volume or Unitful.Mass dict")
    return d["value"] * uparse(d["unit"])
end

# ----------------------------
# Rational helpers
# ----------------------------
# Stocks built from integers hold Rational amounts, which JSON writes as {"num":1,"den":2}.
# `raise_value` turns those objects back into Rationals, inside dictionaries and arrays too.
raise_value(x) = x
raise_value(v::AbstractVector) = map(raise_value, v)
function raise_value(d::AbstractDict)
    if length(d) == 2 && haskey(d,"num") && haskey(d,"den")
        return Rational(d["num"], d["den"])
    end
    return Dict{String,Any}(k => raise_value(v) for (k,v) in d)
end

# The column of a reagent in a stock table is named for the reagent, which does not say whether that
# reagent is registered in a lab library. `pourcast_to_json` records it for every column.
component_context() = vcat([CHESSCore],CHESSCore.labmodules)

function reagent_records(p::Pourcast)
    held = vcat(source_stocks(p),target_stocks(p),
        (CHESSCore.stock(w) for l in vcat(source_labware(p),target_labware(p)) for w in CHESSCore.wells(l))...)
    records = Dict{String,Any}()
    for r in CHESSCore.all_components(held)
        r isa CHESSCore.Reagent || continue
        records[component_to_string(r)] = reagent_record(r)
    end
    return records
end

function reagent_record(r::CHESSCore.Reagent)
    try
        return Dict("symbol" => string(CHESSCore.symbol(r;context=component_context())))
    catch e
        e isa ArgumentError || rethrow()
        # not registered: the record carries what is known of the reagent, as numbers in g/mol and g/mL
        mw, rho = CHESSCore.molecular_weight(r), CHESSCore.density(r)
        return Dict{String,Any}("type" => string(nameof(typeof(r))),
            "molecular_weight" => ismissing(mw) ? nothing : Float64(ustrip(u"g/mol",mw)),
            "density" => ismissing(rho) ? nothing : Float64(ustrip(u"g/mL",rho)))
    end
end

# `nothing` (JSON null) and an absent key, as in files saved before the values were recorded, are missing.
function record_quantity(record,key,unit)
    v = get(record,key,nothing)
    isnothing(v) ? missing : v*unit
end

# The reagents of the columns, by column name. A registered reagent whose library is not loaded is left
# out, so that its column is parsed by name like any other. A file saved without records gives none.
function raise_reagents(records)
    components = Dict{String,Any}()
    isnothing(records) && return components
    for (column,record) in records
        if haskey(record,"type")
            components[column] = getfield(CHESSCore,Symbol(record["type"]))(column,
                record_quantity(record,"molecular_weight",u"g/mol"),record_quantity(record,"density",u"g/mL"))
        else
            try
                components[column] = reagentparse(record["symbol"];reagent_context=component_context())
            catch e
                e isa ArgumentError || rethrow()
            end
        end
    end
    return components
end

# A labware without a filled well has no row in the labware table, so each labware is also listed by
# product and name.
labware_list(lws) = [(CHESSCore.product(l).name,CHESSCore.name(l)) for l in lws]

# The lot and the attributes of each labware, in the order of `labware_list`. Neither is a part of the
# stock tables. A labware with neither has an empty record.
function labware_details(lws)
    map(lws) do l
        d = Dict{String,Any}()
        isnothing(CHESSCore.lot(l)) || (d["lot"] = CHESSCore.lot_to_dict(CHESSCore.lot(l)))
        atts = CHESSCore.attributes(l)
        isempty(atts) || (d["attributes"] = Dict{String,Any}(string(k) => CHESSCore.attribute_to_dict(v) for (k,v) in atts))
        d
    end
end

function apply_labware_details!(lws,details)
    for (l,d) in zip(lws,details)
        haskey(d,"lot") && (l.lot = CHESSCore.dict_to_lot(Dict{String,Any}(d["lot"])))
        for (_,a) in get(d,"attributes",Dict{String,Any}())
            CHESSCore.set_attribute!(l,CHESSCore.dict_to_attribute(Dict{String,Any}(a)))
        end
    end
    return lws
end

# A DataFrame from one of the tables written by `pourcast_to_json`.
raise_table(j::AbstractString) = mapcols!(raise_value, DataFrame(JSON.parse(j)))

# ----------------------------
# BitMatrix helpers
# ----------------------------
function lower_bitmatrix(M::BitMatrix)
    return Dict(TYPEKEY => "BitMatrix",
                "size" => [size(M,1), size(M,2)],
                "data" => vec(Bool.(M)))
end

function raise_bitmatrix(d::JSON.Object{String,Any})
    d[TYPEKEY] == "BitMatrix" || error("Not a BitMatrix dict")
    m, n = d["size"]
    data = Bool.(d["data"])
    return BitMatrix(reshape(data, m, n))
end

# ----------------------------
# JSON.lower for core types
# ----------------------------
function JSON.lower(p::Piston{A,R}) where {A<:Actuator, R<:RepeaterStyle}
    Dict(
        TYPEKEY => "Piston",
        "actuator" => String(nameof(A)),
        "repeater" => String(nameof(R)),
        "asp" => [lower_amount(p.asp[1]), lower_amount(p.asp[2])],
        "disp" => [lower_amount(p.disp[1]), lower_amount(p.disp[2])],
        "deadPad" => p.deadPad,
        "precision" => ismissing(p.precision) ? nothing : Dict("volumes" => p.precision.volumes, "cvs" => p.precision.cvs, "source" => p.precision.source),
    )
end

JSON.lower(c::PipetteChannel) = Dict(
    TYPEKEY => "Channel",
    "capacity" => lower_volume(c.capacity),
)


function lower_channels(ch::AbstractArray{<:PipetteChannel})
  Dict(
  TYPEKEY => "ChannelSet",
  "size" => collect(size(ch)),
  "data" => vec(collect(ch))
  )
end


function JSON.lower(h::Head{I}) where {I<:InstrumentModel}
    Dict(
        TYPEKEY => "Head",
        "instrument_type" => type_tag(I),
        "pistons" => collect(h.pistons),
        "aspirate_channels" => lower_channels(h.aspirate_channels),
        "aspirate_mask" => lower_bitmatrix(h.aspirate_mask),
        "dispense_channels" => lower_channels(h.dispense_channels),
        "dispense_mask" => lower_bitmatrix(h.dispense_mask),
        "channel_routing" => lower_bitmatrix(h.channel_routing),
        "product" => isnothing(h.product) ? nothing : h.product.name,
    )
end

# A reserved fixture is rebuilt from its product, name and the name of its deck position.
JSON.lower(r::Reserved) = Dict(
    TYPEKEY => "Reserved",
    "product" => CHESSCore.product(r.labware).name,
    "name" => CHESSCore.name(r.labware),
    "position" => r.position.name,
    "slot" => r.slot,
    "waste" => r.waste,
)

JSON.lower(p::EmptyPosition) = Dict(TYPEKEY=>"EmptyPosition", "name"=>p.name)

JSON.lower(p::UnconstrainedPosition) = Dict(
    TYPEKEY=>"UnconstrainedPosition",
    "name"=>p.name,
    "aspirate"=>p.aspirate,
    "dispense"=>p.dispense,
    "plotting_shape"=>p.plotting_shape,
)

function JSON.lower(p::ConstrainedPosition)
    Dict(
        TYPEKEY=>"ConstrainedPosition",
        "name"=>p.name,
        "labware"=>[string(s) for s in collect(p.labware)],
        "slots"=>[p.slots[1], p.slots[2]],
        "aspirate"=>p.aspirate,
        "dispense"=>p.dispense,
        "plotting_shape"=>p.plotting_shape,
    )
end

# Deck is an alias, so encode any deck array as a tagged object
function lower_deck(deck::AbstractArray{<:DeckPosition})
    Dict(
        TYPEKEY => "Deck",
        "size" => collect(size(deck)),
        "data" => vec(collect(deck)),
    )
end

# Configuration{I}
function JSON.lower(c::Configuration{I}) where {I<:InstrumentModel}
    Dict(
        TYPEKEY => "Configuration",
        "instrument_type" => type_tag(I),
        "head" => c.head,
        "deck" => lower_deck(c.deck),
        "settings" => c.settings,  # you must implement JSON.lower + raise_settings for InstrumentSettings
        "instrument" => isnothing(c.instrument) ? nothing : c.instrument.name,
        "reserved" => c.reserved,
    )
end

# ----------------------------
# Raising (parsed Dict -> Julia objects)
# ----------------------------
raise_piston(d::JSON.Object{String,Any}) = begin
    d[TYPEKEY] == "Piston" || error("Not a Piston dict")
    A = ACTUATOR_TYPES[d["actuator"]]
    R = REPEATER_TYPES[d["repeater"]]
    asp1 = raise_amount(d["asp"][1]); asp2 = raise_amount(d["asp"][2])
    disp1 = raise_amount(d["disp"][1]); disp2 = raise_amount(d["disp"][2])
    dead = d["deadPad"]
    pr = get(d,"precision",nothing)
    precision = pr === nothing ? missing : Precision(Float64.(pr["volumes"]),Float64.(pr["cvs"]),pr["source"])
    Piston{A,R}((asp1, asp2), (disp1, disp2), dead, precision)
end

function raise_channel(d::JSON.Object{String,Any}) 
  d[TYPEKEY] == "Channel" || error("Not a Channel dict")
  return PipetteChannel(raise_volume(d["capacity"]))
end

function raise_channels(d::JSON.Object{String,Any})
  d[TYPEKEY] == "ChannelSet" || error("Not a ChannelSet dict")
  data = PipetteChannel[raise_channel(c) for c in d["data"]]
  return reshape(data,Int.(d["size"])...)
end 


function raise_head(d::JSON.Object{String,Any})
    d[TYPEKEY] == "Head" || error("Not a Head dict")
    I = instrument_type(d["instrument_type"])
    pistons  = [raise_piston(p) for p in d["pistons"]]
    aspirate_channels = raise_channels(d["aspirate_channels"])
    aspirate_mask     = raise_bitmatrix(d["aspirate_mask"])
    dispense_channels = raise_channels(d["dispense_channels"])
    dispense_mask     = raise_bitmatrix(d["dispense_mask"])
    channel_routing   = raise_bitmatrix(d["channel_routing"])
    name = get(d,"product",nothing)
    product = isnothing(name) ? nothing : CHESSCore.lookup_entry(CHESSCore.HeadProduct,name)
    Head{I}(pistons, aspirate_channels, aspirate_mask, dispense_channels, dispense_mask, channel_routing, product)
end

function raise_deckpos(d::JSON.Object{String,Any})::DeckPosition
    t = d[TYPEKEY]
    if t == "EmptyPosition"
        return EmptyPosition(d["name"])
    elseif t == "UnconstrainedPosition"
        return UnconstrainedPosition(d["name"], d["aspirate"], d["dispense"], d["plotting_shape"])
    elseif t == "ConstrainedPosition"
        lw = Set{Symbol}(Symbol(s) for s in d["labware"])
        slots = (d["slots"][1], d["slots"][2])
        return ConstrainedPosition(d["name"], lw, slots, d["aspirate"], d["dispense"], d["plotting_shape"])
    else
        error("Unknown DeckPosition __type__: $t")
    end
end

function raise_deck(d::JSON.Object{String,Any})
    d[TYPEKEY] == "Deck" || error("Not a Deck dict")
    data = DeckPosition[raise_deckpos(p) for p in d["data"]]
    return reshape(data, Int.(d["size"])...)
end


function raise_settings(x::JSON.Object{String,Any}) 
    ins = InstrumentSettings()
    for key in keys(x) 
      ins[key] = raise_value(x[key])
    end 
    return ins 
  end 

function raise_configuration(d::JSON.Object{String,Any})
    d[TYPEKEY] == "Configuration" || error("Not a Configuration dict")
    I = instrument_type(d["instrument_type"])
    head = raise_head(d["head"])                 # already encodes instrument_type; registry must match
    deck = raise_deck(d["deck"])
    settings = raise_settings(d["settings"])
    name = get(d,"instrument",nothing)
    instrument = isnothing(name) ? nothing : CHESSCore.lookup_product(name)
    positions = Dict(p.name => p for p in deck)
    reserved = Reserved[Reserved(build_location(CHESSCore.lookup_product(r["product"]),r["name"]),positions[r["position"]],r["slot"],r["waste"])
                        for r in get(d,"reserved",[])]
    return Configuration{I}(head, deck, settings; instrument, reserved)
end

# ----------------------------
# User-facing routines
# ----------------------------
"Lower a Configuration to a JSON string."
config_to_json(cfg::Configuration) = JSON.json(cfg)

"Parse a JSON string back into a Configuration."
function json_to_config(json_str::AbstractString)
    d = JSON.parse(json_str)
    return raise_configuration(d)
end



## My old code 


StructUtils.lowerkey(::JSON.JSONWriteStyle, x::CHESSCore.Reagent) = JSON.json(component_to_string(x))
StructUtils.lowerkey(::JSON.JSONWriteStyle, x::CHESSCore.Strain) = JSON.json(component_to_string(x))
StructUtils.lowerkey(::JSON.JSONWriteStyle, x::CHESSCore.Attribute) = JSON.json(x)
StructUtils.lowerkey(::JSON.JSONWriteStyle, x::DataType) = JSON.json(x)


"""
    pourcast_to_json(p::Pourcast) -> String

Serialize a [`Pourcast`](@ref) to a JSON string.

This converter prepares `Pourcast` contents for JSON encoding by first converting
stocks, labware, and configurations into table-like or dictionary-like representations, then assembling a single dictionary and encoding it with `JSON.json`.
"""
function pourcast_to_json(p::Pourcast)

  

    ss,su = stock_to_df(source_stocks(p))
    ts,tu = stock_to_df(target_stocks(p))

    sl,slu = labware_to_df(source_labware(p))
    tl,tlu = labware_to_df(target_labware(p))





  json_dict = Dict(
    "source_stocks" => (objecttable(ss),objecttable(su)),
    "target_stocks" => (objecttable(ts),objecttable(tu)),
    "source_labware" => (objecttable(sl),objecttable(slu)),
    "target_labware" => (objecttable(tl),objecttable(tlu)),
    "source_labware_list" => labware_list(source_labware(p)),
    "target_labware_list" => labware_list(target_labware(p)),
    "source_labware_details" => labware_details(source_labware(p)),
    "target_labware_details" => labware_details(target_labware(p)),
    "reagents" => reagent_records(p),
    "configurations" => config_to_json.(configs(p)),
    "params" => params(p),
    "model_solution" => model_solution(p),
    "objective_value" => scheduling_objective_value(p)
  )

  return JSON.json(json_dict)
end 


# JSON writes an N-d array as nested column-major lists (the outermost list indexes the last
# dimension), so `stack` over the raised inner lists rebuilds the original shape.
raise_array(x) = x
raise_array(v::AbstractVector) = all(x -> x isa Real, v) ? Float64.(v) : stack(raise_array.(v))


# Rebuild the labware of one side of a Pourcast. `list` is `nothing` in files saved without it, and `details`
# in files saved without lots and attributes.
function raise_labware(table,list,components,details=nothing)
    filled = df_to_labware(raise_table(table[1]),raise_table(table[2]);components=components)
    isnothing(list) && return filled
    lws = Labware[_listed_labware(filled,product_name,name) for (product_name,name) in list]
    isnothing(details) || apply_labware_details!(lws,details)
    return lws
end

function _listed_labware(filled,product_name,name)
    i = findfirst(l -> CHESSCore.name(l) == name && CHESSCore.product(l).name == product_name, filled)
    return isnothing(i) ? build_location(lookup_product(product_name),name) : filled[i]
end


"""
    json_to_pourcast(j::String) -> Pourcast

Deserialize a JSON string produced by [`pourcast_to_json`](@ref) back into a
[`Pourcast`](@ref) instance.

Registered reagents are looked up in CHESSCore and the lab libraries loaded at the time of the call, so
load the libraries the run used first. An unregistered reagent, or one whose library is not loaded,
comes back with its name, molar mass and density, which are saved with it. A file saved before they were recorded gives them as missing.
"""
function json_to_pourcast(j::String)

    json_dict = JSON.parse(j)

    src_stocks = json_dict["source_stocks"]
    tgt_stocks =json_dict["target_stocks"]

    src_labware = json_dict["source_labware"]
    tgt_labware = json_dict["target_labware"]

    components = raise_reagents(get(json_dict,"reagents",nothing))
    stocks_from(t) = df_to_stock(raise_table(t[1]),raise_table(t[2]);components=components)
    ss = stocks_from(src_stocks)
    ts = stocks_from(tgt_stocks)
    sl = raise_labware(src_labware,get(json_dict,"source_labware_list",nothing),components,get(json_dict,"source_labware_details",nothing))
    tl = raise_labware(tgt_labware,get(json_dict,"target_labware_list",nothing),components,get(json_dict,"target_labware_details",nothing))
    # a planning-only Pourcast has no configurations, so the element type has to be given
    c = Configuration[json_to_config(x) for x in json_dict["configurations"]]
    p = json_dict["params"]
    p = ParameterDict(Symbol(k) => raise_value(v) for (k,v) in p)
    for k in (:pourfecto_vesion,:gurobi_version)
        if get(p,k,nothing) isa AbstractString
            p[k] = VersionNumber(p[k])
        end
    end
    if :priority in keys(p) 
        p[:priority] = PriorityDict(p[:priority])
    end 

    obj_val = json_dict["objective_value"]



    m = json_dict["model_solution"]

    m = Dict{Symbol,Any}(Symbol(k) => raise_array(v) for (k,v) in m)

    return Pourcast(ss, ts, sl,tl , c,p,m,obj_val)
end