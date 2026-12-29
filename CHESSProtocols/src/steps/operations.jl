# Version 1 step types that compile to themselves: one step is one instruction. Parameters are JSON values;
# locations are written as references ("plate3/B2"), quantities as "50 µL", a class as "liquid".

_class_dim_ok(cls::Symbol, q) = cls in (:liquid, :solution) ? _isvolume(q) : cls === :solid ? _ismass(q) : _isbiomass(q)

function _parse_class_quantity(ctx, p)
    q = _param(ctx, p, "quantity", :amount)
    cls = _param(ctx, p, "class", :class; default = nothing)
    if !isnothing(cls) && !_class_dim_ok(cls, q)
        throw(StepError("a quantity of class \"$cls\" must be $(cls === :solid ? "a mass" : cls === :organism ? "a biomass" : "a volume"), got $(quantity_string(q))"))
    end
    return q, cls
end

function _common_flags!(a, ctx, p)
    asp = _param(ctx, p, "aseptic", :bool; default = nothing)
    isnothing(asp) || (a["aseptic"] = asp)
    ins = _param(ctx, p, "instrument", :loc; default = nothing)
    isnothing(ins) || (a["instrument"] = ins)
    return a
end

# Bind: every location in the parsed instruction arguments must resolve.
function _bind_locs(a, ctx)
    for v in values(a)
        v isa LocRef && resolve_ref(ctx, v)
    end
    return a
end

_emit_args(ctx, kind, a) = emit!(ctx, kind; (Symbol(k) => v for (k, v) in a)...)

function _verify_well(ctx, a, keys...)
    for k in keys
        haskey(a, k) || continue
        resolve_ref(ctx, a[k]) isa Well || report!(ctx, "$k \"$(_ls(a[k]))\" must be a well")
    end
end

const TRANSFER_STEP = FunctionStepType("transfer", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "source", "destination", "quantity", "class", "aseptic", "configuration", "instrument")
        a = Dict{String,Any}("source" => _param(ctx, p, "source", :loc), "destination" => _param(ctx, p, "destination", :loc))
        a["quantity"], cls = _parse_class_quantity(ctx, p)
        isnothing(cls) || (a["class"] = cls)
        cfg = _param(ctx, p, "configuration", :string; default = nothing)
        isnothing(cfg) || (a["configuration"] = cfg)
        _common_flags!(a, ctx, p)
    end,
    bind = _bind_locs,
    verify = (a, ctx) -> _verify_well(ctx, a, "source", "destination"),
    lower = (a, ctx) -> _emit_args(ctx, :transfer, a))

const DISCARD_STEP = FunctionStepType("discard", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "source", "quantity", "class", "aseptic", "instrument")
        a = Dict{String,Any}("source" => _param(ctx, p, "source", :loc))
        a["quantity"], cls = _parse_class_quantity(ctx, p)
        isnothing(cls) || (a["class"] = cls)
        _common_flags!(a, ctx, p)
    end,
    bind = _bind_locs,
    verify = (a, ctx) -> _verify_well(ctx, a, "source"),
    lower = (a, ctx) -> _emit_args(ctx, :discard, a))

const MOVE_STEP = FunctionStepType("move", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "child", "parent", "lock", "instrument")
        a = Dict{String,Any}("child" => _param(ctx, p, "child", :loc), "parent" => _param(ctx, p, "parent", :loc))
        lk = _param(ctx, p, "lock", :bool; default = nothing)
        isnothing(lk) || (a["lock"] = lk)
        ins = _param(ctx, p, "instrument", :loc; default = nothing)
        isnothing(ins) || (a["instrument"] = ins)
        a
    end,
    bind = _bind_locs,
    lower = (a, ctx) -> _emit_args(ctx, :move, a))

const SET_ENVIRONMENT_STEP = FunctionStepType("set_environment", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "location", "attribute", "value", "instrument")
        a = Dict{String,Any}("location" => _param(ctx, p, "location", :loc))
        kind = _param(ctx, p, "attribute", :attribute_kind)
        value = _param(ctx, p, "value", :quantity)
        a["attribute"] = try
            kind(value)
        catch e
            e isa Unitful.DimensionError ? throw(StepError("parameter \"value\": $(quantity_string(value)) does not match the unit of attribute \"$(p["attribute"])\"")) : rethrow()
        end
        ins = _param(ctx, p, "instrument", :loc; default = nothing)
        isnothing(ins) || (a["instrument"] = ins)
        a
    end,
    bind = _bind_locs,
    lower = (a, ctx) -> _emit_args(ctx, :set_attribute, a))

const ACTIVATE_STEP = FunctionStepType("activate", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "location", "active", "instrument")
        a = Dict{String,Any}("location" => _param(ctx, p, "location", :loc))
        ins = _param(ctx, p, "instrument", :loc; default = nothing)
        isnothing(ins) || (a["instrument"] = ins)
        (args = a, active = _param(ctx, p, "active", :bool; default = true))
    end,
    bind = (x, ctx) -> (_bind_locs(x.args, ctx); x),
    lower = (x, ctx) -> _emit_args(ctx, x.active ? :activate : :deactivate, x.args))

