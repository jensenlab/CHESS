
function in_mask_bounds(L::Tuple{Integer,Integer},P::Tuple{Integer,Integer},H::Tuple{Integer,Integer},w::Integer,p::Integer,c::Integer)
    1 <= w <= prod(L) || return false 
    1 <= p <= prod(P) || return false 
    1 <= c <= prod(H) || return false 
    return true 
end 

function cartesian(x::Tuple{Integer,Integer},i::Integer)
    return Tuple(CartesianIndices(x)[i])
end 


function linear_to_cartesian(L::Tuple{Integer,Integer},P::Tuple{Integer,Integer},H::Tuple{Integer,Integer},w::Integer,p::Integer,c::Integer)
        wi,wj = cartesian(L,w) 
        pm,pn = cartesian(P,p) # not using pi and pj because of the constant pi 
        ci,cj = cartesian(H,c)
        return wi,wj,pm,pn,ci,cj 
end 



"""
    effective_head_size(h::Head,l::Labware,direction::Symbol)

The effective channel-grid size to use when computing positions/masks for `h`/`l` in `direction`.
Defaults to the raw head size (no collapsing). Some instruments (e.g. `EightChannel`/`PlateMaster`)
are sometimes paired with a labware kind whose grid is smaller than the head's channel count in some
dimension -- only ever for a `(head,labware kind)` pairing already declared safe by the calling `Mask`
branch's own kind list -- and override this to clamp the effective size down to the labware's own
extent in that dimension. `compute_positions` and `sliding_window_mask` both consult this single
function, so the position-count and the mask predicate can never drift out of sync with each other.
"""
effective_head_size(h::Head,l::Labware,direction::Symbol) = compute_mask_sizes(h,l,direction)[1]

function compute_positions(h::Head,l::Labware,direction::Symbol;kwargs...)
    return compute_positions(effective_head_size(h,l,direction), CHESSCore.shape(l);kwargs...)
end



function compute_positions(H::Tuple{Int64,Int64}, L::Tuple{Int64,Int64}; v_out::Bool=false,h_out::Bool=false, v_spacing::Integer = 1, h_spacing::Integer=1)




r_adj = v_out ? v_spacing * H[1] -1 - (v_spacing-1) : - v_spacing *H[1] + 1 + (v_spacing -1)
c_adj = h_out ? h_spacing * H[2] -1 -(h_spacing-1) : -h_spacing * H[2] + 1 +(h_spacing -1)

return max.(L .+ (r_adj,c_adj), (0,0))
    


end 


function compute_mask_sizes(h::Head, l::Labware, direction::Symbol)
        direction in (:aspirate,:dispense) || error("direction must be :aspirate or :dispense, got $direction")
        ch = direction == :aspirate ? aspirate_channels(h) : dispense_channels(h)
        H = size(ch)
        if H isa Tuple{Integer} # finds case where the channels are just a vector. Size returns a tuple (x,)
            H = (H[1],1)
        end
        L = CHESSCore.shape(l) # CHESSCore function
        return H,L
end


"""
    sliding_window_mask(h::Head,l::Labware,direction::Symbol; v_spacing=1,h_spacing=1,v_out=false,h_out=false)

Build the `(predicate,positions)` pair for the sliding-window mask archetype -- the head's channel
grid (spaced `v_spacing`/`h_spacing` well-units apart, optionally overhanging the labware edge via
`v_out`/`h_out`) slides across the labware's well grid. Covers every `Mask` branch except the
undifferentiated-well case (see `blanket_mask`); a single-channel head reduces to a plain point match
automatically (the spacing term vanishes when `H[d]=1`), so there is no separate case to hand-write.

Per dimension, if `effective_head_size` collapsed (the head is wider/taller than the labware in that
dimension -- only for a pairing already declared safe by the calling `Mask` branch's kind list), the
channel term is dropped from the predicate: any channel is valid, matching the position-count that
already clamped for the same reason.
"""
function sliding_window_mask(h::Head,l::Labware,direction::Symbol; v_spacing::Integer=1,h_spacing::Integer=1,v_out::Bool=false,h_out::Bool=false)
    H,L = compute_mask_sizes(h,l,direction)
    Heff = effective_head_size(h,l,direction)
    positions = compute_positions(Heff,L;v_spacing,h_spacing,v_out,h_out)
    predicate = function(well::Integer,position::Integer,channel::Integer)
        in_mask_bounds(L,positions,H,well,position,channel) || return false
        wi,wj,pm,pn,ci,cj = linear_to_cartesian(L,positions,H,well,position,channel)
        wi_expected = Heff[1]==H[1] ? pm + v_spacing*(ci-1) - (v_out ? v_spacing*(H[1]-1) : 0) : pm
        wj_expected = Heff[2]==H[2] ? pn + h_spacing*(cj-1) - (h_out ? h_spacing*(H[2]-1) : 0) : pn
        return wi == wi_expected && wj == wj_expected
    end
    return predicate, positions
