# Document rendering: a protocol becomes a procedure a person can follow, in plain text or markdown. The renderer
# works from the parsed steps, so it needs no target and no database. Each step type supplies a template
# (`render_step`); a type without one gets the generic rendering.

"""
    RenderedStep(text, details=String[])

The rendering of one step: a `text` sentence and optional `details`, one line each, shown as a list under it.
The text is plain; [`render_protocol`](@ref) adds the layout of the chosen format.
"""
struct RenderedStep
    text::String
    details::Vector{String}
end
RenderedStep(text::AbstractString, details::AbstractVector = String[]) =
    RenderedStep(String(text), String[String(d) for d in details])

"""
    RenderContext

What a template receives besides the step: the `protocol`, the `format` (`:text` or `:markdown`) and the
position of each top-level step, so that a step can refer to another by number, and the `image_dir` that
[`render_image`](@ref) writes to (`nothing` when images are off), and the `layouts` of the handlers. Templates write names and
amounts with [`render_loc`](@ref), [`render_quantity`](@ref) and [`render_code`](@ref).
"""
struct RenderContext
    protocol::Protocol
    format::Symbol
    numbers::Dict{String,Int}
    image_dir::Union{Nothing,String}
    layouts::Dict{String,CHESSRendering.SlotLayout}
end
RenderContext(protocol, format, numbers, image_dir = nothing) = RenderContext(protocol, format, numbers, image_dir, Dict{String,CHESSRendering.SlotLayout}())

"""
    render_code(rc, s) -> String

`s` marked as a name or value: in backticks for markdown, unchanged for text.
"""
render_code(rc::RenderContext, s) = rc.format === :markdown ? string('`', s, '`') : string(s)

"""
    render_loc(rc, ref) -> String

A [`LocRef`](@ref) written as `plate/A1`.
"""
render_loc(rc::RenderContext, ref::LocRef) = render_code(rc, locref_string(ref))

"""
    render_quantity(rc, q) -> String

A quantity written as `0.5 mL`.
"""
render_quantity(::RenderContext, q::Unitful.AbstractQuantity) = quantity_string(q)
render_quantity(rc::RenderContext, x) = string(x)

_rlist(xs) = length(xs) <= 1 ? join(xs) : length(xs) == 2 ? string(xs[1], " and ", xs[2]) :
    string(join(xs[1:end-1], ", "), " and ", xs[end])

# A reference to another step by ID: "step 3 (inoc)" for a top-level step, the ID alone for a step that a composite produced.
function _stepref(rc::RenderContext, id::AbstractString)
    n = get(rc.numbers, id, nothing)
    return isnothing(n) ? string("step ", render_code(rc, id)) : string("step ", n, " (", render_code(rc, id), ")")
end

"""
    render_step(st::StepType, step::Step, parsed, rc::RenderContext) -> RenderedStep

The template of a step type: write the step as a sentence a technician can follow. `parsed` is the result of
`parse_step`, so quantities are quantities and locations are [`LocRef`](@ref)s; `step.params` holds the
parameters as written. A composite is rendered as written, not as the steps it expands to, since its expansion
depends on the state at compile time.

The default is the generic rendering: the type and version followed by every parameter as `name = value`
(see [`render_generic`](@ref)). A step type should define its own method, or give `render` to
[`FunctionStepType`](@ref); [`has_render_template`](@ref) tells which types do, and
`render_protocol(...; strict=true)` rejects a protocol that uses a type without one.
"""
render_step(::StepType, step::Step, parsed, rc::RenderContext) = render_generic(step, rc)

"""
    has_render_template(st::StepType) -> Bool

Whether `st` defines its own [`render_step`](@ref) rather than the generic rendering. A method is detected by
dispatch on the type, so a type that adds a `render_step` method is recognised without further declaration.
"""
has_render_template(st::StepType) = which(render_step, Tuple{typeof(st),Step,Any,RenderContext}).sig !=
                                    Tuple{typeof(render_step),StepType,Step,Any,RenderContext}

