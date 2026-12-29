

"""
  abstract type Actuator end 

Represents the mechnaism used to move liquid in a Piston. 

"""
abstract type Actuator end 

"""
  abstract type ContinuousActuator <: Actuator end 

Represents a continuous flow mechanism for liquid handler Piston types 

See Also: [`Actuator`](@ref)
"""
abstract type ContinuousActuator <: Actuator end 

"""
  abstract type DiscreteActuator <: Actuator end 

  a discrete shot mechanism for liquid handler Piston types 

See Also: [`Actuator`](@ref)
"""
abstract type DiscreteActuator <: Actuator end 



"""
  abstract type RepeaterStyle  end 

Represents how a liquid handler handles repeated aspirations and dispenses. For example, a single channel pipette must dispense its entire aspirate in one shot, while other liquid handlers can fire repeated shots.  


"""
abstract type RepeaterStyle  end


"""
  abstract type SingleRepeater <: RepeaterStyle end 

SingleRepeater styles require that when a piston dispenses, it dispenses all of its volume in a single shot

See Also: [`RepeaterStyle`](@ref)

"""
abstract type SingleRepeater <: RepeaterStyle end 

"""
  abstract type MultiRepeater <: RepeaterStyle end 

MultiRepeater styles allow the piston to dispense a single aspiration in multiple shots 

See Also: [`RepeaterStyle`](@ref)
"""
abstract type MultiRepeater <: RepeaterStyle end 


# Customize these as the library grows
const ACTUATOR_TYPES = Dict{String,DataType}(
    "ContinuousActuator" => ContinuousActuator,
    "DiscreteActuator"   => DiscreteActuator,
)

const REPEATER_TYPES = Dict{String,DataType}(
    "SingleRepeater" => SingleRepeater,
    "MultiRepeater"  => MultiRepeater,
)


"""
    struct Precision
        volumes::Vector{Float64}
        cvs::Vector{Float64}
        source::String
    end

Reported dispense precision of a piston: the coefficient of variation `cvs[i]` (a fraction, 0.01 for 1%) of a single dispense of `volumes[i]` µL. The CV of a dispense between two points is interpolated linearly in the volume, and a volume outside the table takes the CV of the nearest end point. `source` records where the numbers come from (a datasheet, a publication or a measurement). Attach one to a piston with the `precision` argument of [`Piston`](@ref); [`precision_report`](@ref) reads it.
"""
struct Precision
    volumes::Vector{Float64}
    cvs::Vector{Float64}
    source::String
    function Precision(volumes::AbstractVector{<:Real},cvs::AbstractVector{<:Real},source::AbstractString)
        length(volumes) == length(cvs) > 0 || throw(ArgumentError("a Precision needs one CV per volume and at least one point"))
        issorted(volumes,lt=<=) || throw(ArgumentError("the volumes of a Precision must be positive and strictly increasing"))
        all(>(0),volumes) || throw(ArgumentError("the volumes of a Precision must be positive and strictly increasing"))
        all(>=(0),cvs) || throw(ArgumentError("the CVs of a Precision must be non-negative"))
        new(Float64.(volumes),Float64.(cvs),String(source))
    end
end

"""
    precision_cv(p::Precision, volume::Real) -> Float64

The coefficient of variation of one dispense of `volume` µL.
"""
function precision_cv(p::Precision,volume::Real)
    v, c = p.volumes, p.cvs
    volume <= v[1] && return c[1]
    volume >= v[end] && return c[end]
    i = searchsortedlast(v,volume)
    t = (volume - v[i]) / (v[i+1] - v[i])
    return c[i] + t * (c[i+1] - c[i])
end