end

"""
    blanket_mask(h::Head,l::Labware,direction::Symbol)

Build the `(predicate,positions)` pair for the blanket mask archetype: any in-bounds
`(well,position,channel)` combination is valid, with no further geometric discrimination -- for a
single, undifferentiated well (e.g. a deep reservoir) that multiple channels/positions may validly
touch at once.
"""
function blanket_mask(h::Head,l::Labware,direction::Symbol)
    H,L = compute_mask_sizes(h,l,direction)
    positions = compute_positions(h,l,direction)
    predicate = (well::Integer,position::Integer,channel::Integer) -> in_mask_bounds(L,positions,H,well,position,channel)
    return predicate, positions
end

"""
    MaskRule(kinds, direction, archetype, kwargs)

One rule of an instrument's labware table: `kinds` says which labware the rule covers, `direction`
(`:aspirate`/`:dispense`) which use it allows and `archetype` (`:sliding_window`/`:blanket`) how the mask is
built, with `kwargs` (spacing/overhang keywords for `:sliding_window`; ignored for `:blanket`). `kinds` is a
`Set{Symbol}` of product names, `:all` (no restriction, as for a hand-held pipette) or `:grid`: every labware
whose wells form a grid that the head reaches, with the channel spacing worked out from the head's channel
pitch and the well pitch of the labware (see [`LabwareAllowance`](@ref)).

The rules of an instrument model are data, the loaded [`LabwareAllowance`](@ref) entries for the model, see
[`mask_rules`](@ref). [`build_mask_from_rules`](@ref) consumes them to build a real `Mask`, and the same table
can be walked generically with [`resolve_rule`](@ref) to derive which labware a head operates or to
independently verify its `Mask` output -- see `Pourfecto/test/masks.jl`.
"""
struct MaskRule
    kinds::Union{Set{Symbol},Symbol}
    direction::Symbol
    archetype::Symbol
    kwargs::NamedTuple
end

# the distance between the centres of neighbouring wells, in mm, for the rows (along y) and the columns (along x) of
# a labware product, `missing` where a direction has a single well
const well_pitch_cache = IdDict{CHESSCore.LabwareProduct,NTuple{2,Union{Missing,Float64}}}()
function well_pitch(p::CHESSCore.LabwareProduct)
    get!(well_pitch_cache,p) do
        fused = CHESSCore._fused_slots(p)
        any(s -> ismissing(s.centre),fused) && return (missing,missing)
        step(values) = (v = sort!(unique(round.(values;digits=3))); length(v) > 1 ? minimum(diff(v)) : missing)
        (step([s.centre[2] for s in fused]),step([s.centre[1] for s in fused]))
    end
end

# the pitch of the channels of `h` in `direction`, `missing` when it is not recorded
function channel_pitch(h::Head,direction::Symbol)
    isnothing(h.product) && return missing
    lh = CHESSCore.facet(h.product,:liquid_handling)
    lh isa LiquidHandling || return missing
    bank = direction == :aspirate ? lh.aspirate : dispense_bank(lh)
    ismissing(bank.pitch) ? missing : ustrip(u"mm",bank.pitch)
end

# how many wells apart the channels of a head land in one direction of the labware, `nothing` when they cannot
function channel_spacing(channels::Integer,pitch,wells::Integer,well_pitch)
    (channels == 1 || wells == 1) && return 1 # one channel, or a single well that the whole head collapses onto
    (ismissing(pitch) || ismissing(well_pitch)) && return nothing
    ratio = pitch/well_pitch
    n = round(Int,ratio)
    n >= 1 && isapprox(ratio,n;atol=1e-3) ? n : nothing
end

