# Version 1 composite step types. Each is a Julia function from a step and the planned state to child steps.
# Children are built with `Children`/`add!`, so a hold can name the child it constrains.

# ---- weighing, solutions and dilutions ----

const WEIGH_IN_STEP = FunctionStepType("weigh_in", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "source", "destination", "mass", "class", "aseptic")
        (source = _param(ctx, p, "source", :loc), destination = _param(ctx, p, "destination", :loc),
         mass = _param(ctx, p, "mass", :mass), class = _param(ctx, p, "class", :class; default = nothing),
         aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.source); resolve_ref(ctx, x.destination); x),
    expand = (x, ctx) -> begin
        c = Children(ctx)
        add!(c, "transfer"; source = x.source, destination = x.destination, quantity = x.mass, class = x.class, aseptic = x.aseptic)
        finish(c)
    end)

const BRING_TO_VOLUME_STEP = FunctionStepType("bring_to_volume", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "destination", "diluent", "volume", "aseptic")
        (destination = _param(ctx, p, "destination", :loc), diluent = _param(ctx, p, "diluent", :loc),
         volume = _param(ctx, p, "volume", :volume), aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.destination); resolve_ref(ctx, x.diluent); x),
    expand = (x, ctx) -> begin
        have = volume_estimate(stock(_well(ctx, x.destination, "destination")))
        add = x.volume - have
        add < 0u"mL" && throw(StepError("\"$(_ls(x.destination))\" already holds $(have), more than the target $(x.volume)"))
        c = Children(ctx)
        add > 0u"mL" && add!(c, "transfer"; source = x.diluent, destination = x.destination, quantity = add, aseptic = x.aseptic)
        finish(c)
    end)

const MAKE_SOLUTION_STEP = FunctionStepType("make_solution", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "vessel", "solutes", "diluent", "volume", "initial_volume", "aseptic")
        solutes = map(1:length(_list(p, "solutes"))) do i
            it = _item(p, "solutes", i, "source", "mass")
            (source = _param(ctx, it, "source", :loc; label = "solutes[$i].source"),
             mass = _param(ctx, it, "mass", :mass; label = "solutes[$i].mass"))
        end
        v = _param(ctx, p, "volume", :volume)
        iv = _param(ctx, p, "initial_volume", :volume; default = nothing)
        isnothing(iv) || iv <= v || throw(StepError("\"initial_volume\" must not exceed \"volume\""))
        (vessel = _param(ctx, p, "vessel", :loc), solutes = solutes, diluent = _param(ctx, p, "diluent", :loc),
         volume = v, initial_volume = iv, aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.vessel); resolve_ref(ctx, x.diluent)
        for s in x.solutes
            resolve_ref(ctx, s.source)
        end
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        isnothing(x.initial_volume) || add!(c, "transfer"; source = x.diluent, destination = x.vessel,
                                            quantity = x.initial_volume, aseptic = x.aseptic)
        for s in x.solutes
            add!(c, "weigh_in"; source = s.source, destination = x.vessel, mass = s.mass, aseptic = x.aseptic)
        end
        add!(c, "bring_to_volume"; destination = x.vessel, diluent = x.diluent, volume = x.volume, aseptic = x.aseptic)
        finish(c)
    end)

# The concentration of `reagent` in `st`, in the family of `target`: mass per volume (g/L) for a mass or molar
# target, a volume fraction for a dimensionless one. `_as_family` converts the target to the same family.
function _concentration_family(target)
    d = Unitful.dimension(target)
    d == Unitful.dimension(u"g/L") && return :mass
    d == Unitful.dimension(u"mol/L") && return :molar
    d == Unitful.NoDims && return :fraction
    throw(StepError("cannot read $(target) as a concentration (use mass/volume, amount/volume or a percentage)"))
end