"""
  struct Piston{A <: Actuator, R<: RepeaterStyle}
      asp::Tuple{Unitful.Volume,Unitful.Volume}
      disp::Tuple{Unitful.Volume,Unitful.Volume}
      deadPad::Real
      precision::Union{Missing,Precision}
  end

Pistons control how material moves in and out of the Head of an instrument. They are parameterized by an [`Actuator`](@ref) and a [`RepeaterSytle`]. The fields of the piston define their minimum and maximum aspirating and dispensing amounts. The amounts are volumes for a piston that moves liquid, or masses for a piston that moves powder (for example the weighing piston of the `Human` instrument). All four limits of a piston must share one dimension; see [`piston_dimension`](@ref). The `deadPad` field is a multiplicative factor to account for error and miscalibration in the piston. The optional `precision` field (a [`Precision`](@ref), `missing` by default) holds the reported dispense precision of a piston that moves liquid.

"""
struct Piston{A <: Actuator, R<: RepeaterStyle}  
    asp::Tuple{Union{Unitful.Volume,Unitful.Mass},Union{Unitful.Volume,Unitful.Mass}}
    disp::Tuple{Union{Unitful.Volume,Unitful.Mass},Union{Unitful.Volume,Unitful.Mass}}
    deadPad::Real
    precision::Union{Missing,Precision}
    function Piston{A,R}(asp,disp,deadPad,precision::Union{Missing,Precision}=missing) where {A <: Actuator, R <: RepeaterStyle}
        limits = (asp...,disp...)
        all(x-> x isa Unitful.Volume,limits) || all(x-> x isa Unitful.Mass,limits) || error("all of a piston's aspirate and dispense limits must be volumes, or all must be masses")
        ismissing(precision) || all(x-> x isa Unitful.Volume,limits) || throw(ArgumentError("a precision is defined in µL, so only a piston that moves volumes can carry one"))
        new{A,R}(asp,disp,deadPad,precision)
    end
end

"""
    piston_dimension(p::Piston) -> Symbol

`:volume` for a piston that moves liquid and `:mass` for a piston that moves powder. A source stock can only be drawn
through a piston of the matching dimension (see [`amount_unit`](@ref)).
"""
piston_dimension(p::Piston) = p.asp[1] isa Unitful.Mass ? :mass : :volume



function repeater_style(p::Piston{A,R})  where {A,R}
  return R 
end 

function actuator_type(p::Piston{A,R}) where {A,R}
  return A 
end 









"""
struct PipetteChannel
    capacity::Unitful.Volume 
end 

A `PipetteChannel` defines the liquid handler's capacity for carrying liquid. This can be set independent of the piston. 

"""
struct PipetteChannel
    capacity::Unitful.Volume 
    function PipetteChannel(cap) 
        cap > 0u"µL" ? new(cap) : error("channel capacity must be non-negative")
    end 
end 



"""
   abstract type InstrumentModel end

Abstract Supertype to define new instrument models. Each new class of liquid handler should define a
new abstract type. This is a compile-time dispatch tag Pourfecto uses to select the right
masking/scheduling method per liquid-handler model (`Configuration{I}`/`Head{I}`) -- it is unrelated
to `CHESSCore.Instrument`, which represents a physical, database-trackable device located somewhere
in the lab. A single `InstrumentModel` (e.g. `Nimbus`) is not tied to any one physical instance; a lab
could have several physical Nimbus units, all sharing this one dispatch tag.

For example,
```jldoctest
julia>  abstract type NewInstrument <: InstrumentModel end
```
We refer to instances of liquid handlers as a [`Configuration`](@ref) which are parameterized by the abstract instrument type
```jldoctest
julia> Configuration{SingleChannel}
Configuration{SingleChannel}
```

See Also [`Configuration`](@ref)
"""
 abstract type InstrumentModel end




