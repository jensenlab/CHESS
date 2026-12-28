const flow_color = "#d1342f"

"""
    flow_scene(node::FlowNode; theme = :light) -> CHESSRendering.Scene

The labware of `node` with the wells that the node's flow connects filled in red.
"""
function flow_scene(a::FlowNode;theme=:light)
    l = labware(a.mask)
    connected = Set(map(x->x[2],well_connections(a)))
    fills = [CHESSCore.name(w) in connected ? flow_color : nothing for w in CHESSCore.wells(l)]
    return labware_scene(l;fills=fills,theme=theme)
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
# A position that holds several slots (a tube rack) is drawn at least as large as an SBS position, so racks and plates
# on the same deck have one consistent size. A placeholder until the dimensions of the racks are known.
const _RACK_FOOTPRINT = CHESSRendering.SBS_FOOTPRINT
const _PLATE_SIDE = 14.4      # mm, the height of a plate seen from the side in a stack; a placeholder for the plate's own height
const _LAYER_GAP = 1.5        # mm between the plates of a stack drawn from the side

# A stack of `n` plates seen head on, as the operator loads it: a slot of `n` layers, layer "1" at the bottom (the first
# plate loaded). A plate placed in a layer is drawn as its side with its name written on it.
function _stack_slot(name,n,x,y)
    w = _RACK_FOOTPRINT[1] + 2*_CELL_GAP
    h = n*(_PLATE_SIDE+_LAYER_GAP) + _LAYER_GAP + 2*_CELL_GAP
    layers = [CHESSRendering.Slot(string(i),0.0,h/2 - _CELL_GAP - _LAYER_GAP - (i-0.5)*(_PLATE_SIDE+_LAYER_GAP) + _LAYER_GAP/2,_RACK_FOOTPRINT[1],_PLATE_SIDE;pad=0.0)
              for i in 1:n]
    return (x,y,w,h,CHESSRendering.Slot(name,0,0,w,h;pad=0.0,inner=layers,label=CHESSRendering.display_name(name)))
end

# Whether the instrument slots of a position take an SBS-sized rack or plate carrier.
function _is_rack(c::CHESSCore.InstrumentConfiguration,p::DeckPositionSpec)
    sizes = ("SBSFootprint","NimbusRackFootprint")
    return any(sl -> sl.name in p.slots && any(in(sizes),sl.accepts),c.instrument.slots)
end

# The capacity of the stack that a position's only instrument slot is, or 0.
function _stack_capacity(c::CHESSCore.InstrumentConfiguration,p::DeckPositionSpec)
    length(p.slots) == 1 || return 0
    sl = findfirst(x -> x.name == only(p.slots),c.instrument.slots)
    return isnothing(sl) || !(c.instrument.slots[sl].form isa CHESSCore.Stack) ? 0 : c.instrument.slots[sl].form.capacity
end

_cell_size(pos) = pos.plotting_shape == "circle" ? (_TUBE_CELL,_TUBE_CELL) : CHESSRendering.SBS_FOOTPRINT
_cell_size(pos::UnconstrainedPosition) = (_TUBE_CELL,_TUBE_CELL)

# The slot for one position, centred on (x, y), and its size.
function _position_slot(pos::DeckPosition,x,y)
    pos isa EmptyPosition && return CHESSRendering.Slot(pos.name,x,y,_RACK_FOOTPRINT...;fixture="not available",label=CHESSRendering.display_name(pos.name)),_RACK_FOOTPRINT
    r,c = slot_grid(pos)
    w,h = _cell_size(pos)
    shape = pos isa ConstrainedPosition && pos.plotting_shape == "circle" ? :circle : :rect
    if r*c == 1
        return CHESSRendering.Slot(pos.name,x,y,w,h;shape=shape,label=CHESSRendering.display_name(pos.name)),(w,h)
    end
    bw,bh = max(c*w+(c+1)*_CELL_GAP,_RACK_FOOTPRINT[1]), max(r*h+(r+1)*_CELL_GAP,_RACK_FOOTPRINT[2])
    inner = [CHESSRendering.Slot(CHESSRendering.well_name(i,j),-bw/2+_CELL_GAP+w/2+(j-1)*(w+_CELL_GAP),-bh/2+_CELL_GAP+h/2+(i-1)*(h+_CELL_GAP),w,h;shape=shape)
             for i in 1:r for j in 1:c]
    return CHESSRendering.Slot(pos.name,x,y,bw,bh;pad=0.0,inner=inner,label=CHESSRendering.display_name(pos.name)),(bw,bh)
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
    r,c = slot_grid(pos)
    r*c == 1 && return [pos.name]
    i,j = idx isa Integer ? Tuple(CartesianIndices((r,c))[idx]) : Tuple(idx)
    return [pos.name,CHESSRendering.well_name(i,j)]