"""
    render_generic(step, rc) -> RenderedStep

The generic rendering: `type (version n): name = value, ...` with the parameters in name order and each
value as compact JSON. Used for a step type without a template, an unregistered type, or a step whose
parameters do not parse.
"""
function render_generic(step::Step, rc::RenderContext)
    head = string(step.type, " (version ", step.version, ")")
    isempty(step.params) && return RenderedStep(string(head, "."))
    ps = [string(k, " = ", render_code(rc, canonical_json(step.params[k]))) for k in sort!(collect(keys(step.params)))]
    return RenderedStep(string(head, ": ", join(ps, ", "), "."))
end

render_step(st::FunctionStepType, step::Step, parsed, rc::RenderContext) = isnothing(st.render) ? render_generic(step, rc) : st.render(step, parsed, rc)
has_render_template(st::FunctionStepType) = !isnothing(st.render)

# ---- the pass that produces the parsed form ----

# The parsed step, or the error message that rejected it.
function _parse_for_render(p::Protocol, step::Step)
    diag = Diagnostics()
    ctx = StepContext(p, nothing, diag, step, [step.id], [string(step.type, "@", step.version)], :parse)
    st = try
        get_step_type(step.type, step.version)
    catch e
        e isa ArgumentError && return (nothing, nothing, e.msg)
        rethrow()
    end
    parsed = try
        parse_step(st, step, ctx)
    catch e
        e isa InterruptException && rethrow()
        return (st, nothing, e isa StepError ? e.msg : sprint(showerror, e))
    end
    isempty(diag) || return (st, nothing, first(diag).message)
    return (st, parsed, nothing)
end

# ---- the document ----

_progress_lookup(::Nothing) = Dict{String,StepProgress}()
_progress_lookup(d::AbstractDict) = Dict{String,StepProgress}(String(k) => v for (k, v) in d)
_progress_lookup(v::AbstractVector) = Dict{String,StepProgress}(x.step_id => x for x in v)

function _progress_text(pr::StepProgress)
    pr.state === :done && return pr.total == 0 ? "done (marked)" : "done"
    pr.state === :partial && return string(pr.done, " of ", pr.total, " done")
    return "not started"
end

"""
    render_protocol(p::Protocol; format=:markdown, progress=nothing, strict=false, image_dir=nothing, layouts=Dict()) -> String

Render `p` as a procedure. `format` is `:markdown` or `:text`. The header gives the name, revision and
description, the protocols this stage follows (`after`) and the roles; the steps follow, numbered, each with its
ID and the rendering from its step type's [`render_step`](@ref).

The rendering uses only the parsed steps, so it needs no target and no database. A step whose type is not
registered or whose parameters do not parse is rendered generically and marked invalid, with the reason.

`progress` adds the state of each step: a vector or a dictionary by step ID of [`StepProgress`](@ref), as
returned by `step_progress` (which needs the database; the renderer does not). Steps with no entry show no
state. With `strict=true`, a step whose type has no template of its own throws [`StepError`](@ref).

With `image_dir` (markdown only), steps that have a picture, such as the deck layout of a `pourcast`, write it
there as an SVG file and link it by file name, so the document is meant to be saved in the same directory.
`layouts` maps a handler, as written in the step (its role name), to the `CHESSRendering.SlotLayout` of its deck.
A deck is then drawn with that layout, with each loaded labware in the slot named by its `slot`, and a loading item
without a slot, or with one the layout does not have, is an `ArgumentError`. A handler without a layout is drawn
as a bench with one box per parent location.
"""
function render_protocol(p::Protocol; format::Symbol = :markdown, progress = nothing, strict::Bool = false, image_dir = nothing, layouts::AbstractDict = Dict{String,CHESSRendering.SlotLayout}())
    format in (:markdown, :text) || throw(ArgumentError("format must be :markdown or :text, got :$format"))
    md = format === :markdown
    isnothing(image_dir) || format === :markdown || throw(ArgumentError("image_dir needs format :markdown"))
    isnothing(image_dir) || mkpath(image_dir)
    rc = RenderContext(p, format, Dict{String,Int}(s.id => i for (i, s) in enumerate(p.steps)), isnothing(image_dir) ? nothing : String(image_dir),
                       Dict{String,CHESSRendering.SlotLayout}(String(k) => v for (k, v) in layouts))
    prog = _progress_lookup(progress)
    io = IOBuffer()
    title = string(p.name, " (revision ", p.revision, ")")
    md ? println(io, "# ", title) : println(io, title, "\n", "="^length(title))
    isempty(p.description) || println(io, "\n", p.description)
    if !isempty(p.after)
        println(io)
        println(io, md ? "**After:** " : "After: ", join(p.after, ", "))
    end
    if !isempty(p.roles)
        println(io, "\n", md ? "**Roles**" : "Roles:", "\n")
        for r in p.roles
            d = isempty(r.description) ? "" : string(md ? ": " : " - ", r.description)
            println(io, md ? "- " : "  ", render_code(rc, r.name), d)
        end
    end
    println(io, "\n", md ? "## Steps" : "Steps:", "\n")
    for (i, s) in enumerate(p.steps)
        st, parsed, err = _parse_for_render(p, s)
        r = if isnothing(parsed)
            g = render_generic(s, rc)
            RenderedStep(string(g.text, " [invalid: ", err, "]"), g.details)
        else
            strict && !has_render_template(st) &&
                throw(StepError("step \"$(s.id)\": type \"$(s.type)\" version $(s.version) has no render template"))
            render_step(st, s, parsed, rc)
        end
        state = haskey(prog, s.id) ? string(" (", _progress_text(prog[s.id]), ")") : ""
        id = md ? string("**", s.id, "**") : string("[", s.id, "]")
        println(io, i, ". ", id, " ", r.text, state)
        for d in r.details
            println(io, "   - ", d)
        end
    end
    return String(take!(io))