"""
  struct Head{I<:InstrumentModel} <: CHESSCore.Head
    pistons::AbstractArray{<:Piston}
    aspirate_channels::AbstractArray{PipetteChannel}
    aspirate_mask::BitMatrix
    dispense_channels::AbstractArray{PipetteChannel}
    dispense_mask::BitMatrix
    channel_routing::BitMatrix
  end

An instance of a head for a instrument `I`. Heads contain `pistons` that independently control
aspiration and dispensation volumes, and separate `channels`/`mask` pairs for the aspirate and dispense
directions -- some instruments have genuinely different channel topology depending on operation
direction (e.g. Tempest: 8 pistons share one intake channel while aspirating, but fan out to 8
independent nozzles while dispensing), so `pistons` is the one thing shared across both directions
(the same physical plunger draws and dispenses -- see `is_valid_flow`'s `a.piston == d.piston` check),
while channel count/capacity and piston-to-channel connectivity are each direction-specific. The
`Head{I}(pistons,channels,mask)` constructor below covers the common case where both directions share
one topology.

```jldoctest
julia> abstract type ExSingleChannel <: InstrumentModel end

julia> piston = Piston{ContinuousActuator,SingleRepeater}((20u"µL",200u"µL"),(20u"µL",200u"µL"),1);

julia> h = Head{ExSingleChannel}([piston],[PipetteChannel(220u"µL")],trues(1,1));

julia> h isa Head{ExSingleChannel}
true
```

See Also [`Piston`](@ref), [`PipetteChannel`](@ref)

"""
struct Head{I<:InstrumentModel} <: CHESSCore.Head
    pistons::AbstractArray{<:Piston}
    aspirate_channels::AbstractArray{PipetteChannel}
    aspirate_mask::BitMatrix
    dispense_channels::AbstractArray{PipetteChannel}
    dispense_mask::BitMatrix
    # channel_routing[i,j] -- whether liquid entering aspirate channel i physically reaches dispense
    # channel j. The channel (not the piston) is what actually carries the liquid, so this is the
    # right place to record instrument-specific plumbing: identity for the common case (aspirate
    # channel i is dispense channel i -- the same physical nozzle/tip), but a real fan-out for an
    # instrument like Tempest, whose single shared aspirate intake physically connects to all 8
    # independent dispense nozzles.
    channel_routing::BitMatrix
    # The head product this head was built from (see `Configuration(settings)`); `nothing` for a head built in code.
    product::Union{Nothing,CHESSCore.HeadProduct}
    function Head{I}(pistons,aspirate_channels,aspirate_mask,dispense_channels,dispense_mask,channel_routing,product::Union{Nothing,CHESSCore.HeadProduct}=nothing) where I<:InstrumentModel
      p = length(pistons)
      na = length(aspirate_channels)
      nd = length(dispense_channels)
      size(aspirate_mask) == (p,na) || error("aspirate mask size $(size(aspirate_mask)) must match pistons ($p) and aspirate channels ($na)")
      size(dispense_mask) == (p,nd) || error("dispense mask size $(size(dispense_mask)) must match pistons ($p) and dispense channels ($nd)")
      size(channel_routing) == (na,nd) || error("channel_routing size $(size(channel_routing)) must match aspirate channels ($na) and dispense channels ($nd)")
      new{I}(pistons,aspirate_channels,aspirate_mask,dispense_channels,dispense_mask,channel_routing,product)
    end
end

# Convenience constructor for the common case: identical topology in both directions, and aspirate
# channel i IS dispense channel i (same physical nozzle/tip) -- identity routing.
function Head{I}(pistons,channels,mask) where {I<:InstrumentModel}
    n = length(channels)
    routing = falses(n,n)
    for k in 1:n
        routing[k,k] = true
    end
    return Head{I}(pistons,channels,mask,channels,mask,routing)
end

# Asymmetric topology: aspirate/dispense channel counts (and/or their connectivity) genuinely differ,
# so the routing between them must be supplied explicitly rather than assumed to be identity.
function Head{I}(pistons,aspirate_channels,aspirate_mask,dispense_channels,dispense_mask;channel_routing::BitMatrix) where {I<:InstrumentModel}
    return Head{I}(pistons,aspirate_channels,aspirate_mask,dispense_channels,dispense_mask,channel_routing)
end