end

# --- decks from the instrument product -------------------------------------------------------------------

# The deck layout of the library data that `cfg` was built from, found by instrument and position names.
function _settings_for(cfg::Configuration)
    isnothing(cfg.instrument) && return nothing
    names = Set(p.name for p in vec(cfg.deck))
    for s in CHESSCore.entries(PourfectoDeck)
        s.configuration.instrument.name == cfg.instrument.name && Set(p.name for p in s.positions) == names && return s
    end
    return nothing
end

# One position as (centre, offsets of its slots from the centre, names of its slots), or `nothing` when a centre is
# unknown. Members are the slots the position covers: those of the instrument, or the open slots of the fixture
# installed in its slot. A position with no slots, such as a tip rack, has no centre.
function _position_geometry(c::CHESSCore.InstrumentConfiguration,p::DeckPositionSpec)
    isempty(p.slots) && return nothing
    inst = Dict(sl.name => sl for sl in c.instrument.slots)
    installed = Dict(i.slot => i for i in c.installed)
    centres = NTuple{2,Float64}[]
    for n in p.slots
        sl = get(inst,n,nothing)
        (isnothing(sl) || ismissing(sl.centre)) && return nothing
        push!(centres,sl.centre)
    end
    centre = (sum(first,centres)/length(centres),sum(last,centres)/length(centres))
    members = centres
    names = copy(p.slots)
    if length(p.slots) == 1
        fixture = get(installed,only(p.slots),nothing)
        open_slots = isnothing(fixture) || !(fixture.product isa CHESSCore.LabwareProduct) ? CHESSCore.Slot[] :
            CHESSCore.Slot[s for s in fixture.product.slots if !s.fused]
        if !isempty(open_slots)
            any(s -> ismissing(s.centre),open_slots) && return nothing
            members = NTuple{2,Float64}[s.centre for s in open_slots]
            names = String[s.name for s in open_slots]
            centre = (centre[1],centre[2])
        end
    end
    mx,my = sum(first,members)/length(members),sum(last,members)/length(members)
    offsets = [(x-mx,y-my) for (x,y) in members]
    if length(members) > 1 && length(p.slots) > 1
        offsets = [(x-centre[1],y-centre[2]) for (x,y) in members]
    end
    return centre,offsets,names
end

_nearest(offsets) = length(offsets) < 2 ? Inf :
    minimum(hypot(a[1]-b[1],a[2]-b[2]) for (i,a) in enumerate(offsets) for (j,b) in enumerate(offsets) if i < j)

const _CAPTION_ROOM = 9.0    # mm above a position that its caption needs
const _MIN_GAP = 8.0         # mm kept between positions when they would overlap
const _MAX_GAP = 10.0        # mm between positions at most; longer empty stretches of a real deck are shortened

# Move positions apart where their boxes (with room for the caption above) overlap or sit closer than `_MIN_GAP`:
# the later of a pair, by x then y, moves away along the axis that needs the smaller shift.
function _separate!(x,y,w,h)
    n = length(x)
    order = sortperm(collect(zip(x,y)))
    for _ in 1:200
        moved = false
        for a in 1:n-1, b in a+1:n
            i,j = order[a],order[b]
            dx = x[j]-x[i]
            overx = (w[i]+w[j])/2 + _MIN_GAP - abs(dx)
            overy = (h[i]+h[j])/2 + _CAPTION_ROOM + _MIN_GAP - abs(y[j]-y[i])
            (overx > 0 && overy > 0) || continue
            if overx <= overy
                x[j] += (dx >= 0 ? 1 : -1)*overx
            else
                y[j] += (y[j] >= y[i] ? 1 : -1)*overy
            end
            moved = true
        end
        moved || break
    end
    return nothing
end