end

# ---- templates for the version 1 step types ----

_opt(x, f) = isnothing(x) ? "" : f(x)
_aseptic(a) = a === true ? " Aseptically." : a === false ? " Not aseptically." : ""
_on(rc, ins) = isnothing(ins) ? "" : string(" on ", render_loc(rc, ins))
_cls(c) = isnothing(c) ? "" : string(" ", c)

function _render_transfer(step, a, rc)
    cls = get(a, "class", nothing)
    cfg = haskey(a, "configuration") ? string(" (", a["configuration"], ")") : ""
    RenderedStep(string("Transfer ", render_quantity(rc, a["quantity"]), _cls(cls), " from ", render_loc(rc, a["source"]), " to ",
                        render_loc(rc, a["destination"]), cfg, ".", _aseptic(get(a, "aseptic", nothing)),
                        _on(rc, get(a, "instrument", nothing))))
end

_render_discard(step, a, rc) =
    RenderedStep(string("Discard ", render_quantity(rc, a["quantity"]), _cls(get(a, "class", nothing)), " from ", render_loc(rc, a["source"]), ".",
                        _aseptic(get(a, "aseptic", nothing)), _on(rc, get(a, "instrument", nothing))))

_render_move(step, a, rc) =
    RenderedStep(string("Move ", render_loc(rc, a["child"]), " to ", render_loc(rc, a["parent"]),
                        get(a, "lock", false) === true ? " and lock it" : "", ".", _on(rc, get(a, "instrument", nothing))))

_render_set_environment(step, a, rc) =
    RenderedStep(string("Set ", step.params["attribute"], " of ", render_loc(rc, a["location"]), " to ", step.params["value"], ".",
                        _on(rc, get(a, "instrument", nothing))))

_render_activate(step, x, rc) =
    RenderedStep(string(x.active ? "Switch on " : "Switch off ", render_loc(rc, x.args["location"]), ".", _on(rc, get(x.args, "instrument", nothing))))

_render_lock(step, x, rc) =
    RenderedStep(string(x.locked ? "Lock " : "Unlock ", render_loc(rc, x.args["location"]), ".", _on(rc, get(x.args, "instrument", nothing))))

function _render_observe(step, a, rc)
    loc = render_loc(rc, a["location"])
    t = if haskey(a, "facet")
        string("Record that ", loc, a["value"] ? " is " : " is not ", a["facet"], ".")
    else
        string("Record ", render_quantity(rc, a["quantity"]), " of ", name(a["component"]), " in ", loc, ".")
    end
    RenderedStep(string(t, _on(rc, get(a, "instrument", nothing))))
