# Convert the `@species`, `@reagent` and `@reagent_product` definitions, the `set_dissolution!` calls and the
# `set_acid_base_system!` calls of CHESSLabConstants' former chemistry source files into TOML data files, one per
# species and one per reagent (see CHESSCore.SpeciesEntry and CHESSCore.ReagentEntry).
#
#   julia --project=CHESSLabConstants CHESSLabConstants/tools/convert_chemistry_to_toml.jl SOURCE_DIR LIBRARY_DIR
#
# SOURCE_DIR holds ions.jl, solids.jl, liquids.jl, electrolytes.jl and pKa_data.jl as they were in
# CHESSLabConstants/src/chemicals before the data files replaced them (git revision 9342262). LIBRARY_DIR is the
# library root; the files go to its species/ and reagents/ sub-directories. Comments next to a definition are kept as
# comments at the top of its file; comments in front of a `set_acid_base_system!` call go with that reagent.
# The script reads definitions as expressions and evaluates only numbers and quantities, so every value is
# carried over exactly; test/chemistry_baseline.txt records the check that the result matches the former registry.

using Unitful
import CHESSCore

# --- TOML text ----------------------------------------------------------------------------------------------------

function tstr(s::AbstractString)
    io = IOBuffer()
    print(io,'"')
    for c in s
        if c == '"'; print(io,"\\\"")
        elseif c == '\\'; print(io,"\\\\")
        elseif c == '\n'; print(io,"\\n")
        elseif c == '\t'; print(io,"\\t")
        elseif c == '\r'; print(io,"\\r")
        elseif c < ' ' || c == '\x7f'; print(io,"\\u",string(UInt16(c);base=16,pad=4))
        else print(io,c)
        end
    end
    print(io,'"')
    String(take!(io))
end

tnum(x::Integer) = string(x)
tnum(x::AbstractFloat) = isinteger(x) && abs(x) < 1e15 ? string(Int(x)) : repr(x)

# --- source reading -----------------------------------------------------------------------------------------------

struct Statement
    expr
    line::Int
end

function statements(text::String,filename::String)
    top = Meta.parseall(text;filename)
    out = Statement[]
    line = 0
    for a in top.args
        if a isa LineNumberNode
            line = a.line
        else
            push!(out,Statement(a,line))
        end
    end
    out
end

# The comment that starts after the code on a line, or "".
function trailing_comment(line::AbstractString)
    in_string = false
    escaped = false
    for (i,c) in pairs(line)
        if in_string
            escaped ? (escaped = false) : c == '\\' ? (escaped = true) : c == '"' && (in_string = false)
        elseif c == '"'
            in_string = true
        elseif c == '#'
            return strip(line[nextind(line,i):end])
        end
    end
    ""
end

is_comment(line) = startswith(strip(line),"#")
comment_text(line) = strip(lstrip(strip(line),'#'))

# Comment lines directly above line `n` (1-based), skipping none; a blank line ends the block.
function comments_above(lines,n)
    out = String[]
    i = n-1
    while i >= 1 && is_comment(lines[i]) && !startswith(strip(lines[i]),"# ^")
        pushfirst!(out,comment_text(lines[i]))
        i -= 1
    end
    out
end

# `# ^` comment lines directly below line `n`.
function notes_below(lines,n)
    out = String[]
    i = n+1
    while i <= length(lines) && is_comment(lines[i])
        startswith(strip(lines[i]),"# ^") || break
        push!(out,strip(replace(strip(lines[i]),r"^#\s*\^\s*"=>"")))
        i += 1
    end
    out
end

# --- expressions --------------------------------------------------------------------------------------------------

function quantity_text(ex)
    ex === :missing && return nothing
    if ex isa Expr && ex.head === :call && ex.args[1] === :* && ex.args[2] isa Number && ex.args[3] isa Expr && ex.args[3].head === :macrocall && ex.args[3].args[1] === Symbol("@u_str")
        return "$(tnum(float(ex.args[2]))) $(ex.args[3].args[3])"
    end
    q = Core.eval(Main,ex)
    q isa Unitful.AbstractQuantity || error("expected a quantity, got $ex")
    return "$(repr(Float64(ustrip(u"g/mol",q)))) g/mol"