function _reagent_concentration(st, reagent, family)
    vol = volume_estimate(st)
    vol > 0u"mL" || throw(StepError("the source holds no volume"))
    if family === :fraction
        reagent isa Liquid || throw(StepError("a percentage concentration needs a liquid reagent, but \"$(name(reagent))\" is not"))
        return Unitful.uconvert(Unitful.NoUnits, get(liquids(st), reagent, 0u"mL") / vol)
    end
    mass = if reagent isa AbstractSolid
        get(solids(st), reagent, 0u"g")
    else
        d = density(reagent)
        ismissing(d) && throw(StepError("\"$(name(reagent))\" has no density"))
        get(liquids(st), reagent, 0u"mL") * d
    end
    return Unitful.uconvert(u"g/L", mass / vol)
end

function _as_family(reagent, target, family)
    family === :fraction && return Unitful.uconvert(Unitful.NoUnits, target)
    family === :mass && return Unitful.uconvert(u"g/L", target)
    mw = molecular_weight(reagent)
    ismissing(mw) && throw(StepError("\"$(name(reagent))\" has no molecular weight, so a molar concentration cannot be converted"))
    return Unitful.uconvert(u"g/L", target * mw)
end

const DILUTE_TO_CONCENTRATION_STEP = FunctionStepType("dilute_to_concentration", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "source", "destination", "diluent", "reagent", "concentration", "volume", "aseptic")
        reagent = _param(ctx, p, "reagent", :component)
        reagent isa Union{AbstractSolid,Liquid} || throw(StepError("parameter \"reagent\": must be a solid or liquid reagent"))
        c = _param(ctx, p, "concentration", :quantity)
        (source = _param(ctx, p, "source", :loc), destination = _param(ctx, p, "destination", :loc),
         diluent = _param(ctx, p, "diluent", :loc), reagent = reagent, concentration = c,
         volume = _param(ctx, p, "volume", :volume), aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.source); resolve_ref(ctx, x.destination); resolve_ref(ctx, x.diluent); x),
    expand = (x, ctx) -> begin
        st = stock(_well(ctx, x.source, "source"))
        family = _concentration_family(x.concentration)
        c1 = _reagent_concentration(st, x.reagent, family)
        c2 = _as_family(x.reagent, x.concentration, family)
        c1 > zero(c1) || throw(StepError("the source holds none of \"$(name(x.reagent))\""))
        c2 <= c1 || throw(StepError("the target $(x.concentration) is above the source concentration"))
        v1 = Unitful.uconvert(u"mL", x.volume * Unitful.uconvert(Unitful.NoUnits, c2 / c1))
        c = Children(ctx)
        add!(c, "transfer"; source = x.source, destination = x.destination, quantity = v1, aseptic = x.aseptic)
        v1 < x.volume && add!(c, "transfer"; source = x.diluent, destination = x.destination,
                              quantity = x.volume - v1, aseptic = x.aseptic)
        finish(c)
    end)

const SERIAL_DILUTION_STEP = FunctionStepType("serial_dilution", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "source", "diluent", "destinations", "factor", "volume", "discard_last", "aseptic")
        dests = LocRef[_param(ctx, Dict("d" => d), "d", :loc; label = "destinations[$i]") for (i, d) in enumerate(_list(p, "destinations"))]
        factor = _param(ctx, p, "factor", :number)
        factor > 1 || throw(StepError("parameter \"factor\": must be greater than 1"))
        (source = _param(ctx, p, "source", :loc), diluent = _param(ctx, p, "diluent", :loc), destinations = dests,
         factor = factor, volume = _param(ctx, p, "volume", :volume),
         discard_last = _param(ctx, p, "discard_last", :bool; default = true),
         aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.source); resolve_ref(ctx, x.diluent)
        foreach(d -> resolve_ref(ctx, d), x.destinations)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        diluent_volume = (x.factor - 1) * x.volume
        for d in x.destinations
            add!(c, "transfer"; source = x.diluent, destination = d, quantity = diluent_volume, aseptic = x.aseptic)
        end
        prev = x.source
        for d in x.destinations
            add!(c, "transfer"; source = prev, destination = d, quantity = x.volume, aseptic = x.aseptic)
            prev = d
        end
        x.discard_last && add!(c, "discard"; source = last(x.destinations), quantity = x.volume, aseptic = x.aseptic)
        finish(c)
    end)

