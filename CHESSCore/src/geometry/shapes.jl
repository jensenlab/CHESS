"""
    Shape

A parametric solid used for labware bodies, wells and slot envelopes. Shapes are stored in millimetres
(constructors take Unitful lengths and accessors return them; the stored `Float64` fields, and a `Float64` passed to a constructor, are millimetres) with the footprint centred on the origin and
the base at height zero, x along the columns and y along the rows. The concrete shapes are [`Box`](@ref),
[`RoundedBox`](@ref), [`Cylinder`](@ref), [`Frustum`](@ref) and [`Composite`](@ref). Every shape reports a
[`bounding_box`](@ref), so a consumer that cannot use the precise form can use the coarse one.
"""
abstract type Shape end

_mm(x::Unitful.Length) = Float64(ustrip(u"mm",x))
_mm(x) = throw(ArgumentError("lengths must carry a unit, as in 12u\"mm\"; got $(repr(x))"))

function _positive(name::AbstractString,v::Float64)
    isfinite(v) && v > 0 || throw(ArgumentError("$name must be a positive length, got $v mm"))
    v
end

"""
    BoundingBox(lo, hi)

The smallest axis-aligned box around a shape, with corners `lo` and `hi` as `(x, y, z)` tuples in
millimetres. [`dimensions`](@ref) gives its size.
"""
struct BoundingBox
    lo::NTuple{3,Float64}
    hi::NTuple{3,Float64}
end

"""
    dimensions(box::BoundingBox)

The `(x extent, y extent, height)` of the box as Unitful lengths in millimetres.
"""
dimensions(b::BoundingBox) = ntuple(i -> (b.hi[i]-b.lo[i])*u"mm",3)

"""
    Box(length, width, height)

A plain rectangular box: `length` along x (the columns), `width` along y (the rows). The coarse form of
any rectangular body.
"""
struct Box <: Shape
    length::Float64
    width::Float64
    height::Float64
    function Box(length::Float64,width::Float64,height::Float64)
        new(_positive("length",length),_positive("width",width),_positive("height",height))
    end
end
Box(length,width,height) = Box(_mm(length),_mm(width),_mm(height))

"""
    RoundedBox(length, width, height; corner_radius=0mm, a1_chamfer=0mm, bottom_chamfer=0mm)

A box whose vertical edges are rounded with `corner_radius`. `a1_chamfer` cuts the A1 corner (the corner
at minimum x and minimum y) by that leg length, as the notched corner of a microplate. `bottom_chamfer` cuts
the two corners at maximum y (the corners of the last row) by that leg length.
"""
struct RoundedBox <: Shape
    length::Float64
    width::Float64
    height::Float64
    corner_radius::Float64
    a1_chamfer::Float64
    bottom_chamfer::Float64
    function RoundedBox(length::Float64,width::Float64,height::Float64,corner_radius::Float64,a1_chamfer::Float64,bottom_chamfer::Float64)
        _positive("length",length); _positive("width",width); _positive("height",height)
        0 <= corner_radius <= min(length,width)/2 || throw(ArgumentError("corner_radius must be between 0 and half the shorter side ($(min(length,width)/2) mm), got $corner_radius mm"))
        0 <= a1_chamfer < min(length,width) || throw(ArgumentError("a1_chamfer must be between 0 and the shorter side, got $a1_chamfer mm"))
        0 <= bottom_chamfer < min(length,width)/2 || throw(ArgumentError("bottom_chamfer must be between 0 and half the shorter side, got $bottom_chamfer mm"))
        new(length,width,height,corner_radius,a1_chamfer,bottom_chamfer)
    end
end
RoundedBox(length,width,height;corner_radius=0u"mm",a1_chamfer=0u"mm",bottom_chamfer=0u"mm") =
    RoundedBox(_mm(length),_mm(width),_mm(height),_mm(corner_radius),_mm(a1_chamfer),_mm(bottom_chamfer))

"""
    Cylinder(diameter, height)

A vertical cylinder.
"""
struct Cylinder <: Shape
    diameter::Float64
    height::Float64
    Cylinder(diameter::Float64,height::Float64) = new(_positive("diameter",diameter),_positive("height",height))
end
Cylinder(diameter,height) = Cylinder(_mm(diameter),_mm(height))