end

label_of(s::Symbol) = String(s)
function label_of(ex)
    ex isa Expr && ex.head === :. && ex.args[1] === :CHESSCore && return String(ex.args[2].value)
    error("expected a species, got $ex")
end

# `a + 2*b + c` as ordered (label, coefficient) pairs
function terms_of(ex)
    if ex isa Expr && ex.head === :call && ex.args[1] === :+
        out = Tuple{String,Float64}[]
        for a in ex.args[2:end]
            a isa Expr && a.head === :call && a.args[1] === :+ && error("nested sum in $ex")
            append!(out,terms_of(a))
        end
        return out
    elseif ex isa Expr && ex.head === :call && ex.args[1] === :*
        a,b = ex.args[2],ex.args[3]
        a isa Number && return [(label_of(b),Float64(a))]
        b isa Number && return [(label_of(a),Float64(b))]
        error("cannot read the term $ex")
    else
        return [(label_of(ex),1.0)]
    end
end

# --- definitions --------------------------------------------------------------------------------------------------

mutable struct Species
    label::String
    display_name::String
    charge::Int
    formula::Union{Nothing,String}
    molar_mass::Union{Nothing,String}
    opaque::Bool
    pubchemid::Union{Nothing,Int}
    comments::Vector{String}
end

mutable struct Reagent
    label::String
    display_name::String
    phase::String
    density::Union{Nothing,String}
    kind::Symbol
    formula::Union{Nothing,String}
    molar_mass::Union{Nothing,String}
    pubchemid::Union{Nothing,Int}
    terms::Vector{Tuple{String,Float64}}
    store_molar_mass::Bool
    products::Vector{Vector{Pair{String,String}}}
    acid_base::Union{Nothing,Tuple{Vector{String},Vector{Float64}}}
    comments::Vector{String}
    acid_base_comments::Vector{String}
end

as_pubchemid(ex) = ex === :missing ? nothing : ex isa Integer ? Int(ex) : error("bad PubChem ID $ex")

function read_species(st::Statement,lines)
    a = st.expr.args[3:end] # macrocall: name, line number, then arguments
    label,name,charge,chemistry = label_of(a[1]),a[2],a[3],a[4]
    cid = length(a) >= 5 ? as_pubchemid(a[5]) : nothing
    formula = molar_mass = nothing
    opaque = false
    if chemistry isa String
        formula = chemistry
    elseif chemistry === :opaque
        opaque = true
    elseif chemistry isa Expr && chemistry.head === :call && chemistry.args[1] === :opaque
        opaque = true
        molar_mass = quantity_text(chemistry.args[2])
    else
        molar_mass = quantity_text(chemistry)
    end
    comments = vcat(comments_above(lines,st.line),filter(!isempty,[trailing_comment(lines[st.line])]),notes_below(lines,st.line))
    Species(label,name,charge,formula,molar_mass,opaque,cid,comments)
end

function read_reagent(st::Statement,lines)
    a = st.expr.args[3:end]
    label,name,type,chemistry,density,cid = label_of(a[1]),a[2],a[3],a[4],a[5],as_pubchemid(a[6])
    r = Reagent(label,name,lowercase(String(type)),quantity_text(density),:unknown,nothing,nothing,cid,[],true,[],nothing,
        vcat(comments_above(lines,st.line),filter(!isempty,[trailing_comment(lines[st.line])]),notes_below(lines,st.line)),String[])
    if chemistry isa String
        r.kind = :formula; r.formula = chemistry
    elseif chemistry === :missing
        r.kind = :unknown
    elseif chemistry === :opaque
        r.kind = :opaque
    elseif chemistry isa Expr && chemistry.head === :call && chemistry.args[1] === :opaque
        r.kind = :opaque; r.molar_mass = quantity_text(chemistry.args[2])
    elseif chemistry isa Expr && chemistry.head === :call && chemistry.args[1] in (:+,:*) && !(chemistry.args[2] isa Number && chemistry.args[3] isa Expr && chemistry.args[3].head === :macrocall)
        r.kind = :species; r.terms = terms_of(chemistry)
        cid === nothing || error("$label has a dissolution and a PubChem ID")
    else
        r.kind = :molar_mass; r.molar_mass = quantity_text(chemistry)
    end
    r