end

function _render_plan_read(step, a, rc)
    u = haskey(step.params, "unit") ? string(" in ", step.params["unit"]) : ""
    RenderedStep(string("Read ", step.params["read"], u, " in ", render_loc(rc, a["location"]), ".", _on(rc, get(a, "instrument", nothing))))
end

function _render_hold(step, x, rc)
    lim = if !isnothing(x.min) && !isnothing(x.max)
        string("between ", render_quantity(rc, x.min), " and ", render_quantity(rc, x.max))
    elseif !isnothing(x.min)
        string("at least ", render_quantity(rc, x.min))
    else
        string("at most ", render_quantity(rc, x.max))
    end
    where_ = isnothing(x.before) ? string("after ", _stepref(rc, x.after)) :
             string("between ", _stepref(rc, x.after), " and ", _stepref(rc, x.before))
    RenderedStep(string("Allow ", lim, " ", where_, "."))
end

_render_manual_mark(step, x, rc) = RenderedStep(x.text)

function _render_weigh_in(step, x, rc)
    RenderedStep(string("Weigh ", render_quantity(rc, x.mass), _cls(x.class), " of ", render_loc(rc, x.source), " into ", render_loc(rc, x.destination), ".",
                        _aseptic(x.aseptic)))
end

_render_bring_to_volume(step, x, rc) =
    RenderedStep(string("Bring ", render_loc(rc, x.destination), " to ", render_quantity(rc, x.volume), " with ", render_loc(rc, x.diluent), ".", _aseptic(x.aseptic)))

function _render_make_solution(step, x, rc)
    d = String[]
    isnothing(x.initial_volume) || push!(d, string("Add ", render_quantity(rc, x.initial_volume), " of ", render_loc(rc, x.diluent), "."))
    for s in x.solutes
        push!(d, string("Weigh in ", render_quantity(rc, s.mass), " of ", render_loc(rc, s.source), "."))
    end
    push!(d, string("Bring to ", render_quantity(rc, x.volume), " with ", render_loc(rc, x.diluent), "."))
    RenderedStep(string("Make ", render_quantity(rc, x.volume), " of solution in ", render_loc(rc, x.vessel), ".", _aseptic(x.aseptic)), d)
end

_render_dilute(step, x, rc) =
    RenderedStep(string("Dilute ", render_loc(rc, x.source), " into ", render_loc(rc, x.destination), " to ", render_quantity(rc, x.concentration), " ",
                        name(x.reagent), " in ", render_quantity(rc, x.volume), " total, using ", render_loc(rc, x.diluent), " as diluent.", _aseptic(x.aseptic)))

function _render_serial_dilution(step, x, rc)
    d = ["Wells, in order: " * join((render_loc(rc, w) for w in x.destinations), ", ")]
    RenderedStep(string("Make a ", x.factor, "-fold serial dilution of ", render_loc(rc, x.source), " over ", length(x.destinations),
                        " wells, ", render_quantity(rc, x.volume), " per well, using ", render_loc(rc, x.diluent), " as diluent",
                        x.discard_last ? string("; discard ", render_quantity(rc, x.volume), " from the last well") : "", ".", _aseptic(x.aseptic)), d)
end

function _render_titrate(step, x, rc)
    d = String[]
    readtxt = isnothing(x.read) ? "" : string(x.read, isnothing(x.unit) ? "" : string(" in ", x.unit), _on(rc, x.instrument))
    isnothing(x.read) || !x.read_initial || push!(d, string("Read ", readtxt, " before the first addition."))
    for v in x.cumulative
        push!(d, string("Add titrant up to a total of ", render_quantity(rc, v), isnothing(x.read) ? "." : string(", then read ", x.read, ".")))
    end
    RenderedStep(string("Titrate ", render_loc(rc, x.vessel), " with ", render_loc(rc, x.titrant), ".", _aseptic(x.aseptic)), d)
end

_render_decant(step, x, rc) =
    RenderedStep(string("Remove the liquid from ", render_loc(rc, x.vessel),
                        x.residual > zero(x.residual) ? string(", leaving ", render_quantity(rc, x.residual)) : "",
                        isnothing(x.into) ? " and discard it" : string(" into ", render_loc(rc, x.into)), ".", _aseptic(x.aseptic)))