# Titrant added as a list of cumulative volumes: each addition is the difference to the previous one, and
# a planned read follows each addition (and precedes the first when `read_initial` is true).
const TITRATE_STEP = FunctionStepType("titrate", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "vessel", "titrant", "cumulative", "read", "unit", "instrument", "read_initial", "aseptic")
        cum = [_param(ctx, Dict("v" => v), "v", :volume; label = "cumulative[$i]") for (i, v) in enumerate(_list(p, "cumulative"))]
        cum[1] > 0u"µL" || throw(StepError("parameter \"cumulative[1]\": must be positive"))
        for i in 2:length(cum)
            cum[i] > cum[i-1] || throw(StepError("parameter \"cumulative[$i]\": $(quantity_string(cum[i])) is not above the previous volume $(quantity_string(cum[i-1]))"))
        end
        read = _param(ctx, p, "read", :string; default = nothing)
        isnothing(read) && any(k -> haskey(p, k), ("unit", "instrument", "read_initial")) &&
            throw(StepError("\"unit\", \"instrument\" and \"read_initial\" need a \"read\""))
        (vessel = _param(ctx, p, "vessel", :loc), titrant = _param(ctx, p, "titrant", :loc), cumulative = cum, read = read,
         unit = get(p, "unit", nothing), instrument = _param(ctx, p, "instrument", :loc; default = nothing),
         read_initial = _param(ctx, p, "read_initial", :bool; default = true),
         aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.vessel); resolve_ref(ctx, x.titrant); isnothing(x.instrument) || resolve_ref(ctx, x.instrument)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        read!() = isnothing(x.read) || add!(c, "plan_read"; location = x.vessel, read = x.read, unit = x.unit, instrument = x.instrument)
        x.read_initial && read!()
        prev = zero(first(x.cumulative))
        for v in x.cumulative
            add!(c, "transfer"; source = x.titrant, destination = x.vessel, quantity = float(v - prev), aseptic = x.aseptic)
            read!()
            prev = v
        end
        finish(c)
    end)

# ---- separations and cultures ----

const DECANT_STEP = FunctionStepType("decant", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "vessel", "residual", "into", "aseptic")
        (vessel = _param(ctx, p, "vessel", :loc), residual = _param(ctx, p, "residual", :volume; default = 0u"µL"),
         into = _param(ctx, p, "into", :loc; default = nothing), aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.vessel); isnothing(x.into) || resolve_ref(ctx, x.into); x),
    expand = (x, ctx) -> begin
        liquid = _liquid_volume(stock(_well(ctx, x.vessel, "vessel")))
        liquid > 0u"mL" || throw(StepError("\"$(_ls(x.vessel))\" holds no liquid to remove"))
        x.residual < liquid || throw(StepError("\"$(_ls(x.vessel))\" holds $(liquid) of liquid, not more than the residual $(x.residual)"))
        removed = x.residual == 0u"µL" ? liquid : liquid - x.residual
        c = Children(ctx)
        if isnothing(x.into)
            add!(c, "discard"; source = x.vessel, quantity = removed, class = :solution, aseptic = x.aseptic)
        else
            add!(c, "transfer"; source = x.vessel, destination = x.into, quantity = removed, class = :solution, aseptic = x.aseptic)
        end
        finish(c)
    end)