CHESSCore.product(h::Head) = h.product
CHESSCore.name(h::Head{I}) where I = isnothing(h.product) ? string(I) : h.product.name
CHESSCore.actuatable_attributes(h::Head) = isnothing(h.product) ? Set{Symbol}() : CHESSCore.actuatable_attributes(h.product)
CHESSCore.performable_operations(h::Head) = isnothing(h.product) ? Set{Function}() : CHESSCore.performable_operations(h.product)
CHESSCore.readable_types(h::Head) = isnothing(h.product) ? Set{Symbol}() : CHESSCore.readable_types(h.product)
CHESSCore.is_capable(::Head) = true

# A head is a CHESSCore registry entry but has no `name` field, so it needs its own display method.
function Base.show(io::IO,h::Head{I}) where I
    n = length(h.pistons)
    print(io,"Head{",nameof(I),"}(",isnothing(h.product) ? "" : string(repr(h.product.name),", "),n," piston",n == 1 ? "" : "s",")")
end

pistons(h::Head) = h.pistons
aspirate_channels(h::Head) = h.aspirate_channels
dispense_channels(h::Head) = h.dispense_channels
channel_routing(h::Head) = h.channel_routing
aspirate_mask(h::Head) = h.aspirate_mask
dispense_mask(h::Head) = h.dispense_mask


"""
  abstract type DeckPosition end 

Supertype for deck position definitons

"""
abstract type DeckPosition end 



"""
  struct EmptyPosition <: DeckPosition 
    name::String
  end 

Represents an empty or inaccessible position on the deck. 

"""
struct EmptyPosition <: DeckPosition 
  name::String
end 

"""
  struct UnconstrainedPosition <: DeckPosition
    name::String
    aspirate::Bool
    dispense::Bool
    plotting_shape::String
  end

Represents a position that can hold any number of any labware

"""
struct UnconstrainedPosition <:DeckPosition 
  name::String
  aspirate::Bool
  dispense::Bool
  plotting_shape::String
end 



"""
  struct ConstrainedPosition <: DeckPosition
    name::String
    labware::Set{Symbol}
    slots::Tuple{Int,Int}
    aspirate::Bool
    dispense::Bool
    plotting_shape::String
  end

Represents a position that can hold a set of specified labware products. `labware` holds
product names (e.g. `Set([:Conical15])`), not Julia types.
Constrained positions have specified slots for allowable labware

"""
struct ConstrainedPosition <: DeckPosition
  name::String
  labware::Set{Symbol}
  slots::Tuple{Int,Int}
  aspirate::Bool
  dispense::Bool
  plotting_shape::String
end


slot_grid(x::ConstrainedPosition)= x.slots
slot_grid(::UnconstrainedPosition) = (4,6) # 24 at a time seemed like I reasonable cap when I wrote this.
slot_grid(::EmptyPosition) = (0,0)
labware(x::ConstrainedPosition) = x.labware
labware(::UnconstrainedPosition) = nothing # matches any labware kind -- see can_place(l::Labware,d::UnconstrainedPosition) (instruments/utils.jl), which doesn't consult this at all
labware(::EmptyPosition) = Set{Symbol}()

can_aspirate(::EmptyPosition) = false 
can_aspirate(x::DeckPosition) = x.aspirate
can_dispense(::EmptyPosition) = false
can_dispense(x::DeckPosition) = x.dispense

"""
  Deck = AbstractArray{<:DeckPosition}

Alias for an array of `DeckPosition` objects 

"""
Deck = AbstractArray{<:DeckPosition}







"""
  InstrumentSettings = Dict{String,Any}

Alias for a Dict with settings for a particular instrument 
"""
InstrumentSettings = Dict{String,Any}


"""
    struct Reserved
        labware::Labware
        position::DeckPosition
        slot::Int
        waste::Bool
    end

A fixture that always occupies one slot of a deck position, such as the waste conical of a Nimbus (a tube in a
rack that a CHESS configuration cannot install). Slotting treats the slot as occupied and assigns the
`labware` to it. At most one reserved fixture of a configuration is the `waste` target of blowouts, see
`waste_target`.
"""
struct Reserved
    labware::Labware
    position::DeckPosition
    slot::Int
    waste::Bool