_render_centrifuge(step, x, rc) =
    RenderedStep(string("Centrifuge in ", render_loc(rc, x.instrument), isnothing(x.speed) ? "" : string(" at ", x.speed), " for ", render_quantity(rc, x.time), "."))

function _render_wash(step, x, rc)
    d = String[]
    x.method == "centrifuge" && push!(d, string("Each cycle: centrifuge in ", render_loc(rc, x.centrifuge), isnothing(x.speed) ? "" : string(" at ", x.speed),
                                                 " for ", render_quantity(rc, x.time), "."))
    isnothing(x.waste) || push!(d, string("Waste goes to ", render_loc(rc, x.waste), "."))
    RenderedStep(string("Wash ", render_loc(rc, x.vessel), " ", x.cycles, x.cycles == 1 ? " time" : " times", " by ", x.method, " with ",
                        render_quantity(rc, x.volume), " of ", render_loc(rc, x.medium),
                        x.residual > zero(x.residual) ? string(", leaving ", render_quantity(rc, x.residual), " after each removal") : "", ".", _aseptic(x.aseptic)), d)
end

_render_lyophilize(step, x, rc) =
    RenderedStep(string("Lyophilize ", render_loc(rc, x.vessel), isnothing(x.instrument) ? "" : string(" in ", render_loc(rc, x.instrument)),
                        isnothing(x.time) ? "" : string(" for ", render_quantity(rc, x.time)), ".", _aseptic(x.aseptic)))

_render_inoculate(step, x, rc) =
    RenderedStep(string("Inoculate ", render_loc(rc, x.destination), " with ", render_quantity(rc, x.volume), " from ", render_loc(rc, x.source), ".", _aseptic(x.aseptic)))

function _render_start_culture(step, x, rc)
    d = String[]
    isnothing(x.workspace) || push!(d, string("Take the stock to ", render_loc(rc, x.workspace), "."))
    isnothing(x.storage) || push!(d, string("Return the stock to ", render_loc(rc, x.storage), "."))
    if !isnothing(x.incubator)
        for e in x.environment
            push!(d, string("Set ", e.attribute, " of ", render_loc(rc, x.incubator), " to ", render_quantity(rc, e.value), "."))
        end
        push!(d, string("Incubate in ", render_loc(rc, x.incubator), isnothing(x.duration) ? "" : string(" for ", render_quantity(rc, x.duration)), "."))
    end
    RenderedStep(string("Start a culture in ", render_loc(rc, x.vessel), " from ", render_loc(rc, x.stock), " (", render_quantity(rc, x.volume), ").", _aseptic(x.aseptic)), d)
end

_wells_text(rc, wells) = isnothing(wells) ? "" : string(" (wells ", join(wells, ", "), ")")

_render_read_plate(step, x, rc) =
    RenderedStep(string("Read ", x.read, isnothing(x.unit_string) ? "" : string(" in ", x.unit_string), " on ", render_loc(rc, x.plate),
                        _wells_text(rc, x.wells), _on(rc, x.instrument), "."))

function _render_kinetic_read(step, x, rc)
    d = String[]
    if x.setup == "robotic"
        push!(d, string("Before each read, move the plate to ", render_loc(rc, x.reader), "; afterwards return it to ", render_loc(rc, x.incubator), "."))
    else
        push!(d, string("The plate stays in ", render_loc(rc, x.reader), "."))
        for e in x.environment
            push!(d, string("Set ", e.attribute, " of ", render_loc(rc, x.reader), " to ", render_quantity(rc, e.value), "."))
        end
    end
    wells = isnothing(x.wells) ? nothing : String[string(w) for w in x.wells]
    RenderedStep(string("Read ", x.read, isnothing(x.unit) ? "" : string(" in ", x.unit), " on ", render_loc(rc, x.plate), _wells_text(rc, wells),
                        " ", x.count, x.count == 1 ? " time" : " times", ", every ", render_quantity(rc, x.interval), ", with ", render_loc(rc, x.reader), "."), d)
end