end

function read_product(st::Statement)
    a = st.expr.args[3:end]
    label = label_of(a[1])
    fields = Pair{String,String}["supplier"=>a[2]]
    for o in a[3:end]
        o isa Expr && o.head === :(=) || error("bad product option $o")
        push!(fields,String(o.args[1])=>o.args[2])
    end
    label,fields
end

function read_chemistry_file!(file,species,reagents)
    text = read(file,String)
    lines = split(text,'\n')
    last_reagent = Ref{Union{Nothing,Reagent}}(nothing)
    for st in statements(text,file)
        ex = st.expr
        ex isa Expr && ex.head === :macrocall || continue
        name = ex.args[1]
        if name === Symbol("@species")
            s = read_species(st,lines)
            haskey(species,s.label) && error("species $(s.label) defined twice")
            species[s.label] = s
        elseif name === Symbol("@reagent")
            r = read_reagent(st,lines)
            haskey(reagents,r.label) && error("reagent $(r.label) defined twice")
            reagents[r.label] = r
        elseif name === Symbol("@reagent_product")
            label,fields = read_product(st)
            push!(reagents[label].products,fields)
            append!(reagents[label].comments,notes_below(lines,st.line))
        end
    end
end

function read_dissolutions!(file,reagents)
    for st in statements(read(file,String),file)
        ex = st.expr
        ex isa Expr && ex.head === :function || continue
        for s in ex.args[2].args
            s isa Expr && s.head === :call && s.args[1] === :set_dissolution! || continue
            r = reagents[label_of(s.args[2])]
            r.kind in (:unknown,:molar_mass) && r.pubchemid === nothing || error("$(r.label) already has chemistry")
            # the stored molar mass stays as it was: the given one, or none
            r.store_molar_mass = r.kind === :molar_mass
            r.kind = :species
            r.terms = terms_of(s.args[3])
        end
    end
end

# The statements of `_register_acid_base_systems!`, with the comment block above each.
function read_acid_base!(file,reagents)
    text = read(file,String)
    lines = split(text,'\n')
    env = Dict{Symbol,Any}()
    pending = String[]
    for st in statements(text,file)
        ex = st.expr
        ex isa Expr && ex.head === :function && ex.args[1].args[1] === :_register_acid_base_systems! || continue
        body = ex.args[2].args
        line = st.line
        for s in body
            if s isa LineNumberNode
                line = s.line
                append!(pending,comments_above(lines,line))
                continue
            end
            if s isa Expr && s.head === :(=) && s.args[1] isa Symbol
                env[s.args[1]] = interpret(s.args[2],env,nothing)
            elseif s isa Expr && s.head === :call && s.args[1] === :set_acid_base_system!
                r = reagents[label_of(s.args[2])]
                species,pka = interpret(s.args[3],env,r.label)
                species = map(species) do sp
                    sp isa String && startswith(sp,"@identity:") || return sp
                    owner = reagents[sp[length("@identity:")+1:end]]
                    # a system shared with another reagent names that reagent's identity
                    owner === r ? "@identity" : "@identity:" * owner.label
                end
                r.acid_base = (species,pka)
                append!(r.acid_base_comments,pending)
                empty!(pending)
            elseif s isa Expr && s.head === :function || s isa Expr && s.head === :(=) && s.args[1] isa Expr && s.args[1].head === :call
                # the local `_identity` helper
            elseif s isa Expr && s.head === :call && s.args[1] isa Expr && s.args[1].head === :. && s.args[1].args[2].value === :set_default_water_correction!
                # a lab setting, kept in code
            elseif s isa Expr && s.head === :return
            else
                error("unexpected statement in _register_acid_base_systems!: $s")
            end
        end
    end
end

