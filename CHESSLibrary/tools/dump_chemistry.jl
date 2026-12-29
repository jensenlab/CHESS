# Dump every species, reagent, dissolution, product and acid/base system of the loaded CHESSLibrary into a
# line-per-fact text file. Used to check that the reagent data files reproduce the registry they replaced:
#   julia --project=CHESSLibrary CHESSLibrary/tools/dump_chemistry.jl OUTFILE
# Values are written with `repr`, so a changed float or unit shows as a changed line. The dump holds no `hash`
# values, because Julia's `hash` differs between versions and platforms, and units are written with Unitful's
# fancy exponents on every platform, because Unitful turns them off on Linux unless the variable below is set.
# Floats are rounded to 12 significant digits: a molar mass is a sum over the species of a dissolution, the order
# of that sum depends on the platform, and the last digit of the result differs with it.
using CHESSCore, CHESSLibrary, Unitful
ENV["UNITFUL_FANCY_EXPONENTS"] = "true"

_r(x::Unitful.AbstractQuantity) = round(ustrip(x);sigdigits=12) * Unitful.unit(x)
_r(x::AbstractFloat) = round(x;sigdigits=12)
_r(x) = x

# a formula written with its elements in alphabetical order, whatever order the Dict keeps them in
_formula(f::AbstractDict) = "Dict("*join(["$(repr(k)) => $(repr(c))" for (k,c) in sort!(collect(f);by=first)],", ")*")"
_formula(f) = repr(f)

function dump_chemistry(io::IO)
    L = CHESSLibrary
    rows = String[]
    for n in sort!(collect(names(L;all=true)),by=string)
        startswith(string(n),'#') && continue
        isdefined(L,n) || continue
        v = getfield(L,n)
        if v isa CHESSCore.Species
            push!(rows,"species $n name=$(repr(v.name)) charge=$(v.charge) formula=$(_formula(v.formula)) mw=$(repr(_r(v.stored_molecular_weight))) cid=$(repr(v.pubchemid)) opaque_mw=$(v.formula isa CHESSCore.OpaqueFormula ? repr(_r(v.formula.molecular_weight)) : "-")")
        elseif v isa CHESSCore.Reagent
            push!(rows,"reagent $n type=$(typeof(v)) name=$(repr(v.name)) mw=$(repr(_r(v.molecular_weight))) density=$(repr(_r(v.density)))")
            d = get(CHESSCore.dissolutions,v,nothing)
            if d === nothing
                push!(rows,"dissolution $n none")
            else
                terms = sort!(["$(repr(s.name))/$(s.charge)/$(_formula(s.formula))/$(repr(_r(s.stored_molecular_weight)))/$(repr(s.pubchemid))=>$(repr(_r(c)))" for (s,c) in d.products])
                push!(rows,"dissolution $n "*join(terms," | "))
            end
            for (i,p) in enumerate(CHESSCore.reagent_products(v))
                push!(rows,"product $n $i "*join([repr(_r(getfield(p,f))) for f in fieldnames(CHESSCore.ReagentProduct)]," | "))
            end
            sys = CHESSCore.acid_base_system(v)
            sys === nothing || push!(rows,"acidbase $n "*join(["$(repr(s.name))/$(s.charge)" for s in sys.species]," | ")*" pKa="*repr(sys.pKa))
        end
    end
    for k in sort!(collect(keys(CHESSCore.chemprops)),by=string)
        mw,d = CHESSCore.chemprops[k]
        push!(rows,"chemprops $k $(repr(_r(mw))) $(repr(_r(d)))")
    end
    wc = CHESSCore.default_water_correction[]
    push!(rows,"water_correction "*repr(wc === nothing ? nothing : (wc.system.species,wc.system.pKa,wc.free_concentration)))
    foreach(r->println(io,r),rows)
    length(rows)
end

if abspath(PROGRAM_FILE) == @__FILE__
    open(ARGS[1],"w") do io
        n = dump_chemistry(io)
        println("wrote $n lines to $(ARGS[1])")
    end
end
