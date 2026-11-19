const COMPONENT_CLASSES = Dict{Symbol,Any}(:liquid => Liquid, :solid => Solid, :organism => Organism, :solution => Solution)

_class(::Nothing) = nothing
function _class(x::Union{Symbol,AbstractString})
    haskey(COMPONENT_CLASSES, Symbol(x)) ||
        throw(ArgumentError("unknown component class \"$x\"; expected one of $(join(sort!(string.(keys(COMPONENT_CLASSES))), ", "))"))
    return COMPONENT_CLASSES[Symbol(x)]
end
_class(x) = x in values(COMPONENT_CLASSES) ? x : throw(ArgumentError("unknown component class $x"))

_arg(instr, key) = haskey(instr.args, key) ? instr.args[key] :
    throw(ArgumentError("instruction $(instr.kind) needs argument \"$key\""))

"""
    instruction_operation(instr::Instruction, locate) -> (fun, args::Tuple, kwargs::NamedTuple)

The `CHESSCore` operation an [`Instruction`](@ref) stands for, with its arguments. `locate` turns a
location reference (a [`LocRef`](@ref) or its string form) into a `Location`. Targets apply the result
with `fun(args...; kwargs...)` or hand it to a database's `encumber`, so an instruction means the same
operation on every target. An `instrument` argument is checked against the instrument's
`performable_operations` and throws `ArgumentError` when the instrument cannot perform the operation.

| kind | arguments | operation |
|:--|:--|:--|
| `:transfer` | `source`, `destination`, `quantity`; optional `aseptic`, `class`, `configuration`, `instrument` | `transfer!` |
| `:discard` | `source`, `quantity`; optional `aseptic`, `class`, `instrument` | `discard!` |
| `:move` | `child`, `parent`; optional `lock`, `instrument` | `move_into!` |
| `:lock`, `:unlock`, `:activate`, `:deactivate` | `location`; optional `instrument` | `lock!`, `unlock!`, `activate!`, `deactivate!` |
| `:set_attribute` | `location`, `attribute`; optional `instrument` | `set_attribute!` |
| `:observe` | `location` with `component` and `quantity`, or with `facet` and `value`; optional `instrument` | `observe!` |
| `:plan_read` | `location`, `read` (a read kind); optional `unit`, `instrument` | `:plan_read` |

`class` is `:liquid`, `:solid`, `:organism` or `:solution` (or the CHESSCore type) and selects one
class of component. A planned read has no operation in `CHESSCore`; its function is the symbol
`:plan_read`, which a memory target accepts without changing anything and a database target records.
"""
function instruction_operation(instr::Instruction, locate)
    a = instr.args
    loc(key) = locate(_arg(instr, key))
    kw = NamedTuple()
    function with_flags(kw)
        haskey(a, "aseptic") && (kw = merge(kw, (aseptic = Bool(a["aseptic"]),)))
        haskey(a, "class") && !isnothing(a["class"]) && (kw = merge(kw, (class = _class(a["class"]),)))
        return kw
    end
    k = instr.kind
    fun, args = if k === :transfer
        kw = with_flags(kw)
        cfg = haskey(a, "configuration") ? (String(a["configuration"]),) : ()
        transfer!, (loc("source"), loc("destination"), _arg(instr, "quantity"), cfg...)
    elseif k === :discard
        kw = with_flags(kw)
        discard!, (loc("source"), _arg(instr, "quantity"))
    elseif k === :move
        move_into!, (loc("parent"), loc("child"), Bool(get(a, "lock", false)))
    elseif k === :lock
        lock!, (loc("location"),)
    elseif k === :unlock
        unlock!, (loc("location"),)
    elseif k === :activate
        activate!, (loc("location"),)
    elseif k === :deactivate
        deactivate!, (loc("location"),)
    elseif k === :set_attribute
        set_attribute!, (loc("location"), _arg(instr, "attribute"))
    elseif k === :observe
        if haskey(a, "facet")
            observe!, (loc("location"), Symbol(a["facet"]), _arg(instr, "value"))
        else
            observe!, (loc("location"), _arg(instr, "component"), _arg(instr, "quantity"))
        end
    elseif k === :plan_read
        args = (loc("location"), _arg(instr, "read"))
        haskey(a, "unit") && (args = (args..., a["unit"]))
        :plan_read, args
    else
        throw(ArgumentError("unknown instruction kind :$k"))
    end
    if haskey(a, "instrument")
        inst = locate(a["instrument"])
        CHESSCore._check_capability(inst, fun === :plan_read ? record_read! : fun)
    end
    return fun, args, kw
end
