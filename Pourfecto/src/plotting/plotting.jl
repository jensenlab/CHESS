# Pourfecto-owned, explicit set governing a purely cosmetic choice (square vs. circle well markers) --
# deliberately decoupled from the product's categories (a different-purpose,
# externally-owned field with no exclusivity enforced between tags). Same membership as the
# EightChannel/PlateMaster admissibility sets today, independently defined and independently named --
# this one is cosmetic, not a capability decision, so a future divergence from those sets would be
# harmless by construction.
const plotting_wellplate_kinds = Set([:WP96,:WP384,:DeepWP96,:DeepReservoir,:DeepWellColumn,:DeepWellRow,:brPCR96])

"""
    labware_grid(l::Labware) -> CHESSRendering.WellGrid

Pourfecto's well geometry for drawing `l`: the generic SBS-style grid of `CHESSCore.well_grid` for wellplate-like
kinds, and large round wells on a wide pitch for the other kinds (bottles, conicals and the racks that hold them).
Pass it to `labware_scene(l; grid = labware_grid(l))`.
"""
function labware_grid(l::Labware)
    R,C = CHESSCore.shape(l)
    kindname(l) in plotting_wellplate_kinds && return CHESSRendering.WellGrid(R,C;name=CHESSCore.name(l))
    return CHESSRendering.WellGrid(R,C;name=CHESSCore.name(l),pitch=30.0,well=26.0,shape=:circle)
end

const flow_color = "#d1342f"

"""
    flow_scene(node::FlowNode; theme = :light) -> CHESSRendering.Scene

The labware of `node` with the wells that the node's flow connects filled in red.
"""
function flow_scene(a::FlowNode;theme=:light)
    l = labware(a.mask)
    connected = Set(map(x->x[2],well_connections(a)))
    fills = [CHESSCore.name(w) in connected ? flow_color : nothing for w in CHESSCore.wells(l)]
    return labware_scene(l;grid=labware_grid(l),fills=fills,theme=theme)
end

"""
    flow_scene(a::AspNode, d::DispNode, vol::Real; theme = :light) -> CHESSRendering.Scene

A single flow from an aspiration node to a dispense node: the two labware side by side with the connected wells
marked, under a title that gives the configuration type and the volume in µL.
"""
function flow_scene(a::AspNode, d::DispNode, vol::Real;theme=:light)
    title = "Configuration: $(typeof(a.configuration)) Volume: $vol µL"
    return CHESSRendering.arrange([flow_scene(a;theme=theme),flow_scene(d;theme=theme)];title=title,theme=theme)
end

"""
    flow_scenes(pc::Pourcast; threshold::Real = 1e-4, theme = :light) -> Vector{CHESSRendering.Scene}

Per-flow pictures for all flows in a solved [`Pourcast`](@ref) at or above `threshold`: one [`flow_scene`](@ref)
for each entry `(i, j)` of `flows(pc)` that is large enough, in matrix order.

# See also
[`flows`](@ref), [`flow_scene`](@ref)
"""
function flow_scenes(pc::Pourcast;threshold::Real=1e-4,theme=:light)
    asp_nodes = compute_flow_nodes(AspNode,configs(pc),source_labware(pc))
    disp_nodes = compute_flow_nodes(DispNode,configs(pc),target_labware(pc))
    flws = flows(pc)
    return [flow_scene(asp_nodes[idx[1]],disp_nodes[idx[2]],flws[idx];theme=theme)
            for idx in CartesianIndices(flws) if flws[idx] >= threshold]
end

# --- decks ---------------------------------------------------------------------------------------------

const _TUBE_CELL = 34.0       # mm, a cell for a tube or any item that is not a plate
const _POSITION_GAP = 12.0    # mm between positions on a deck picture
const _CELL_GAP = 4.0         # mm between the cells of a multi-slot position

_cell_size(pos) = pos.plotting_shape == "circle" ? (_TUBE_CELL,_TUBE_CELL) : CHESSRendering.SBS_SLOT
_cell_size(pos::UnconstrainedPosition) = (_TUBE_CELL,_TUBE_CELL)

