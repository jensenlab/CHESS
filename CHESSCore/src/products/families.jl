# Family builders for labware products. Each returns a table in the form of a data file (quantity strings,
# value groups with sources); explicit values in the entry override it. Every builder takes the `document`
# and `revision` of the specification the dimensions come from.

_argq(args,key) = (v = args[key]; v isa AbstractString ? parse_quantity(v) : throw(ArgumentError("parameter \"$key\" must be a quantity string with a unit, as in \"9 mm\", got $(repr(v))")))
_argq(args,key,default) = haskey(args,key) ? _argq(args,key) : default
_str(q::Unitful.Length) = string(ustrip(u"mm",q)," mm")
_str(q::Unitful.Volume) = string(ustrip(u"µL",q)," µL")
_doc_source(args) = Dict{String,Any}("kind" => "document","document" => string(args["document"]),"revision" => string(args["revision"]))

function _int_arg(args,key,default)
    v = get(args,key,default)
    v isa Integer || throw(ArgumentError("parameter \"$key\" must be an integer, got $(repr(v))"))
    Int(v)
end

# `[well]` from the parameters `capacity`, optional `working_volume`, and `well_diameter` with `well_depth`.
function _family_well(args)
    well = Dict{String,Any}("capacity" => _str(_argq(args,"capacity")),"source" => _doc_source(args))
    haskey(args,"working_volume") && (well["working_volume"] = _str(_argq(args,"working_volume")))
    if haskey(args,"well_diameter") || haskey(args,"well_depth")
        well["shape"] = Dict{String,Any}("kind" => "cylinder","diameter" => _str(_argq(args,"well_diameter")),"height" => _str(_argq(args,"well_depth")))
    end
    well
end

function _family_material(args,table)
    haskey(args,"material") || return
    table["materials"] = Dict{String,Any}("body" => Dict{String,Any}("material" => string(args["material"]),"source" => _doc_source(args)))
end

# SBS plate: the standard footprint, a regular grid of fused wells.
function _sbs_plate(args)
    rows, cols = _int_arg(args,"rows",8), _int_arg(args,"cols",12)
    px = _argq(args,"well_pitch",9.0u"mm"); py = _argq(args,"well_pitch_y",px)
    length, width = 127.76u"mm", 85.48u"mm"
    table = Dict{String,Any}(
        "interfaces" => [string(get(args,"interface","SBSFootprint"))],
        "body" => Dict{String,Any}("shape" => Dict{String,Any}("kind" => "rounded_box","length" => _str(length),"width" => _str(width),
            "height" => _str(_argq(args,"height")),"corner_radius" => _str(_argq(args,"corner_radius",0.0u"mm"))),"source" => _doc_source(args)),
        "layout" => Dict{String,Any}("slots" => [Dict{String,Any}("builder" => "grid",
            "origin_x" => _str((length-(cols-1)*px)/2),"origin_y" => _str((width-(rows-1)*py)/2),
            "pitch_x" => _str(px),"pitch_y" => _str(py),"rows" => rows,"cols" => cols,"fused" => true)],"source" => _doc_source(args)),
        "well" => _family_well(args))
    _family_material(args,table)
    table
end

# Tube: a cylinder, optionally with a conical tip, holding one fused well.
function _tube(args)
    d = _argq(args,"diameter"); len = _argq(args,"length")
    tip = _argq(args,"tip_height",0.0u"mm")
    shape = if tip > 0u"mm"
        Dict{String,Any}("kind" => "composite","parts" => [
            Dict{String,Any}("kind" => "cylinder","diameter" => _str(d),"height" => _str(len-tip),"z" => _str(tip)),
            Dict{String,Any}("kind" => "frustum","bottom_diameter" => _str(_argq(args,"tip_diameter")),"top_diameter" => _str(d),"height" => _str(tip))])
    else
        Dict{String,Any}("kind" => "cylinder","diameter" => _str(d),"height" => _str(len))
    end
    table = Dict{String,Any}(
        "body" => Dict{String,Any}("shape" => shape,"source" => _doc_source(args)),
        "layout" => Dict{String,Any}("slots" => [Dict{String,Any}("name" => "A1","x" => _str(d/2),"y" => _str(d/2),"fused" => true)],"source" => _doc_source(args)),
        "well" => _family_well(args))
    haskey(args,"interface") && (table["interfaces"] = [string(args["interface"])])
    _family_material(args,table)
    table
end

# Bottle: a cylinder of a diameter and height holding one fused well.
function _bottle(args)
    a = Dict{String,Any}(args)
    a["length"] = args["height"]
    _tube(a)
end

# Rack: a box with a regular grid of open slots, each a bore that takes the listed interfaces.
function _rack(args)
    rows, cols = _int_arg(args,"rows",8), _int_arg(args,"cols",12)
    px = _argq(args,"pitch"); py = _argq(args,"pitch_y",px)
    length, width = _argq(args,"length"), _argq(args,"width")
    accepts = get(args,"accepts",String[])
    accepts isa AbstractVector && all(x -> x isa AbstractString,accepts) || throw(ArgumentError("parameter \"accepts\" must be a list of interface names"))
    slot = Dict{String,Any}("builder" => "grid","origin_x" => _str((length-(cols-1)*px)/2),"origin_y" => _str((width-(rows-1)*py)/2),
        "pitch_x" => _str(px),"pitch_y" => _str(py),"rows" => rows,"cols" => cols,"accepts" => collect(String,accepts))
    if haskey(args,"bore_diameter")
        slot["envelope"] = Dict{String,Any}("kind" => "cylinder","diameter" => _str(_argq(args,"bore_diameter")),"height" => _str(_argq(args,"bore_depth")))
    end
    table = Dict{String,Any}(
        "body" => Dict{String,Any}("shape" => Dict{String,Any}("kind" => "box","length" => _str(length),"width" => _str(width),"height" => _str(_argq(args,"height"))),"source" => _doc_source(args)),
        "layout" => Dict{String,Any}("slots" => [slot],"source" => _doc_source(args)))
    haskey(args,"interface") && (table["interfaces"] = [string(args["interface"])])
    _family_material(args,table)
    table
end

register_family!(:labware,"sbs_plate",_sbs_plate)
register_family!(:labware,"tube",_tube)
register_family!(:labware,"bottle",_bottle)
register_family!(:labware,"rack",_rack)