const LOCK_STEP = FunctionStepType("lock", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "location", "locked", "instrument")
        a = Dict{String,Any}("location" => _param(ctx, p, "location", :loc))
        ins = _param(ctx, p, "instrument", :loc; default = nothing)
        isnothing(ins) || (a["instrument"] = ins)
        (args = a, locked = _param(ctx, p, "locked", :bool; default = true))
    end,
    bind = (x, ctx) -> (_bind_locs(x.args, ctx); x),
    lower = (x, ctx) -> _emit_args(ctx, x.locked ? :lock : :unlock, x.args))

const OBSERVE_STEP = FunctionStepType("observe", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "location", "facet", "value", "component", "quantity", "instrument")
        a = Dict{String,Any}("location" => _param(ctx, p, "location", :loc))
        isfacet = haskey(p, "facet")
        iscomp = haskey(p, "component") || haskey(p, "quantity")
        isfacet == iscomp && throw(StepError("an observation needs either \"facet\" and \"value\" or \"component\" and \"quantity\""))
        if isfacet
            a["facet"] = _param(ctx, p, "facet", :facet)
            a["value"] = _param(ctx, p, "value", :bool)
        else
            comp = _param(ctx, p, "component", :component)
            q = _param(ctx, p, "quantity", :amount)
            ok = comp isa Liquid ? _isvolume(q) : comp isa AbstractSolid ? _ismass(q) : comp isa Strain ? _isbiomass(q) : false
            ok || throw(StepError("parameter \"quantity\": $(quantity_string(q)) does not suit a $(nameof(typeof(comp)))"))
            a["component"] = comp
            a["quantity"] = q
        end
        ins = _param(ctx, p, "instrument", :loc; default = nothing)
        isnothing(ins) || (a["instrument"] = ins)
        a
    end,
    bind = _bind_locs,
    verify = (a, ctx) -> haskey(a, "component") && _verify_well(ctx, a, "location"),
    lower = (a, ctx) -> _emit_args(ctx, :observe, a))

const PLAN_READ_STEP = FunctionStepType("plan_read", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "location", "read", "unit", "instrument")
        a = Dict{String,Any}("location" => _param(ctx, p, "location", :loc), "read" => _param(ctx, p, "read", :read_kind))
        if haskey(p, "unit")
            a["unit"] = _wrap("unit") do
                try
                    CHESSCore.string_to_unit(p["unit"])
                catch
                    throw(StepError("unknown unit \"$(p["unit"])\""))
                end
            end
        end
        ins = _param(ctx, p, "instrument", :loc; default = nothing)
        isnothing(ins) || (a["instrument"] = ins)
        a
    end,
    bind = _bind_locs,
    verify = (a, ctx) -> _verify_well(ctx, a, "location"),
    lower = (a, ctx) -> _emit_args(ctx, :plan_read, a))

# ---- non-operation forms ----

# The step with this ID, or one of its expansions, exists in the protocol.
function _step_exists(p::Protocol, id::AbstractString)
    any(s -> id == s.id || startswith(id, s.id * "."), p.steps)
end
_top_index(p::Protocol, id::AbstractString) = findfirst(s -> id == s.id || startswith(id, s.id * "."), p.steps)

const HOLD_STEP = FunctionStepType("hold", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "after", "before", "min", "max")
        after = _param(ctx, p, "after", :string)
        before = _param(ctx, p, "before", :string; default = nothing)
        mn = _param(ctx, p, "min", :time; default = nothing)
        mx = _param(ctx, p, "max", :time; default = nothing)
        isnothing(mn) && isnothing(mx) && throw(StepError("a hold needs \"min\", \"max\" or both"))
        isnothing(mn) || mn >= 0u"s" || throw(StepError("parameter \"min\": must not be negative"))
        isnothing(mx) || mx >= 0u"s" || throw(StepError("parameter \"max\": must not be negative"))
        isnothing(mn) || isnothing(mx) || mn <= mx || throw(StepError("\"min\" must not exceed \"max\""))
        isnothing(before) || before != after || throw(StepError("a hold cannot constrain a step against itself"))
        (after = after, before = before, min = mn, max = mx)
    end,
    verify = (x, ctx) -> begin
        _step_exists(ctx.protocol, x.after) || throw(StepError("hold refers to step \"$(x.after)\", which is not in the protocol"))
        if !isnothing(x.before)
            _step_exists(ctx.protocol, x.before) || throw(StepError("hold refers to step \"$(x.before)\", which is not in the protocol"))
            i, j = _top_index(ctx.protocol, x.after), _top_index(ctx.protocol, x.before)
            i <= j || throw(StepError("hold constrains \"$(x.before)\" relative to \"$(x.after)\", which comes later"))
        end
    end)

const MANUAL_MARK_STEP = FunctionStepType("manual_mark", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "text")
        (text = _param(ctx, p, "text", :string),)
    end)