const CENTRIFUGE_STEP = FunctionStepType("centrifuge", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "instrument", "speed", "time")
        (instrument = _param(ctx, p, "instrument", :loc), speed = _param(ctx, p, "speed", :string; default = nothing),
         time = _param(ctx, p, "time", :time))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.instrument); x),
    expand = (x, ctx) -> begin
        c = Children(ctx)
        on = add!(c, "activate"; location = x.instrument)
        off = string(ctx.step.id, ".", length(c.steps) + 2)
        add!(c, "hold"; after = on, before = off, min = x.time)
        add!(c, "activate"; location = x.instrument, active = false)
        finish(c)
    end)

const WASH_STEP = FunctionStepType("wash", 1;
    parse = (step, ctx) -> begin
        p = step.params
        method = _param(ctx, p, "method", :string)
        method in ("centrifuge", "filter") || throw(StepError("parameter \"method\": must be \"centrifuge\" or \"filter\", got $(repr(method))"))
        _only!(p, "vessel", "method", "medium", "volume", "cycles", "residual", "centrifuge", "speed", "time", "waste", "aseptic")
        cycles = _param(ctx, p, "cycles", :int)
        cycles >= 1 || throw(StepError("parameter \"cycles\": must be at least 1"))
        cent = _param(ctx, p, "centrifuge", :loc; default = nothing)
        if method == "centrifuge"
            isnothing(cent) && throw(StepError("a centrifuge wash needs \"centrifuge\""))
            haskey(p, "time") || throw(StepError("a centrifuge wash needs \"time\""))
        end
        (vessel = _param(ctx, p, "vessel", :loc), method = method, medium = _param(ctx, p, "medium", :loc),
         volume = _param(ctx, p, "volume", :volume), cycles = cycles,
         residual = _param(ctx, p, "residual", :volume; default = 0u"µL"), centrifuge = cent,
         speed = _param(ctx, p, "speed", :string; default = nothing), time = _param(ctx, p, "time", :time; default = nothing),
         waste = _param(ctx, p, "waste", :loc; default = nothing), aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.vessel); resolve_ref(ctx, x.medium)
        for r in (x.centrifuge, x.waste)
            isnothing(r) || resolve_ref(ctx, r)
        end
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        for _ in 1:x.cycles
            x.method == "centrifuge" && add!(c, "centrifuge"; instrument = x.centrifuge, speed = x.speed, time = x.time)
            # Both methods end in the same removal of the liquid phase; a filter passes the liquid to `waste`.
            add!(c, "decant"; vessel = x.vessel, residual = x.residual, into = x.waste, aseptic = x.aseptic)
            add!(c, "transfer"; source = x.medium, destination = x.vessel, quantity = x.volume, aseptic = x.aseptic)
        end
        finish(c)
    end)

const LYOPHILIZE_STEP = FunctionStepType("lyophilize", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "vessel", "instrument", "time", "aseptic")
        (vessel = _param(ctx, p, "vessel", :loc), instrument = _param(ctx, p, "instrument", :loc; default = nothing),
         time = _param(ctx, p, "time", :time; default = nothing), aseptic = _param(ctx, p, "aseptic", :bool; default = nothing))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.vessel); isnothing(x.instrument) || resolve_ref(ctx, x.instrument); x),
    expand = (x, ctx) -> begin
        liquid = _liquid_volume(stock(_well(ctx, x.vessel, "vessel")))
        liquid > 0u"mL" || throw(StepError("\"$(_ls(x.vessel))\" holds no liquid to remove"))
        c = Children(ctx)
        on = isnothing(x.instrument) ? nothing : add!(c, "activate"; location = x.instrument)
        add!(c, "discard"; source = x.vessel, quantity = liquid, class = :liquid, aseptic = x.aseptic)
        if !isnothing(x.instrument)
            if !isnothing(x.time)
                add!(c, "hold"; after = on, before = string(ctx.step.id, ".", length(c.steps) + 2), min = x.time)
            end
            add!(c, "activate"; location = x.instrument, active = false)
        end
        finish(c)
    end)