# The slot for one position, centred on (x, y), and its size.
function _position_slot(pos::DeckPosition,x,y)
    pos isa EmptyPosition && return CHESSRendering.Slot(pos.name,x,y,40.0,20.0;fixture="not available"),(40.0,20.0)
    r,c = slots(pos)
    w,h = _cell_size(pos)
    shape = pos isa ConstrainedPosition && pos.plotting_shape == "circle" ? :circle : :rect
    if r*c == 1
        return CHESSRendering.Slot(pos.name,x,y,w,h;shape=shape),(w,h)
    end
    bw,bh = c*w+(c+1)*_CELL_GAP, r*h+(r+1)*_CELL_GAP
    inner = [CHESSRendering.Slot(CHESSRendering.well_name(i,j),-bw/2+_CELL_GAP+w/2+(j-1)*(w+_CELL_GAP),-bh/2+_CELL_GAP+h/2+(i-1)*(h+_CELL_GAP),w,h;shape=shape)
             for i in 1:r for j in 1:c]
    return CHESSRendering.Slot(pos.name,x,y,bw,bh;pad=0.0,inner=inner),(bw,bh)
end

"""
    deck_layout(deck::Deck; name = "Deck") -> CHESSRendering.SlotLayout

A picture layout of `deck`. The positions are arranged like the deck array (a vector is one column) and each
position is a slot that holds one labware, or, for a position with several slots, a box of slots named "A1", "A2",
... Slots for plates are SBS positions and the others are tube cells. This is a map for people: positions keep
their order but not their true distances.
"""
function deck_layout(deck::Deck;name::AbstractString="Deck")
    grid = deck isa AbstractVector ? reshape(collect(deck),:,1) : collect(deck)
    R,C = size(grid)
    sizes = [last(_position_slot(grid[i,j],0.0,0.0)) for i in 1:R, j in 1:C]
    colw = [maximum(first.(sizes[:,j])) for j in 1:C]
    rowh = [maximum(last.(sizes[i,:])) for i in 1:R]
    margin = 8.0
    placed = CHESSRendering.Slot[]
    for i in 1:R, j in 1:C
        x = margin + sum(colw[1:j-1];init=0.0) + _POSITION_GAP*(j-1) + colw[j]/2
        y = margin + 6.0 + sum(rowh[1:i-1];init=0.0) + _POSITION_GAP*(i-1) + rowh[i]/2
        push!(placed,first(_position_slot(grid[i,j],x,y)))
    end
    W = 2margin + sum(colw) + _POSITION_GAP*(C-1)
    H = 2margin + 6.0 + sum(rowh) + _POSITION_GAP*(R-1)
    return CHESSRendering.SlotLayout(name,W,H,placed)
end

# The path of the slot a labware occupies: the position, then the slot within it when the position has several.
function _slot_path(pos::DeckPosition,idx)
    r,c = slots(pos)
    r*c == 1 && return [pos.name]
    i,j = idx isa Integer ? Tuple(CartesianIndices((r,c))[idx]) : Tuple(idx)
    return [pos.name,CHESSRendering.well_name(i,j)]
end

"""
    slotting_scene(deck::Deck, slotting::SlottingDict; theme = :light, title = "Deck layout") -> CHESSRendering.Scene

A picture of `deck` with the labware of `slotting` in their positions, followed by a legend with the name, slot
and kind of every labware. `slotting[lw]` is the position the labware sits in and the index of its slot within
that position.
"""
function slotting_scene(deck::Deck,slotting::SlottingDict;theme=:light,title::AbstractString="Deck layout")
    layout = deck_layout(deck;name=title)
    flat = vec(collect(deck))
    order(lw) = (findfirst(p->p.name==slotting[lw][1].name,flat),slotting[lw][2] isa Integer ? slotting[lw][2] : LinearIndices(slots(slotting[lw][1]))[slotting[lw][2]])
    for lw in keys(slotting)
        isnothing(order(lw)[1]) && throw(ArgumentError("deck position \"$(slotting[lw][1].name)\" of \"$(CHESSCore.name(lw))\" is not on the deck"))
    end
    entries = [CHESSRendering.Entry(_slot_path(slotting[lw]...),CHESSCore.name(lw);kind=string(kindname(lw))) for lw in sort!(collect(keys(slotting));by=order)]
    return CHESSRendering.scene(layout;entries=entries,theme=theme,title=title)
end
