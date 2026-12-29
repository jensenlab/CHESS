

"""
    WellCapacityError(vol,cap)

The volume `vol` exceeds the capacity `cap` of its well.

"""
struct WellCapacityError <:Exception
    vol::Any
    cap::Any
 end

function Base.showerror(io::IO, e::WellCapacityError)
    print(io, "Well Capacity Error: ", e.vol ," is greater than the well's capacity (",e.cap,")")
    nothing
end 


"""
    MixingError(chem,msg)

chemical `chem` causes a mixing operation to be invalid
"""
struct MixingError <: Exception
    chem::Any
    msg::Any
end 

function Base.showerror(io::IO,e::MixingError)
    print(io,"Mixing Error with ",e.chem)
    print(io,"\n",e.msg)
    nothing 
end 


"""
    AlreadyLocatedInError

The two locations already share a parent-child relationship
"""
struct AlreadyLocatedInError <: Exception 
end 

function Base.showerror(io::IO,e::AlreadyLocatedInError)
    print(io,"Already-Located-In Error")
end 


"""
    PlacementError(parent,child,reasons)

`child` cannot be placed in `parent`: `reasons` lists the rules of [`fit`](@ref) that failed (the slot does
not hold the child, the geometry does not clear, the cells are taken, the stack is full, ...).
"""
struct PlacementError <: Exception
    parent::Any
    child::Any
    reasons::Vector{String}
end

function Base.showerror(io::IO,e::PlacementError)
    print(io,"Placement Error: ",e.child," cannot be placed in ",e.parent)
    for r in e.reasons
        print(io,"\n  - ",r)
    end
    nothing
end


"""
    LockedLocationError(loc)

The location cannot be moved because it is locked
"""
struct LockedLocationError <: Exception
    loc::Any
end

function Base.showerror(io::IO,e::LockedLocationError)
    print(io, "Locked Location Error with: ",e.loc)
    nothing
end


"""
    FixedMembershipError(loc,msg)

`loc`'s children are fixed and cannot be added to or removed from through the normal movement API.
"""
struct FixedMembershipError <: Exception
    loc::Any
    msg::Any
end

function Base.showerror(io::IO,e::FixedMembershipError)
    print(io,"Fixed Membership Error with ",e.loc)
    print(io,"\n",e.msg)
    nothing
end


"""
    ChildNotFoundError(loc,name)

No child of `loc` has the given `name`.
"""
struct ChildNotFoundError <: Exception
    loc::Any
    name::Any
end

function Base.showerror(io::IO,e::ChildNotFoundError)
    print(io,"Child Not Found Error: no child of ",e.loc," named ",e.name)
    nothing
end


"""
    AmbiguousChildNameError(loc,name,matches)

More than one child of `loc` has the given `name`.
"""
struct AmbiguousChildNameError <: Exception
    loc::Any
    name::Any
    matches::Any
end

function Base.showerror(io::IO,e::AmbiguousChildNameError)
    print(io,"Ambiguous Child Name Error: ",length(e.matches)," children of ",e.loc," are named ",e.name)
    nothing
end


"""
    UncommittedLocationError(loc)

An uncommitted Location (no `location_id`) was passed to a function that requires the location to
already be tracked in the database.
"""
struct UncommittedLocationError <: Exception
    loc::Any
end

function Base.showerror(io::IO,e::UncommittedLocationError)
    print(io,"Uncommitted Location Error: ",e.loc," has no location_id and has not been committed. See commit_location!.")
    nothing
end