_render_autoclave(step, x, rc) =
    RenderedStep(string("Autoclave ", render_loc(rc, x.vessel), " in ", render_loc(rc, x.autoclave), " at ", render_quantity(rc, x.temperature), " and ",
                        render_quantity(rc, x.pressure), " for ", render_quantity(rc, x.time),
                        isnothing(x.return_to) ? "" : string(", then move it to ", render_loc(rc, x.return_to)), "."))

_move_line(rc, m) = string("Move ", render_loc(rc, m.child), " to ", render_loc(rc, m.parent), isnothing(m.lock) || !m.lock ? "" : " and lock it", ".")

_render_load_deck(step, x, rc) =
    RenderedStep(string("Load the deck", _on(rc, x.instrument), ":"), [_move_line(rc, m) for m in x.items])

"""
    render_image(rc, name, alt, svg) -> Union{String,Nothing}

Write `svg` to `rc.image_dir` as `name.svg` and return the markdown image `![alt](name.svg)`. Returns `nothing`
and writes nothing when the render has no `image_dir`.
"""
function render_image(rc::RenderContext, name::AbstractString, alt::AbstractString, svg::AbstractString)
    isnothing(rc.image_dir) && return nothing
    file = string(replace(name, r"[^A-Za-z0-9_.-]+" => "-"), ".svg")
    write(joinpath(rc.image_dir, file), svg)
    return string("![", alt, "](", file, ")")
end

# The deck layout of a handler as a scene: one box per parent location, in the order of the loading list, with a
# slot for each labware loaded on it. The picture shows what goes where, not the dimensions of the deck.
function _deck_scene(title, loading)
    parents = String[]
    on = Dict{String,Vector{Tuple{String,Bool}}}()
    for m in loading
        k = locref_string(m.parent)
        haskey(on, k) || (push!(parents, k); on[k] = Tuple{String,Bool}[])
        push!(on[k], (locref_string(m.child), m.lock === true))
    end
    cw, ch = 110.0, 22.0
    sizes = [(cw + 12, length(on[k]) * (ch + 4) + 10) for k in parents]
    boxes, W, H = CHESSRendering.auto_slots(sizes; names = parents)
    slots = [CHESSRendering.Slot(b.name, b.x, b.y, b.w, b.h; pad = 0.0,
                                 inner = [CHESSRendering.Slot(string(i), 0.0, -b.h / 2 + 7 + ch / 2 + (i - 1) * (ch + 4), cw, ch; pad = 1.0)
                                          for i in eachindex(on[b.name])]) for b in boxes]
    entries = [CHESSRendering.Entry([k, string(i)], c * (locked ? " (locked)" : ""); kind = "") for k in parents for (i, (c, locked)) in enumerate(on[k])]
    return CHESSRendering.scene(CHESSRendering.SlotLayout(title, W, H + 6, slots); entries = entries, title = title)
end

# The deck of a handler drawn with its own layout: each loaded labware sits in the slot named by its `slot`.
function _layout_scene(layout, title, loading)
    entries = map(enumerate(loading)) do (i, m)
        isnothing(m.slot) && throw(ArgumentError("loading item $i ($(locref_string(m.child))) has no slot, which the layout \"$(layout.name)\" needs"))
        path = String.(split(m.slot, "/"))
        try
            CHESSRendering.find_slot(layout, path)
        catch e
            e isa KeyError || rethrow()
            throw(ArgumentError("the layout \"$(layout.name)\" has no slot \"$(m.slot)\" for $(locref_string(m.child))"))
        end
        CHESSRendering.Entry(path, locref_string(m.child) * (m.lock === true ? " (locked)" : ""))
    end
    return CHESSRendering.scene(layout; entries = entries, title = title)
end

function _deck_svg(rc, handler, title, loading)
    layout = isnothing(handler) ? nothing : get(rc.layouts, locref_string(handler), nothing)
    return CHESSRendering.to_svg(isnothing(layout) ? _deck_scene(title, loading) : _layout_scene(layout, title, loading))
end

