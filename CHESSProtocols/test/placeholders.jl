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
    resolve(ctx, x.source)
    resolve(ctx, x.destination)
    return x
end

function verify_step(::PlaceholderTransfer, x, ctx)
    src = resolve(ctx, x.source)
    src isa Well || report!(ctx, "source must be a well")
    resolve(ctx, x.destination) isa Well || report!(ctx, "destination must be a well")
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