const INOCULATE_STEP = FunctionStepType("inoculate", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "source", "destination", "volume", "aseptic")
        (source = _param(ctx, p, "source", :loc), destination = _param(ctx, p, "destination", :loc),
         volume = _param(ctx, p, "volume", :volume), aseptic = _param(ctx, p, "aseptic", :bool; default = true))
    end,
    bind = (x, ctx) -> (resolve_ref(ctx, x.source); resolve_ref(ctx, x.destination); x),
    expand = (x, ctx) -> begin
        c = Children(ctx)
        add!(c, "transfer"; source = x.source, destination = x.destination, quantity = x.volume, aseptic = x.aseptic)
        finish(c)
    end)

# An environment is a list of {"attribute": name, "value": quantity} applied to one location.
function _parse_environment(ctx, p, key)
    map(1:length(_list(p, key; required = false, nonempty = false))) do i
        it = _item(p, key, i, "attribute", "value")
        attr = _param(ctx, it, "attribute", :string; label = "$key[$i].attribute")
        value = _param(ctx, it, "value", :quantity; label = "$key[$i].value")
        k = _param(ctx, it, "attribute", :attribute_kind; label = "$key[$i].attribute")
        try
            k(value)
        catch e
            e isa Unitful.DimensionError ? throw(StepError("parameter \"$key[$i].value\": $(quantity_string(value)) does not match the unit of attribute \"$attr\"")) : rethrow()
        end
        (attribute = attr, value = value)
    end
end

function _add_environment!(c, location, env)
    for e in env
        add!(c, "set_environment"; location = location, attribute = e.attribute, value = e.value)
    end
end

const START_CULTURE_STEP = FunctionStepType("start_culture", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "stock", "vessel", "volume", "workspace", "storage", "incubator", "environment", "duration", "aseptic")
        inc = _param(ctx, p, "incubator", :loc; default = nothing)
        env = _parse_environment(ctx, p, "environment")
        dur = _param(ctx, p, "duration", :time; default = nothing)
        isnothing(inc) && (!isempty(env) || !isnothing(dur)) &&
            throw(StepError("\"environment\" and \"duration\" need an \"incubator\""))
        (stock = _param(ctx, p, "stock", :loc), vessel = _param(ctx, p, "vessel", :loc),
         volume = _param(ctx, p, "volume", :volume; default = 1u"µL"),
         workspace = _param(ctx, p, "workspace", :loc; default = nothing), storage = _param(ctx, p, "storage", :loc; default = nothing),
         incubator = inc, environment = env, duration = dur, aseptic = _param(ctx, p, "aseptic", :bool; default = true))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.stock); resolve_ref(ctx, x.vessel)
        for r in (x.workspace, x.storage, x.incubator)
            isnothing(r) || resolve_ref(ctx, r)
        end
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        isnothing(x.workspace) || add!(c, "move"; child = _holder(ctx, x.stock), parent = x.workspace)
        add!(c, "transfer"; source = x.stock, destination = x.vessel, quantity = x.volume, aseptic = x.aseptic)
        isnothing(x.storage) || add!(c, "move"; child = _holder(ctx, x.stock), parent = x.storage)
        if !isnothing(x.incubator)
            _add_environment!(c, x.incubator, x.environment)
            moved = add!(c, "move"; child = _holder(ctx, x.vessel), parent = x.incubator)
            isnothing(x.duration) || add!(c, "hold"; after = moved, min = x.duration)
        end
        finish(c)
    end)

# ---- reads, sterilization and loading ----