end

"""
    struct Configuration{I<:InstrumentModel}
      head::Head{I}
      deck::Deck
      settings::InstrumentSettings
      instrument::Union{CHESSCore.InstrumentProduct,Nothing}
      reserved::Vector{Reserved}
    end

An instance of a liquid handler instrument with definitions for the head, deck, and other settings.
`instrument` links this `Configuration` to a real, physical `CHESSCore.InstrumentProduct` (e.g.
`CHESSCore.lookup_product("Nimbus")`) when one exists -- `nothing` for configurations with no
database-trackable physical counterpart (e.g. a handheld pipette: `SingleChannel`/`EightChannel`
configs have no stable individual identity/location the way a `Nimbus`/`Cobra` robot does).
`reserved` lists the fixtures that always occupy deck slots.

The configurations of a lab are built from its data by [`Configuration(::PourfectoSettings)`](@ref).

See Also: [`Head`](@ref), [`Deck`](@ref), [`InstrumentSettings`](@ref)

"""
struct Configuration{I<:InstrumentModel}
    head::Head{I}
    deck::Deck
    settings::InstrumentSettings
    instrument::Union{CHESSCore.InstrumentProduct,Nothing}
    reserved::Vector{Reserved}
end

function Configuration{I}(head::Head{I},deck::Deck,settings::InstrumentSettings=InstrumentSettings();
        instrument::Union{CHESSCore.InstrumentProduct,Nothing}=nothing,reserved::Vector{Reserved}=Reserved[]) where {I<:InstrumentModel}
    return Configuration{I}(head,deck,settings,instrument,reserved)
end

reserved(C::Configuration) = C.reserved

head(C::Configuration) = C.head
deck(C::Configuration) = C.deck
settings(C::Configuration) = C.settings
CHESSCore.product(C::Configuration) = C.instrument

"""
    kindname(l::Labware) -> Symbol

The name of the product `l` was built from, as the `Symbol` that deck positions, mask rules and file-name
tables use to say which labware they admit.
"""
kindname(l::Labware) = Symbol(CHESSCore.product(l).name)

get_config_type(::Configuration{I}) where I = I

CHESSCore.name(C::Configuration) = isnothing(C.instrument) ? string(get_config_type(C)) : string(C.instrument.name)


"""
    struct Mask 
        head::Head
        labware::Labware
        asp::Function 
        disp::Function
        asp_positions::Tuple{Integer,Integer}
        disp_positions::Tuple{Integer,Integer}
    end 

Contains all of the mask related objects used to compute flows. We include separate entries for the aspirate and dispnese mask functions becuase they may be different for some liquid handlers. 


"""
struct Mask 
  head::Head
  labware::Labware
  asp::Function 
  disp::Function
  asp_positions::Tuple{Integer,Integer}
  disp_positions::Tuple{Integer,Integer}
end 

head(M::Mask) = M.head 
labware(M::Mask) = M.labware 
asp(M::Mask) = M.asp 
disp(M::Mask) = M.disp 
asp_positions(M::Mask) = M.asp_positions
disp_positions(M::Mask) = M.disp_positions 


# By default a mask is built from the labware entries of the head's instrument model, see `Mask(h::Head{I},l::Labware)` in mask_utils.jl;
# a model with none has a trivial mask, one that does not allow any interface between the head and labware.



abstract type FlowNode end 

struct AspNode <: FlowNode 
  mask::Mask 
  configuration::Configuration
  piston::Integer
  position::Integer 
  AspNode(mask,configuration,piston,position) = position in 1:prod(asp_positions(mask)) && piston in 1:length(pistons(head(mask))) ? new(mask,configuration,piston,position) : error("selected position/piston is not valid")
end 

struct DispNode <: FlowNode 
  mask::Mask
  configuration::Configuration
  piston::Integer
  position::Integer 
  DispNode(mask,configuration,piston,position) = position in 1:prod(disp_positions(mask)) && piston in 1:length(pistons(head(mask))) ? new(mask,configuration, piston,position) : error("selected position/piston is not a valid ")
