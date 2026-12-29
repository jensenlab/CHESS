
# Detailed, multi-line MIME"text/plain" reports for Location, mirroring StockDisplay.jl's split
# between a one-line Base.show(io,x) (kept as-is, see Location.jl) and a richer
# Base.show(io,::MIME"text/plain",x) for REPL/display(x) use.

function _location_header(io::IO,x::Location)
    printstyled(io,name(x);bold=true)
    println(io,x isa Labware ? " ["*product(x).name*"]" : "")
    idstr = is_committed(x) ? string(location_id(x)) : "N/A"
    println(io,"  id: ",idstr,"   locked: ",is_locked(x),"   active: ",is_active(x))
    p = AbstractTrees.parent(x)
    println(io,"  parent: ",isnothing(p) ? "(root)" : name(p))
end

"""
    _children_summary(io::IO,x::Location)

Print a summary (count, occupancy of a labware, breakdown by child product) of `x`'s children -- never
enumerates every child. Prints nothing if `x` has no children.
"""
function _children_summary(io::IO,x::Location)
    kids = children(x)
    isempty(kids) && return nothing
    println(io)
    printstyled(io,"Children: ";bold=true)
    if x isa Labware
        occpct = round(Float64(occupancy(x))*100;digits=1)
        println(io,length(kids)," total, ",occpct,"% of open slots occupied")
    else
        println(io,length(kids)," total")
    end
    bykind = Dict{String,Int}()
    for c in kids
        k = c isa Labware ? product(c).name : string(nameof(typeof(c)))
        bykind[k] = get(bykind,k,0)+1
    end
    for k in sort(collect(keys(bykind)))
        println(io,"  ",k,": ",bykind[k])
    end
    return nothing
end

"""
    _attributes_summary(io::IO,x::Location)

Print `x`'s environment (own attributes overriding inherited ones, via [`environment`](@ref)) as a
table, with an `Own`/`inherited` column distinguishing locally-set attributes from inherited ones.
Prints nothing if the environment is empty.
"""
function _attributes_summary(io::IO,x::Location)
    env = environment(x)
    isempty(env) && return nothing
    own = attributes(x)
    println(io)
    printstyled(io,"Attributes:";bold=true)
    println(io)
    names = sort(collect(keys(env)))
    df = DataFrame(Attribute=names,Value=[string(env[n]) for n in names],
                   Source=[haskey(own,n) ? "own" : "inherited" for n in names])
    show(io,df;eltypes=false,show_row_number=false,summary=false)
    println(io)
    return nothing
end

"""
    _reads_summary(io::IO,x::Location;nshow::Integer=3)

Print `x`'s reads grouped by [`ReadKind`](@ref), most recent `nshow` per kind (with a "+N more" tail
note if truncated). Prints nothing if `x` has no reads.
"""
function _reads_summary(io::IO,x::Location;nshow::Integer=3)
    rs = reads(x)
    isempty(rs) && return nothing
    println(io)
    printstyled(io,"Reads:";bold=true)
    println(io)
    bykind = Dict{Symbol,Vector{Read}}()
    for r in rs
        push!(get!(()->Read[],bykind,read_kind(r).name),r)
    end
    for k in sort(collect(keys(bykind)))
        group = sort(bykind[k];by=_read_sort_key,rev=true)
        println(io,"  ",k,":")
        for r in first(group,min(nshow,length(group)))
            t = read_time(r)
            println(io,"    ",r,"  (",isnothing(t) ? "no time" : t,")")
        end
        if length(group) > nshow
            println(io,"    +",length(group)-nshow," more")
        end
    end
    return nothing
end

"""
    _capabilities_summary(io::IO,x::Location)

Print `x`'s capability data (performable operations, actuatable attributes, readable types) if
`is_capable(x)` -- independent of `x`'s concrete `Location` subtype. Prints nothing otherwise.
"""
function _capabilities_summary(io::IO,x::Location)
    is_capable(x) || return nothing
    println(io)
    printstyled(io,"Instrument capabilities:";bold=true)
    println(io)
    println(io,"  performable operations: ",join(sort(string.(nameof.(performable_operations(x)))),", "))
    println(io,"  actuatable attributes: ",join(sort(string.(collect(actuatable_attributes(x)))),", "))
    println(io,"  readable types: ",join(sort(string.(collect(readable_types(x)))),", "))
    return nothing
end

function Base.show(io::IO,::MIME"text/plain",x::GenericLocation)
    _location_header(io,x)
    _capabilities_summary(io,x)
    _children_summary(io,x)
    _attributes_summary(io,x)
    _reads_summary(io,x)
end

function Base.show(io::IO,::MIME"text/plain",x::Labware)
    _location_header(io,x)
    println(io)
    printstyled(io,"Labware:";bold=true)
    print(io," shape ",shape(x),", vendor ",vendor(x),", catalog ",catalog(x))
    println(io)
    _capabilities_summary(io,x)
    _children_summary(io,x)
    _attributes_summary(io,x)
    _reads_summary(io,x)
end

function Base.show(io::IO,::MIME"text/plain",x::Well)
    _location_header(io,x)
    println(io)
    printstyled(io,"Well:";bold=true)
    println(io," capacity ",wellcapacity(x))
    println(io)
    show(io,MIME("text/plain"),stock(x))
    println(io)
    _attributes_summary(io,x)
    _reads_summary(io,x)
end