const READ_PLATE_STEP = FunctionStepType("read_plate", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "plate", "read", "wells", "unit", "instrument")
        wells = haskey(p, "wells") ? String[_param(ctx, Dict("w" => w), "w", :string; label = "wells[$i]") for (i, w) in enumerate(_list(p, "wells"))] : nothing
        unit = nothing
        if haskey(p, "unit")
            unit = try
                CHESSCore.string_to_unit(p["unit"])
            catch
                throw(StepError("parameter \"unit\": unknown unit \"$(p["unit"])\""))
            end
        end
        (plate = _param(ctx, p, "plate", :loc), read = _param(ctx, p, "read", :string), wells = wells, unit = unit,
         instrument = _param(ctx, p, "instrument", :loc; default = nothing),
         unit_string = get(p, "unit", nothing))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.plate); isnothing(x.instrument) || resolve_ref(ctx, x.instrument)
        haskey(CHESSCore.read_kinds, Symbol(x.read)) || throw(StepError("unknown read kind \"$(x.read)\""))
        x
    end,
    expand = (x, ctx) -> begin
        plate = resolve_ref(ctx, x.plate)
        names = isnothing(x.wells) ? String[name(w) for w in vec(children(plate))] : x.wells
        isempty(names) && throw(StepError("\"$(_ls(x.plate))\" has no wells to read"))
        c = Children(ctx)
        for n in names
            add!(c, "plan_read"; location = _with(x.plate, n), read = x.read, unit = x.unit_string, instrument = x.instrument)
        end
        finish(c)
    end)

const KINETIC_SETUPS = ("robotic", "reader_incubation")

const KINETIC_READ_STEP = FunctionStepType("kinetic_read", 1;
    parse = (step, ctx) -> begin
        p = step.params
        setup = _param(ctx, p, "setup", :string)
        setup in KINETIC_SETUPS || throw(StepError("parameter \"setup\": must be one of $(join(KINETIC_SETUPS, ", ")), got $(repr(setup))"))
        _only!(p, "plate", "read", "interval", "count", "setup", "wells", "unit", "reader", "incubator", "environment")
        count = _param(ctx, p, "count", :int)
        count >= 1 || throw(StepError("parameter \"count\": must be at least 1"))
        interval = _param(ctx, p, "interval", :time)
        interval > 0u"s" || throw(StepError("parameter \"interval\": must be positive"))
        reader = _param(ctx, p, "reader", :loc)
        incubator = _param(ctx, p, "incubator", :loc; default = nothing)
        env = _parse_environment(ctx, p, "environment")
        if setup == "robotic"
            isnothing(incubator) && throw(StepError("a robotic kinetic read needs \"incubator\""))
            isempty(env) || throw(StepError("a robotic kinetic read takes no \"environment\"; set it on the incubator with a set_environment step"))
        else
            isnothing(incubator) || throw(StepError("a kinetic read with reader incubation takes no \"incubator\""))
        end
        (plate = _param(ctx, p, "plate", :loc), read = _param(ctx, p, "read", :string), interval = interval, count = count,
         setup = setup, wells = get(p, "wells", nothing), unit = get(p, "unit", nothing), reader = reader,
         incubator = incubator, environment = env)
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.plate); resolve_ref(ctx, x.reader); isnothing(x.incubator) || resolve_ref(ctx, x.incubator)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        if x.setup == "reader_incubation"
            _add_environment!(c, x.reader, x.environment)
            add!(c, "move"; child = x.plate, parent = x.reader)
        end
        prev = nothing
        for k in 1:x.count
            x.setup == "robotic" && add!(c, "move"; child = x.plate, parent = x.reader)
            # the hold before a point is added with the point, naming the read it follows
            holdpos = length(c.steps) + 1
            prev === nothing || add!(c, "hold"; after = prev, before = string(ctx.step.id, ".", holdpos + 1), min = x.interval)
            prev = add!(c, "read_plate"; plate = x.plate, read = x.read, wells = x.wells, unit = x.unit)
            x.setup == "robotic" && add!(c, "move"; child = x.plate, parent = x.incubator)
        end
        finish(c)
    end)