# the spacing keywords of a labware that `h` reaches by geometry in `direction`, `nothing` when it does not
function grid_spacing(h::Head,l::Labware,direction::Symbol)
    L = CHESSCore.shape(l)
    prod(L) > 1 || return nothing # a single well has no grid; it is allowed by name only
    H = compute_mask_sizes(h,l,direction)[1]
    pitch = channel_pitch(h,direction)
    rows, cols = well_pitch(CHESSCore.product(l))
    v = channel_spacing(H[1],pitch,L[1],rows)
    w = channel_spacing(H[2],pitch,L[2],cols)
    (isnothing(v) || isnothing(w)) ? nothing : (v_spacing = v,h_spacing = w)
end

"""
    resolve_rule(rules::Vector{MaskRule},h::Head,l::Labware,direction::Symbol)

The rule of `rules` that lets `h` use `l` in `direction`, with the keyword arguments to build its mask with, as a
tuple `(rule, kwargs)`, or `nothing` when no rule does. A rule that names the labware (or `:all`) wins over a rule
by geometry; among the rules of one kind the later one wins. For a rule by geometry the keywords are those of the
rule plus the channel spacing of the head on the labware.
"""
function resolve_rule(rules::Vector{MaskRule},h::Head,l::Labware,direction::Symbol)
    k = kindname(l)
    found = nothing
    for rule in rules
        rule.direction == direction || continue
        (rule.kinds === :all || (rule.kinds isa Set && k in rule.kinds)) && (found = (rule,rule.kwargs))
    end
    isnothing(found) || return found
    for rule in rules
        (rule.direction == direction && rule.kinds === :grid) || continue
        spacing = grid_spacing(h,l,direction)
        isnothing(spacing) || (found = (rule,merge(rule.kwargs,spacing)))
    end
    found
end

# whether any rule of the head's instrument model lets it use `l`
function has_rule(h::Head{I},l::Labware) where {I<:InstrumentModel}
    rules = mask_rules(I)
    !isnothing(rules) && any(d -> !isnothing(resolve_rule(rules,h,l,d)),(:aspirate,:dispense))
end

"""
    build_mask_from_rules(h::Head,l::Labware,rules::Vector{MaskRule}) -> Mask

Build a real `Mask` for `(h,l)` by finding, per direction, the rule of `rules` that applies (see
[`resolve_rule`](@ref)) and building that rule's archetype. A direction with no matching rule defaults to the
trivial always-false mask, exactly matching every instrument's "unsupported kind" fallback.
"""
function build_mask_from_rules(h::Head,l::Labware,rules::Vector{MaskRule})
    asp, asp_positions = (x,y,z)->false, (0,0)
    disp, disp_positions = (x,y,z)->false, (0,0)
    for direction in (:aspirate,:dispense)
        resolved = resolve_rule(rules,h,l,direction)
        isnothing(resolved) && continue
        rule, kwargs = resolved
        pred, positions = rule.archetype == :sliding_window ? sliding_window_mask(h,l,direction;kwargs...) :
                           rule.archetype == :blanket ? blanket_mask(h,l,direction) :
                           error("MaskRule archetype must be :sliding_window or :blanket, got $(rule.archetype)")
        if direction == :aspirate
            asp, asp_positions = pred, positions
        else
            disp, disp_positions = pred, positions
        end
    end
    return Mask(h,l,asp,disp,asp_positions,disp_positions)
end

"""
    mask_rules(I::Type{<:InstrumentModel}) -> Union{Vector{MaskRule},Nothing}
    mask_rules_for(config::Configuration) -> Union{Vector{MaskRule},Nothing}

Return the `MaskRule` table of the instrument model `I` (or `config`'s model), for generic inspection: the rules
of the loaded [`LabwareAllowance`](@ref) entries for the model, or `nothing` when there are none. The deck of a
configuration admits the labware these rules let its head use, and `Pourfecto/test/masks.jl`'s single generic
Mask-coverage testset walks the table to independently verify any registered instrument's `Mask` output.
An instrument defined in code can add its own method `mask_rules(::Type{X})`.
"""
mask_rules_for(::Configuration{I}) where {I<:InstrumentModel} = mask_rules(I)

# Every model's mask is built from its rules; a model with no rules operates nothing. A method for `Head{X}` of a
# model defined in another package is more specific than this one and wins.
function Mask(h::Head{I},l::Labware) where {I<:InstrumentModel}
    rules = mask_rules(I)
    isnothing(rules) ? Mask(h,l,(x,y,z)->false,(x,y,z)->false,(0,0),(0,0)) : build_mask_from_rules(h,l,rules)
end