# Shorten every empty stretch wider than `_MAX_GAP` between the extents `lo`..`hi` of the positions along one axis.
function _compress!(c,lo,hi)
    for _ in 1:length(c)
        idx = sortperm(lo)
        reach = hi[idx[1]]
        cut = 0.0
        for k in idx[2:end]
            if lo[k] - reach > _MAX_GAP
                cut = lo[k] - reach - _MAX_GAP
                shifted = findall(>=(lo[k]),lo)
                c[shifted] .-= cut; lo[shifted] .-= cut; hi[shifted] .-= cut
                break
            end
            reach = max(reach,hi[k])
        end
        cut == 0.0 && break
    end
    return nothing
end

# The layout of the deck of `cfg` with the true spacing of the instrument's slots, or `nothing` when the lab data
# does not give every position a centre.
function _geometric_layout(cfg::Configuration,name::AbstractString)
    s = _settings_for(cfg)
    isnothing(s) && return nothing
    geo = Dict{String,Any}()
    for p in s.positions
        p.kind === :constrained || continue
        g = _position_geometry(s.configuration,p)
        isnothing(g) && return nothing
        geo[p.name] = g
    end
    isempty(geo) && return nothing
    centres = Dict{String,NTuple{2,Float64}}(k => v[1] for (k,v) in geo)
    for p in s.positions    # a position without slots takes the row and column of the deck it sits in
        haskey(centres,p.name) && continue
        row = [centres[q.name][2] for q in s.positions if haskey(centres,q.name) && q.cell[1] == p.cell[1]]
        col = [centres[q.name][1] for q in s.positions if haskey(centres,q.name) && q.cell[2] == p.cell[2]]
        (isempty(row) || isempty(col)) && return nothing
        centres[p.name] = (sum(col)/length(col),sum(row)/length(row))
    end
    built = Tuple{Float64,Float64,Float64,Float64,CHESSRendering.Slot}[]
    for p in s.positions
        x,y = centres[p.name]
        if p.kind === :empty || !haskey(geo,p.name)
            push!(built,(x,y,_RACK_FOOTPRINT...,CHESSRendering.Slot(p.name,0,0,_RACK_FOOTPRINT...;fixture="not available",label=CHESSRendering.display_name(p.name))))
            continue
        end
        cap = _stack_capacity(s.configuration,p)
        if cap > 0
            push!(built,_stack_slot(p.name,cap,x,y))
            continue
        end
        offsets = geo[p.name][2]
        r,cc = coalesce(p.grid,cell_grid(geo[p.name][3]))
        round_cell = p.shape == "circle"
        cell = round_cell ? min(_TUBE_CELL,_nearest(offsets) - _CELL_GAP) : first(CHESSRendering.SBS_FOOTPRINT)
        cw,ch = round_cell ? (cell,cell) : CHESSRendering.SBS_FOOTPRINT
        shape = round_cell ? :circle : :rect
        if length(offsets) == 1
            push!(built,(x,y,cw,ch,CHESSRendering.Slot(p.name,0,0,cw,ch;shape=shape,label=CHESSRendering.display_name(p.name))))
            continue
        end
        xs,ys = first.(offsets),last.(offsets)
        bw = maximum(xs) - minimum(xs) + cw + 2*_CELL_GAP
        bh = maximum(ys) - minimum(ys) + ch + 2*_CELL_GAP
        if _is_rack(s.configuration,p)    # a rack on an SBS-sized carrier has one footprint; any other holder is fitted to its cells
            bw,bh = max(bw,_RACK_FOOTPRINT[1]),max(bh,_RACK_FOOTPRINT[2])
        end
        idx = CartesianIndices((r,cc))
        inner = [CHESSRendering.Slot(CHESSRendering.well_name(Tuple(idx[k])...),offsets[k][1],offsets[k][2],cw,ch;shape=shape)
                 for k in eachindex(offsets)]
        push!(built,(x,y,bw,bh,CHESSRendering.Slot(p.name,0,0,bw,bh;pad=0.0,inner=inner,label=CHESSRendering.display_name(p.name))))
    end
    covered = Set(n for p in s.positions for n in p.slots)
    for sl in s.configuration.instrument.slots    # a stack that no position uses is still drawn, so the whole instrument shows
        (sl.form isa CHESSCore.Stack && !(sl.name in covered) && !ismissing(sl.centre)) || continue
        push!(built,_stack_slot(sl.name,sl.form.capacity,sl.centre[1],sl.centre[2]))
    end
    xs,ys = [b[1] for b in built],[b[2] for b in built]
    ws,hs = [b[3] for b in built],[b[4] for b in built]
    _separate!(xs,ys,ws,hs)
    _compress!(xs,xs .- ws ./ 2,xs .+ ws ./ 2)
    _compress!(ys,ys .- hs ./ 2 .- _CAPTION_ROOM,ys .+ hs ./ 2)
    built = [(xs[k],ys[k],ws[k],hs[k],built[k][5]) for k in eachindex(built)]
    margin = 8.0
    x0 = minimum(b[1]-b[3]/2 for b in built); y0 = minimum(b[2]-b[4]/2 for b in built)
    W = maximum(b[1]+b[3]/2 for b in built) - x0 + 2margin
    H = maximum(b[2]+b[4]/2 for b in built) - y0 + 2margin + 6.0
    placed = [CHESSRendering.Slot(b[5].name,b[1]-x0+margin,b[2]-y0+margin+6.0,b[3],b[4];shape=b[5].shape,fixture=b[5].fixture,pad=b[5].pad,inner=b[5].inner,label=b[5].label) for b in built]
    return CHESSRendering.SlotLayout(name,W,H,placed)