"""
    Frustum(bottom_diameter, top_diameter, height)

A cone frustum (a cone with its tip cut off), as a conical tube bottom or a tapered well. Either diameter
may be the larger one.
"""
struct Frustum <: Shape
    bottom_diameter::Float64
    top_diameter::Float64
    height::Float64
    function Frustum(bottom_diameter::Float64,top_diameter::Float64,height::Float64)
        new(_positive("bottom_diameter",bottom_diameter),_positive("top_diameter",top_diameter),_positive("height",height))
    end
end
Frustum(bottom_diameter,top_diameter,height) = Frustum(_mm(bottom_diameter),_mm(top_diameter),_mm(height))

"""
    Composite(parts)

Several shapes joined into one body. `parts` is a vector of `shape => (x, y, z)` pairs: the offset places
the part's base centre at that point (Unitful lengths). A tube is a [`Cylinder`](@ref) body on a
[`Frustum`](@ref) tip. Overlapping parts are not merged, so [`volume`](@ref) is exact only for parts that
do not overlap.
"""
struct Composite <: Shape
    parts::Vector{Tuple{Shape,NTuple{3,Float64}}}
    function Composite(parts::Vector{Tuple{Shape,NTuple{3,Float64}}})
        isempty(parts) && throw(ArgumentError("a composite shape needs at least one part"))
        new(parts)
    end
end
Composite(parts) = Composite(Tuple{Shape,NTuple{3,Float64}}[(s,ntuple(i -> _mm(off[i]),3)) for (s,off) in parts])

"""
    bounding_box(shape)

The [`BoundingBox`](@ref) of `shape`.
"""
bounding_box(s::Union{Box,RoundedBox}) = BoundingBox((-s.length/2,-s.width/2,0.0),(s.length/2,s.width/2,s.height))
bounding_box(s::Cylinder) = BoundingBox((-s.diameter/2,-s.diameter/2,0.0),(s.diameter/2,s.diameter/2,s.height))
function bounding_box(s::Frustum)
    r = max(s.bottom_diameter,s.top_diameter)/2
    BoundingBox((-r,-r,0.0),(r,r,s.height))
end
function bounding_box(s::Composite)
    boxes = [(bounding_box(p),off) for (p,off) in s.parts]
    lo = ntuple(i -> minimum(b.lo[i]+off[i] for (b,off) in boxes),3)
    hi = ntuple(i -> maximum(b.hi[i]+off[i] for (b,off) in boxes),3)
    BoundingBox(lo,hi)
end

"""
    Footprint

The outline of a shape seen from above: [`Rect`](@ref) or [`Disc`](@ref). See [`footprint`](@ref).
"""
abstract type Footprint end

"""
    Rect(x, y)

A rectangular outline, `x` along the columns and `y` along the rows, in millimetres.
"""
struct Rect <: Footprint
    x::Float64
    y::Float64
end

"""
    Disc(diameter)

A circular outline, in millimetres.
"""
struct Disc <: Footprint
    diameter::Float64
end

_swap(f::Rect) = Rect(f.y,f.x)
_swap(f::Disc) = f

"""
    footprint(shape; rotation=0)

The outline of `shape` from above, turned by `rotation` degrees (a multiple of 90). Cylinders and cone
frusta have a [`Disc`](@ref) outline; a composite is a disc when all its parts are discs on one axis.
Every other shape is a [`Rect`](@ref) of its bounding box, which is conservative for a rounded or
chamfered box.
"""
function footprint(s::Shape;rotation::Integer=0)
    f = _outline(s)
    isodd(_quarter_turns(rotation)) ? _swap(f) : f
end

_outline(s::Cylinder) = Disc(s.diameter)
_outline(s::Frustum) = Disc(max(s.bottom_diameter,s.top_diameter))
function _outline(s::Shape)
    b = bounding_box(s)
    Rect(b.hi[1]-b.lo[1],b.hi[2]-b.lo[2])
end
function _outline(s::Composite)
    outlines = [_outline(p) for (p,_) in s.parts]
    centres = unique((off[1],off[2]) for (_,off) in s.parts)
    if all(o -> o isa Disc,outlines) && length(centres) == 1
        return Disc(maximum(o.diameter for o in outlines))
    end
    b = bounding_box(s)
    Rect(b.hi[1]-b.lo[1],b.hi[2]-b.lo[2])
end

function _quarter_turns(rotation::Integer)
    rotation % 90 == 0 || throw(ArgumentError("rotation must be a multiple of 90 degrees, got $rotation"))
    mod(rotation÷90,4)
end

"""
    shape_height(shape)

The height of `shape` (its bounding box height) as a Unitful length.
"""
shape_height(s::Shape) = dimensions(bounding_box(s))[3]