const AUTOCLAVE_STEP = FunctionStepType("autoclave", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "vessel", "autoclave", "temperature", "pressure", "time", "return_to")
        (vessel = _param(ctx, p, "vessel", :loc), autoclave = _param(ctx, p, "autoclave", :loc),
         temperature = _param(ctx, p, "temperature", :quantity), pressure = _param(ctx, p, "pressure", :quantity),
         time = _param(ctx, p, "time", :time), return_to = _param(ctx, p, "return_to", :loc; default = nothing))
    end,
    bind = (x, ctx) -> begin
        resolve_ref(ctx, x.vessel); resolve_ref(ctx, x.autoclave); isnothing(x.return_to) || resolve_ref(ctx, x.return_to)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        add!(c, "move"; child = _holder(ctx, x.vessel), parent = x.autoclave)
        add!(c, "set_environment"; location = x.autoclave, attribute = "Temperature", value = x.temperature)
        add!(c, "set_environment"; location = x.autoclave, attribute = "Pressure", value = x.pressure)
        on = add!(c, "activate"; location = x.autoclave)
        add!(c, "hold"; after = on, before = string(ctx.step.id, ".", length(c.steps) + 2), min = x.time)
        add!(c, "activate"; location = x.autoclave, active = false)
        isnothing(x.return_to) || add!(c, "move"; child = _holder(ctx, x.vessel), parent = x.return_to)
        add!(c, "observe"; location = x.vessel, facet = "sterile", value = true)
        finish(c)
    end)

function _parse_moves(ctx, p, key)
    map(1:length(_list(p, key))) do i
        it = _item(p, key, i, "child", "parent", "lock")
        (child = _param(ctx, it, "child", :loc; label = "$key[$i].child"),
         parent = _param(ctx, it, "parent", :loc; label = "$key[$i].parent"),
         lock = _param(ctx, it, "lock", :bool; label = "$key[$i].lock", default = nothing))
    end
end

const LOAD_DECK_STEP = FunctionStepType("load_deck", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "items", "instrument")
        (items = _parse_moves(ctx, p, "items"), instrument = _param(ctx, p, "instrument", :loc; default = nothing))
    end,
    bind = (x, ctx) -> begin
        for m in x.items
            resolve_ref(ctx, m.child); resolve_ref(ctx, m.parent)
        end
        isnothing(x.instrument) || resolve_ref(ctx, x.instrument)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        for m in x.items
            add!(c, "move"; child = m.child, parent = m.parent, lock = m.lock, instrument = x.instrument)
        end
        finish(c)
    end)

function _parse_pour_transfers(ctx, p, key)
    map(1:length(_list(p, key))) do i
        it = _item(p, key, i, "source", "destination", "quantity", "class", "configuration", "aseptic")
        (source = _param(ctx, it, "source", :loc; label = "$key[$i].source"),
         destination = _param(ctx, it, "destination", :loc; label = "$key[$i].destination"),
         quantity = _param(ctx, it, "quantity", :amount; label = "$key[$i].quantity"),
         class = _param(ctx, it, "class", :class; label = "$key[$i].class", default = nothing),
         configuration = _param(ctx, it, "configuration", :string; label = "$key[$i].configuration", default = nothing),
         aseptic = _param(ctx, it, "aseptic", :bool; label = "$key[$i].aseptic", default = nothing))
    end
end

function _transfer_params(t)
    d = Dict{String,Any}("source" => t.source, "destination" => t.destination, "quantity" => t.quantity)
    isnothing(t.class) || (d["class"] = t.class)
    isnothing(t.configuration) || (d["configuration"] = t.configuration)
    isnothing(t.aseptic) || (d["aseptic"] = t.aseptic)
    return d
end

# The transfers a pourcast performs, grouped under one run: a pourcast step expands to load, run and unload, and this
# is the run. The transfers are compiled one per well pair; the run is the task the technician sees.
const POURCAST_RUN_STEP = FunctionStepType("pourcast_run", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "name", "handler", "program", "transfers")
        (name = _param(ctx, p, "name", :string; default = nothing), handler = _param(ctx, p, "handler", :loc; default = nothing),
         program = _param(ctx, p, "program", :string; default = nothing), transfers = _parse_pour_transfers(ctx, p, "transfers"))
    end,
    bind = (x, ctx) -> begin
        for t in x.transfers
            resolve_ref(ctx, t.source); resolve_ref(ctx, t.destination)
        end
        isnothing(x.handler) || resolve_ref(ctx, x.handler)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        for t in x.transfers
            add!(c, "transfer"; source = t.source, destination = t.destination, quantity = t.quantity, class = t.class,
                 configuration = t.configuration, aseptic = t.aseptic, instrument = x.handler)
        end
        finish(c)
    end)