end

"""
    deck_layout(cfg::Configuration; name = "Deck") -> CHESSRendering.SlotLayout

The layout of the deck of `cfg`. When the configuration comes from lab data whose instrument product states the
centre of every slot, positions are placed where the instrument has them, so the picture has the true spacing, and
a position with no slots (a tip rack) takes the row and column of the deck array it sits in. Otherwise this is
[`deck_layout`](@ref)`(cfg.deck)`.
"""
function deck_layout(cfg::Configuration;name::AbstractString="Deck")
    layout = _geometric_layout(cfg,name)
    return isnothing(layout) ? deck_layout(cfg.deck;name=name) : layout
end

"""
    slotting_scene(deck::Deck, slotting::SlottingDict; theme = :light, title = "Deck layout") -> CHESSRendering.Scene

A picture of `deck`, or of a [`Configuration`](@ref) with the geometry of its instrument, with the labware of `slotting` in their positions, followed by a legend with the name, slot
and kind of every labware. `slotting[lw]` is the position the labware sits in and the index of its slot within
that position.
"""
slotting_scene(cfg::Configuration,slotting::SlottingDict;theme=:light,title::AbstractString="Deck layout") =
    _slotting_scene(deck_layout(cfg;name=title),cfg.deck,slotting,theme,title)

function slotting_scene(deck::Deck,slotting::SlottingDict;theme=:light,title::AbstractString="Deck layout")
    return _slotting_scene(deck_layout(deck;name=title),deck,slotting,theme,title)
end

# A plate placed in a stack position goes in the bottom layer of that stack.
function _layer_path(layout,path,slot)
    if length(path) == 2    # a stack's plates are layers named by their place in the stack, not by wells
        try
            CHESSRendering.find_slot(layout,path)
        catch e
            e isa KeyError || rethrow()
            return [path[1],string(slot)]
        end
    end
    length(path) == 1 || return path
    s = CHESSRendering.find_slot(layout,path)[1]
    return isempty(s.inner) ? path : vcat(path,s.inner[1].name)
end

function _slotting_scene(layout,deck,slotting,theme,title)
    flat = vec(collect(deck))
    order(lw) = (findfirst(p->p.name==slotting[lw][1].name,flat),slotting[lw][2] isa Integer ? slotting[lw][2] : LinearIndices(slot_grid(slotting[lw][1]))[slotting[lw][2]])
    for lw in keys(slotting)
        isnothing(order(lw)[1]) && throw(ArgumentError("deck position \"$(slotting[lw][1].name)\" of \"$(CHESSCore.name(lw))\" is not on the deck"))
    end
    entries = [CHESSRendering.Entry(_layer_path(layout,_slot_path(slotting[lw]...),slotting[lw][2]),CHESSCore.name(lw);kind=string(kindname(lw))) for lw in sort!(collect(keys(slotting));by=order)]
    return CHESSRendering.scene(layout;entries=entries,theme=theme,title=title)
end