end 





"""
    PriorityDict = Dict{String,UInt64}

Dictionary type alias mapping reagent identifiers to a priority
rank used during the Pourfecto planning stage.

Lower values represent higher priority (e.g., `1` is higher priority than `2`).
A common convention is to use `typemax(UInt64)` to indicate “lowest priority” or
“effectively no priority preference”.

# Examples
```jldoctest
julia> PriorityDict(
           "sodium"    => 1,
           "potassium" => 1,
           "ethanol"   => 2,
           "water"     => typemax(UInt64),
       )
Dict{String, UInt64} with 4 entries:
  "water"     => 18446744073709551615
  "ethanol"   => 2
  "sodium"    => 1
  "potassium" => 1
"""
const PriorityDict = Dict{String,UInt64}


"""
    ParameterDict = Dict{Symbol,Any}

An Alias for Dict{Symbol,Any} that can be used to store keyword arguments for Pourfecto
"""
ParameterDict = Dict{Symbol,Any}




"""
    Pourcast

A result container for the `pourfecto` workflow. `Pourcast` bundles
the relevant source/target stocks and labware, the instrument configuration set used for scheduling, the parameters supplied to `pourfecto`, and the resulting model solution and objective value.

"""
struct Pourcast
  source_stocks::Vector{<:CHESSCore.Stock}
  target_stocks::Vector{<:CHESSCore.Stock}
  source_labware::Vector{<:CHESSCore.Labware}
  target_labware::Vector{<:CHESSCore.Labware}
  configs::Vector{<:Configuration}
  params::ParameterDict
  model_solution::Dict{Symbol,Any}
  scheduling_objective_value::Real
end


# One line: counts of what the pourcast holds and the objective value. The default display printed every
# stock, labware and model variable, tens of thousands of characters for a real schedule.
function Base.show(io::IO,p::Pourcast)
    print(io,"Pourcast(",length(p.source_stocks)," source stocks, ",length(p.target_stocks)," target stocks, ",
          length(p.source_labware)," source labware, ",length(p.target_labware)," target labware, ",
          length(p.configs)," configurations, objective ",p.scheduling_objective_value,")")
end

function Base.show(io::IO,::MIME"text/plain",p::Pourcast)
    show(io,p)
    get(io,:compact,false) && return
    print(io,"\n  model variables: ",join(sort!(string.(keys(p.model_solution))),", "),
          "\n  parameters: ",length(p.params),"  (see `pourcast_details`)")
end

"""
    pourcast_details(p::Pourcast)
    pourcast_details(io::IO,p::Pourcast)

Print everything a [`Pourcast`](@ref) holds, as the stocks, labware, configurations, parameters and model
variables each print themselves. The display of a pourcast is a short summary; a real schedule prints tens of
thousands of characters in full.
"""
pourcast_details(io::IO,p::Pourcast) = Base.show_default(io,p)
pourcast_details(p::Pourcast) = pourcast_details(stdout,p)

"""
    source_stocks(p::Pourcast) -> Vector{<:CHESSCore.Stock}

Return the source (input) stocks associated with `p`.
"""
source_stocks(p::Pourcast) = p.source_stocks

"""
    target_stocks(p::Pourcast) -> Vector{<:CHESSCore.Stock}

Return the target (output) stocks associated with `p`.
"""
target_stocks(p::Pourcast) =p.target_stocks 

"""
    source_labware(p::Pourcast) -> Vector{<:CHESSCore.Labware}

Return the source labware associated with `p`. The labware also provide the source stocks. They are stored separately because not all pourcasts have associated labware.
"""
source_labware(p::Pourcast) = p.source_labware

