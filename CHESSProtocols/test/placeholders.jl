# Placeholder step types that exercise the interfaces; the real step types are a later phase.

import CHESSProtocols: step_type_name, step_type_version, parse_step, bind_step, verify_step, lower_step

struct PlaceholderTransfer <: StepType end
step_type_name(::PlaceholderTransfer) = "placeholder_transfer"
step_type_version(::PlaceholderTransfer) = 1

function parse_step(::PlaceholderTransfer, step::Step, ctx)
    p = step.params
    for key in ("source", "destination", "quantity", "unit")
        haskey(p, key) || throw(StepError("missing parameter \"$key\""))
    end
    src = require_role!(ctx, parse_locref(p["source"]))
    dst = require_role!(ctx, parse_locref(p["destination"]))
    p["quantity"] isa Real || throw(StepError("quantity must be a number"))
    u = try
        Unitful.uparse(p["unit"]; unit_context = [Unitful, CHESSCore.JensenLabUnits])
    catch
        throw(StepError("unknown unit \"$(p["unit"])\""))
    end
    q = p["quantity"] * u
    q isa Union{Unitful.Volume,Unitful.Mass} || throw(StepError("quantity must be a volume or a mass"))
    return (source = src, destination = dst, quantity = q)
end

function bind_step(::PlaceholderTransfer, x, ctx)
    resolve_ref(ctx, x.source)
    resolve_ref(ctx, x.destination)
    return x
end

function verify_step(::PlaceholderTransfer, x, ctx)
    src = resolve_ref(ctx, x.source)
    src isa Well || report!(ctx, "source must be a well")
    resolve_ref(ctx, x.destination) isa Well || report!(ctx, "destination must be a well")
    return nothing
end

lower_step(::PlaceholderTransfer, x, ctx) =
    emit!(ctx, :transfer; source = x.source, destination = x.destination, quantity = x.quantity)

# A composite: splits one transfer into two halves.
const SplitTransfer = FunctionStepType("placeholder_split", 1;
    parse = (step, ctx) -> begin
        for key in ("source", "destination", "quantity", "unit")
            haskey(step.params, key) || throw(StepError("missing parameter \"$key\""))
        end
        step.params
    end,
    expand = (p, ctx) -> [child_step("placeholder_transfer", 1; source = p["source"],
                                     destination = p["destination"], quantity = p["quantity"] / 2,
                                     unit = p["unit"]) for _ in 1:2])

# A generic step type that emits one instruction as written: {"kind": "transfer", "args": {...}}. Location
# arguments are written as references, quantities as strings such as "50 µL", and the component, read kind
# and attribute by the names below.
const _LOC_KEYS = ("source", "destination", "location", "child", "parent", "instrument")

function _op_arg(ctx, key, v)
    key in _LOC_KEYS && return require_role!(ctx, parse_locref(v))
    if key == "quantity"
        amount, unit = split(v)
        return parse(Float64, amount) * Unitful.uparse(unit; unit_context = [Unitful, CHESSCore.JensenLabUnits])
    end
    key == "component" && return rgt"water"
    key == "read" && return ProtocolTestLab.PAbsorbance
    key == "attribute" && return ProtocolTestLab.PHumidity(v * u"percent")
    return v
end

const PlaceholderOp = FunctionStepType("placeholder_op", 1;
    parse = (step, ctx) -> begin
        haskey(step.params, "kind") || throw(StepError("missing parameter \"kind\""))
        args = Dict{String,Any}(k => _op_arg(ctx, k, v) for (k, v) in get(step.params, "args", Dict()))
        (kind = Symbol(step.params["kind"]), args = args)
    end,
    bind = (x, ctx) -> begin
        for (k, v) in x.args
            v isa LocRef && resolve_ref(ctx, v)
        end
        x
    end,
    lower = (x, ctx) -> emit!(ctx, x.kind; (Symbol(k) => v for (k, v) in x.args)...))

# A step type whose verify pass checks that a well is sterile in the state reached so far.
const RequireSterile = FunctionStepType("placeholder_require_sterile", 1;
    parse = (step, ctx) -> require_role!(ctx, parse_locref(step.params["location"])),
    verify = (ref, ctx) -> begin
        w = resolve_ref(ctx, ref)
        is_sterile(w) || report!(ctx, "$(locref_string(ref)) is not sterile")
    end)

# A composite that expands to `count` reads of every well of a plate: a time course.
const TimeCourse = FunctionStepType("placeholder_time_course", 1;
    expand = (p, ctx) -> begin
        plate = resolve_ref(ctx, parse_locref(p["plate"]))
        names = [name(w) for w in children(plate)]
        [child_step("placeholder_read_wells", 1; plate = p["plate"], point = k, names = names)
         for k in 1:p["count"]]
    end)
const ReadWells = FunctionStepType("placeholder_read_wells", 1;
    lower = (p, ctx) -> begin
        ref = parse_locref(p["plate"])
        for n in p["names"]
            emit!(ctx, :plan_read; location = LocRef(ref.role, vcat(ref.path, n)), read = ProtocolTestLab.PAbsorbance)
        end
    end)
