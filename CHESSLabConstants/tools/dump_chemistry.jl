# Dump every species, reagent, dissolution, product and acid/base system of the loaded CHESSLabConstants into a
# line-per-fact text file. Used to check that the reagent data files reproduce the registry they replaced:
#   julia --project=CHESSLabConstants CHESSLabConstants/tools/dump_chemistry.jl OUTFILE
# Values are written with `repr`, so a changed float or unit shows as a changed line. A reagent line carries no
# hash: the hash of a reagent is a function of its type, name, molar mass and density, all printed, but `hash` of
# its type changes whenever CHESSCore is rebuilt, so only the species hashes are comparable between builds.
using CHESSCore, CHESSLabConstants, Unitful

function dump_chemistry(io::IO)
    L = CHESSLabConstants
    rows = String[]
    for n in sort!(collect(names(L;all=true)),by=string)
        startswith(string(n),'#') && continue
        isdefined(L,n) || continue
        v = getfield(L,n)
        if v isa CHESSCore.Species
            push!(rows,"species $n name=$(repr(v.name)) charge=$(v.charge) formula=$(repr(v.formula)) mw=$(repr(v.stored_molecular_weight)) cid=$(repr(v.pubchemid)) opaque_mw=$(v.formula isa CHESSCore.OpaqueFormula ? repr(v.formula.molecular_weight) : "-") hash=$(string(hash(v);base=16))")
        elseif v isa CHESSCore.Reagent
            push!(rows,"reagent $n type=$(typeof(v)) name=$(repr(v.name)) mw=$(repr(v.molecular_weight)) density=$(repr(v.density))")
            d = get(CHESSCore.dissolutions,v,nothing)
            if d === nothing
                push!(rows,"dissolution $n none")
            else
                terms = sort!(["$(repr(s.name))/$(s.charge)/$(repr(s.formula))/$(repr(s.stored_molecular_weight))/$(repr(s.pubchemid))=>$(repr(c))" for (s,c) in d.products])
                push!(rows,"dissolution $n "*join(terms," | "))
            end
            for (i,p) in enumerate(CHESSCore.reagent_products(v))
                push!(rows,"product $n $i "*join([repr(getfield(p,f)) for f in fieldnames(CHESSCore.ReagentProduct)]," | "))
            end
            sys = CHESSCore.acid_base_system(v)
            sys === nothing || push!(rows,"acidbase $n "*join(["$(repr(s.name))/$(s.charge)" for s in sys.species]," | ")*" pKa="*repr(sys.pKa))
        end
    end
    for k in sort!(collect(keys(CHESSCore.chemprops)),by=string)
        mw,d = CHESSCore.chemprops[k]
        push!(rows,"chemprops $k $(repr(mw)) $(repr(d))")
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