"""
    target_labware(p::Pourcast) -> Vector{<:CHESSCore.Labware}

Return the target labware associated with `p`. The labware also provide the target stocks. They are stored separately because not all pourcasts have associated labware.
"""
target_labware(p::Pourcast) = p.target_labware
"""
    configs(p::Pourcast) -> Vector{<:Configuration}

Return the instrument configurations used by pourfecto to schedule the liquid handling operations
"""
configs(p::Pourcast) = p.configs

"""
    params(p::Pourcast) -> ParameterDict

Return the parameter dictionary used to store all metadata from each pourfecto run. 
"""
params(p::Pourcast) = p.params 
"""
    model_solution(p::Pourcast) -> Dict{Symbol,Any}

Return the raw JuMP model output from the pourfecto algorithm. 
"""
model_solution(p::Pourcast) = p.model_solution

"""
    scheduling_objective_value(p::Pourcast) -> Real

Return the objective value achieved by the schedule/plan.
"""
scheduling_objective_value(p::Pourcast) = p.scheduling_objective_value





function get_pourfecto_solution_variable(p::Pourcast,var::Symbol)


  m= model_solution(p) 
    if !in(var,keys(m))
      "variable $(var) not found in pourfecto model"
    end 
  return m[var]
end 


vol_sigdigs(p::Pourcast) = -1 * Int(floor(log10(params(p)[:min_vol_threshold])))
  

"""
    transfers(p::Pourcast)

Return the transfer decision variable(s) from a [`Pourcast`](@ref) solution.

This is an accessor that extracts the solver/model variable stored under
the key `:V` from the pourcast's `model_solution`.


# See also
[`flows`](@ref)
"""
function transfers(p::Pourcast)
  sigdigs = vol_sigdigs(p)
  trfs = get_pourfecto_solution_variable(p,:V)
  trfs = round.(trfs;digits=sigdigs)
  return trfs

end 


"""
    flows(p::Pourcast)

Return the flow decision variable(s) from a [`Pourcast`](@ref) solution.

This is an accessor that extracts the solver/model variable stored under
the key `:Q` from the pourcast's `model_solution`

# See also
[`transfers`](@ref), `get_pourfecto_solution_variable`
"""
function flows(p::Pourcast)
  sigdigs = vol_sigdigs(p)
  flws = get_pourfecto_solution_variable(p,:Q)
  flws = round.(flws;digits=sigdigs)
  return flws 
end 


"""
    slacks(p::Pourcast)

Return the slack decision variable(s) from a [`Pourcast`](@ref) solution.

This is an accessor that extracts the solver/model variable stored under
the key `:slacks` from the pourcast's `model_solution`

"""
function slacks(p::Pourcast)
  return get_pourfecto_solution_variable(p,:slacks)
end 






    


"""
    planned_stocks(p::Pourcast) -> Vector{Stock}

Compute the planned  target stocks from a [`Pourcast`](@ref) solution.

This function reconstructs each target stock as a mixture of the source stocks using
the planned transfer volumes from the solution. Conceptually, for each target `t`:

`planned[t] = Σₛ ( V[s,t] * source_stocks(p)[s] )`

where `V` is the transfer-volume decision variable.

## Details
- Transfer volumes are rounded to a number of digits derived from
  `params(p)[:min_vol_threshold]` to reduce numerical noise:
  `digits = -floor(log10(min_vol_threshold))`.
- Transfer amounts are interpreted in each source's planning unit ([`amount_unit`](@ref)):
  microliters for a liquid source and milligrams for a powder (`Mixture`) source.

## See Also
[`target_stocks`](@ref)
"""
function planned_stocks(p::Pourcast) 

  
  V = transfers(p)

  #=
  if any(V .< 0u"µL")
    V = map(x-> x >= 0u"µL" ? x : 0u"µL" , V) # deals with numerical issues and numbers being negative 
  end 
  =#
  
  S = source_stocks(p) 
  T = target_stocks(p) 
  planned = Stock[]
    for t in eachindex(T) 
        st = Empty() 
        for s in eachindex(S) 
          st += (V[s,t] * amount_unit(S[s])) * S[s]
        end 
      push!(planned,st)
    end 
  return  planned 
end 