# A Pourcast enters as one step and becomes three tasks: load the handler, run its program, unload. The transfers come
# either from a registered in-memory scheduling result (`cast`, read with `pourcast_transfers`) or inline
# (`transfers`). Each `loading` item moves `child` onto `parent` (a deck position) and, with `return_to`, back again
# in the unload. An optional `slot` names where on the handler's deck the labware sits, as the slot names of a
# deck layout joined by "/", for the picture of the deck (see `render_protocol`).
const POURCAST_STEP = FunctionStepType("pourcast", 1;
    parse = (step, ctx) -> begin
        p = step.params
        _only!(p, "name", "handler", "program", "loading", "transfers", "cast")
        haskey(p, "cast") != haskey(p, "transfers") || throw(StepError("a pourcast step needs exactly one of \"cast\" and \"transfers\""))
        loading = haskey(p, "loading") ? map(1:length(_list(p, "loading"))) do i
            it = _item(p, "loading", i, "child", "parent", "return_to", "lock", "slot")
            (child = _param(ctx, it, "child", :loc; label = "loading[$i].child"),
             parent = _param(ctx, it, "parent", :loc; label = "loading[$i].parent"),
             return_to = _param(ctx, it, "return_to", :loc; label = "loading[$i].return_to", default = nothing),
             lock = _param(ctx, it, "lock", :bool; label = "loading[$i].lock", default = nothing),
             slot = _param(ctx, it, "slot", :string; label = "loading[$i].slot", default = nothing))
        end : []
        transfers = haskey(p, "transfers") ? _parse_pour_transfers(ctx, p, "transfers") : []
        (name = _param(ctx, p, "name", :string; default = nothing), handler = _param(ctx, p, "handler", :loc; default = nothing),
         program = _param(ctx, p, "program", :string; default = nothing),
         cast = _param(ctx, p, "cast", :string; default = nothing), loading = loading, transfers = transfers)
    end,
    bind = (x, ctx) -> begin
        for m in x.loading
            resolve_ref(ctx, m.child); resolve_ref(ctx, m.parent)
            isnothing(m.return_to) || resolve_ref(ctx, m.return_to)
        end
        for t in x.transfers
            resolve_ref(ctx, t.source); resolve_ref(ctx, t.destination)
        end
        isnothing(x.handler) || resolve_ref(ctx, x.handler)
        x
    end,
    expand = (x, ctx) -> begin
        c = Children(ctx)
        transfers = x.transfers
        if !isnothing(x.cast)
            transfers = [(; source = t.source, destination = t.destination, quantity = t.quantity, class = nothing, configuration = nothing,
                          aseptic = nothing) for t in pourcast_transfers(_registered_pourcast(x.cast))]
            isempty(transfers) && throw(StepError("pourcast \"$(x.cast)\" has no transfers"))
        end
        isempty(x.loading) || add!(c, "load_deck";
                                   items = [Dict{String,Any}("child" => m.child, "parent" => m.parent, "lock" => m.lock) for m in x.loading])
        add!(c, "pourcast_run"; name = x.name, handler = x.handler, program = x.program, transfers = [_transfer_params(t) for t in transfers])
        back = [m for m in x.loading if !isnothing(m.return_to)]
        isempty(back) || add!(c, "load_deck";
                              items = [Dict{String,Any}("child" => m.child, "parent" => m.return_to) for m in back])
        finish(c)
    end)