"""
    volume(shape)

The volume of `shape`. Exact for every shape except an overlapping [`Composite`](@ref).
"""
volume(s::Box) = uconvert(u"mL",s.length*s.width*s.height*u"mm^3")
function volume(s::RoundedBox)
    c = s.corner_radius
    area = s.length*s.width - (4-π)*c^2 - s.a1_chamfer^2/2 - s.bottom_chamfer^2
    uconvert(u"mL",area*s.height*u"mm^3")
end
volume(s::Cylinder) = uconvert(u"mL",π*(s.diameter/2)^2*s.height*u"mm^3")
function volume(s::Frustum)
    r1, r2 = s.bottom_diameter/2, s.top_diameter/2
    uconvert(u"mL",π*s.height/3*(r1^2+r1*r2+r2^2)*u"mm^3")
end
volume(s::Composite) = sum(volume(p) for (p,_) in s.parts)

Base.show(io::IO,s::Box) = print(io,"Box(",s.length," × ",s.width," × ",s.height," mm)")
Base.show(io::IO,s::RoundedBox) = print(io,"RoundedBox(",s.length," × ",s.width," × ",s.height," mm, corner radius ",s.corner_radius," mm",
    s.a1_chamfer > 0 ? ", A1 chamfer $(s.a1_chamfer) mm" : "",
    s.bottom_chamfer > 0 ? ", bottom chamfers $(s.bottom_chamfer) mm" : "",")")
Base.show(io::IO,s::Cylinder) = print(io,"Cylinder(⌀",s.diameter," × ",s.height," mm)")
Base.show(io::IO,s::Frustum) = print(io,"Frustum(⌀",s.bottom_diameter," to ⌀",s.top_diameter," × ",s.height," mm)")
Base.show(io::IO,s::Composite) = print(io,"Composite(",length(s.parts)," parts)")

# Data file readers. A shape is a table with a `kind` and the dimensions of that kind. Shapes carry no
# source of their own: the value group that contains them (a body, a well, a slot envelope) does.

"""
    read_shape(fields, key; required=false)

The shape in the table at `key`, or `missing` when absent and not `required`. The table's `kind` is one of
`box`, `rounded_box`, `cylinder`, `frustum` or `composite`; the other keys are the arguments of the
matching constructor, as quantity strings:

```toml
[body]
kind = "rounded_box"
length = "127.76 mm"
width = "85.48 mm"
height = "14.35 mm"
corner_radius = "3 mm"
a1_chamfer = "5 mm"          # optional
bottom_chamfer = "5 mm"      # optional, both corners of the last row
```

A `composite` has `[[body.parts]]` tables, each a shape with optional `x`, `y` and `z` offsets.
"""
function read_shape(r::Fields,key::AbstractString;required::Bool=false)
    t = read_table(r,key;required)
    t === missing && return missing
    parse_shape(t)
end

"""
    parse_shape(fields)

The shape described by the table `fields`; see [`read_shape`](@ref).
"""
function parse_shape(t::Fields)
    kind = read_string(t,"kind")
    q(k) = read_quantity(t,k,u"mm";required=true)
    try
        if kind == "box"
            Box(q("length"),q("width"),q("height"))
        elseif kind == "rounded_box"
            RoundedBox(q("length"),q("width"),q("height");
                corner_radius = coalesce(read_quantity(t,"corner_radius",u"mm"),0u"mm"),
                a1_chamfer = coalesce(read_quantity(t,"a1_chamfer",u"mm"),0u"mm"),
                bottom_chamfer = coalesce(read_quantity(t,"bottom_chamfer",u"mm"),0u"mm"))
        elseif kind == "cylinder"
            Cylinder(q("diameter"),q("height"))
        elseif kind == "frustum"
            Frustum(q("bottom_diameter"),q("top_diameter"),q("height"))
        elseif kind == "composite"
            parts = read_tables(t,"parts";required=true)
            isempty(parts) && fail(t,"parts","a composite needs at least one part")
            Composite([parse_shape(p) => ntuple(i -> coalesce(read_quantity(p,("x","y","z")[i],u"mm"),0u"mm"),3) for p in parts])
        else
            fail(t,"kind","unknown shape kind \"$kind\"; use box, rounded_box, cylinder, frustum or composite")
        end
    catch e
        e isa ArgumentError || rethrow()
        fail(t,nothing,e.msg)
    end
end