function interpret(ex,env,reagent)
    if ex isa Symbol
        return haskey(env,ex) ? env[ex] : label_of(ex)
    elseif ex isa Expr && ex.head === :call && ex.args[1] === :AcidBaseSystem
        species = interpret(ex.args[2],env,reagent)
        pka = interpret(ex.args[3],env,reagent)
        return (species,pka)
    elseif ex isa Expr && ex.head === :vect
        return [interpret(a,env,reagent) for a in ex.args]
    elseif ex isa Expr && ex.head === :call && ex.args[1] === :_identity
        # in a named system the identity is checked when the system is attached to its reagent
        reagent === nothing && return "@identity:" * label_of(ex.args[2])
        label_of(ex.args[2]) == reagent || error("_identity($(ex.args[2])) used for $reagent")
        return "@identity"
    elseif ex isa Number
        return Float64(ex)
    elseif ex isa Expr && ex.head === :.
        return label_of(ex)
    else
        error("cannot read $ex")
    end
end

# --- writing ------------------------------------------------------------------------------------------------------

function write_comments(io,comments)
    for c in comments
        isempty(c) ? println(io,"#") : println(io,"# ",c)
    end
    isempty(comments) || println(io)
end

function write_species(dir,s::Species)
    open(joinpath(dir,s.label*".toml"),"w") do io
        write_comments(io,s.comments)
        println(io,"display_name = ",tstr(s.display_name))
        println(io,"charge = ",s.charge)
        s.formula === nothing || println(io,"formula = ",tstr(s.formula))
        s.molar_mass === nothing || println(io,"molar_mass = ",tstr(s.molar_mass))
        s.opaque && println(io,"opaque = true")
        s.pubchemid === nothing || println(io,"pubchemid = ",s.pubchemid)
    end
end

function write_reagent(dir,r::Reagent)
    open(joinpath(dir,r.label*".toml"),"w") do io
        write_comments(io,r.comments)
        println(io,"display_name = ",tstr(r.display_name))
        println(io,"phase = ",tstr(r.phase))
        r.density === nothing || println(io,"density = ",tstr(r.density))
        if r.kind !== :unknown || r.pubchemid !== nothing
            println(io)
            println(io,"[composition]")
            r.kind === :formula && println(io,"formula = ",tstr(r.formula))
            r.kind === :opaque && println(io,"opaque = true")
            r.molar_mass === nothing || println(io,"molar_mass = ",tstr(r.molar_mass))
            r.pubchemid === nothing || println(io,"pubchemid = ",r.pubchemid)
            if r.kind === :species
                println(io,"species = [")
                for (label,coefficient) in r.terms
                    println(io,"  { name = ",tstr(label),", coefficient = ",tnum(coefficient)," },")
                end
                println(io,"]")
                r.store_molar_mass || r.molar_mass !== nothing || println(io,"store_molar_mass = false")
            end
        end
        for p in r.products
            println(io)
            println(io,"[[product]]")
            for (k,v) in p
                println(io,k," = ",tstr(v))
            end
        end
        if r.acid_base !== nothing
            println(io)
            write_comments(io,r.acid_base_comments)
            println(io,"[acid_base]")
            species,pka = r.acid_base
            println(io,"species = [",join(tstr.(species),", "),"]")
            println(io,"pka = [",join(tnum.(pka),", "),"]")
        end
    end
end

function convert_chemistry(source_dir,library_dir)
    species = Dict{String,Species}()
    reagents = Dict{String,Reagent}()
    for f in ("ions.jl","solids.jl","liquids.jl","pKa_data.jl")
        read_chemistry_file!(joinpath(source_dir,f),species,reagents)
    end
    read_dissolutions!(joinpath(source_dir,"electrolytes.jl"),reagents)
    read_acid_base!(joinpath(source_dir,"pKa_data.jl"),reagents)
    sdir = mkpath(joinpath(library_dir,"species"))
    rdir = mkpath(joinpath(library_dir,"reagents"))
    foreach(s -> write_species(sdir,s),values(species))
    foreach(r -> write_reagent(rdir,r),values(reagents))
    println("wrote $(length(species)) species and $(length(reagents)) reagents to $library_dir")
end

if abspath(PROGRAM_FILE) == @__FILE__
    length(ARGS) == 2 || error("usage: convert_chemistry_to_toml.jl SOURCE_DIR LIBRARY_DIR")
    convert_chemistry(ARGS[1],ARGS[2])
end