# The transfers of a run summed by source: "water 12 mL".
function _transfer_totals(rc, transfers)
    order = String[]
    sums = Dict{String,Any}()
    for t in transfers
        k = t.source.role
        haskey(sums, k) || (push!(order, k); sums[k] = Any[])
        q = t.quantity
        i = findfirst(v -> Unitful.dimension(v) == Unitful.dimension(q), sums[k])
        isnothing(i) ? push!(sums[k], q) : (sums[k][i] += uconvert(Unitful.unit(sums[k][i]), q))
    end
    tidy(v) = round(Unitful.ustrip(v); sigdigits = 6) * Unitful.unit(v)
    return [string(render_code(rc, k), " ", join((render_quantity(rc, tidy(v)) for v in sums[k]), " and ")) for k in order]
end

function _run_lines(rc, x)
    ts = x.transfers
    srcs = unique(t.source.role for t in ts); dsts = unique(t.destination.role for t in ts)
    return String[string(length(ts), length(ts) == 1 ? " transfer" : " transfers", " from ", _rlist([render_code(rc, s) for s in srcs]), " into ",
                         _rlist([render_code(rc, d) for d in dsts]), "."),
                  string("Total taken from each source: ", _rlist(_transfer_totals(rc, ts)), ".")]
end

_render_pourcast_run(step, x, rc) =
    RenderedStep(string("Run ", isnothing(x.program) ? "the program" : string("the program ", render_code(rc, x.program)), _on(rc, x.handler), ":"), _run_lines(rc, x))

function _render_pourcast(step, x, rc)
    d = String[]
    for m in x.loading
        push!(d, string("Load: ", _move_line(rc, m)))
    end
    if isnothing(x.cast)
        lines = _run_lines(rc, x)
        push!(d, string("Run: ", lines[1]), lines[2])
    else
        push!(d, string("Run: perform the transfers of the scheduling result ", render_code(rc, x.cast), "."))
    end
    for m in x.loading
        isnothing(m.return_to) || push!(d, string("Unload: ", _move_line(rc, (child = m.child, parent = m.return_to, lock = nothing))))
    end
    if !isempty(x.loading)
        nm = string(rc.protocol.name, "-", step.id, "-deck")
        img = render_image(rc, nm, string("Deck layout", isnothing(x.handler) ? "" : string(" of ", locref_string(x.handler))), _deck_svg(rc, x.handler, string("Deck layout of ", isnothing(x.handler) ? step.id : locref_string(x.handler)), x.loading))
        isnothing(img) || push!(d, img)
    end
    nm = isnothing(x.name) ? "" : string(" ", render_code(rc, x.name))
    head = isnothing(x.program) ? "Run the pourcast" : string("Run the program ", render_code(rc, x.program), " for the pourcast")
    RenderedStep(string(head, nm, _on(rc, x.handler), ":"), d)
end

const RENDER_TEMPLATES_V1 = Dict{String,Function}(
    "transfer" => _render_transfer, "discard" => _render_discard, "move" => _render_move,
    "set_environment" => _render_set_environment, "activate" => _render_activate, "lock" => _render_lock,
    "observe" => _render_observe, "plan_read" => _render_plan_read, "hold" => _render_hold,
    "manual_mark" => _render_manual_mark, "weigh_in" => _render_weigh_in, "bring_to_volume" => _render_bring_to_volume,
    "make_solution" => _render_make_solution, "dilute_to_concentration" => _render_dilute,
    "serial_dilution" => _render_serial_dilution, "titrate" => _render_titrate, "decant" => _render_decant,
    "centrifuge" => _render_centrifuge, "wash" => _render_wash, "lyophilize" => _render_lyophilize,
    "inoculate" => _render_inoculate, "start_culture" => _render_start_culture, "read_plate" => _render_read_plate,
    "kinetic_read" => _render_kinetic_read, "autoclave" => _render_autoclave, "load_deck" => _render_load_deck,
    "pourcast" => _render_pourcast, "pourcast_run" => _render_pourcast_run,
)

# A version 1 step type with its template attached.
function _with_template(st::FunctionStepType)
    f = get(RENDER_TEMPLATES_V1, st.name, nothing)
    isnothing(f) && throw(ArgumentError("no render template for step type \"$(st.name)\""))
    return FunctionStepType(st.name, st.version, st.parse, st.bind, st.expand, st.verify, st.lower, f)
end
