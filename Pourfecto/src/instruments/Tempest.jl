abstract type Tempest <: InstrumentModel end

# Pourfecto-owned, explicit admissibility/geometry table -- deliberately decoupled from
# the product's categories (a different-purpose, externally-owned field with no
# exclusivity enforced between tags). tempest_aspirate_kinds includes :FilterBottle1L (tagged
# :Bottle in CHESSLabConstants), preserving Tempest's existing behavior (this instrument already
# treated it as aspirate-eligible). tempest_dispense_kinds is *derived* from tempest_mask_rules
# (below), so deck admissibility and Mask geometry can never drift apart.
const tempest_aspirate_kinds = Set([:Conical50,:Bottle1L,:Bottle250mL,:Bottle500mL,:FilterBottle1L])

const tempest_mask_rules = [
    MaskRule(tempest_aspirate_kinds, :aspirate, :sliding_window, (;)), # tempest can only aspirate from these labware
    MaskRule(Set([:WP96]), :dispense, :sliding_window, (;)),
    MaskRule(Set([:WP384]), :dispense, :sliding_window, (;v_spacing=2,h_spacing=2)), # 384 well plates only
]
const tempest_dispense_kinds = union((r.kinds for r in tempest_mask_rules if r.direction==:dispense)...)

## Tempest Masks

Mask(h::Head{Tempest},l::Labware) = build_mask_from_rules(h,l,tempest_mask_rules)
mask_rules(::Type{Tempest}) = tempest_mask_rules

## Compiling Functions 


function convert_design(design::DataFrame,sources::Vector{<:Labware},targets::Vector{<:Labware},slotting::SlottingDict,config::Configuration{Tempest})

    # helper function that converts the design and slotting scheme into operations for the mantis
    
    all(map(x-> x[1] in deck(config),values(slotting))) || throw(ArgumentError("All deck positions in the SlottingDict must be present on the deck"))
    S=length(sources)
    src_idx = vcat([fill(i,length(sources[i])) for i in 1:S]...)
    within_src_index = vcat([1:length(sources[i]) for i in 1:S]...) 
     T=length(targets)
    tgt_idx = vcat([fill(i,length(targets[i])) for i in 1:T]...)
    within_tgt_index = vcat([1:length(targets[i]) for i in 1:T]...) 

    source_names = String[]

    for row in 1:nrow(design)
        lw = sources[src_idx[row]]
        if can_aspirate(lw,slotting[lw][1])
            push!(source_names,"$(CHESSCore.name(lw))_$(CHESSCore.name.(vec(CHESSCore.wells(lw)))[within_src_index[row]])")
        else
            error("labware $(CHESSCore.name(lw)) cannot be used as a source in its slotted location")
        end 
    end 

    for col in 1:ncol(design)
        lw = targets[tgt_idx[col]]
        if can_dispense(lw,slotting[lw][1])
            # do nothing 
        else 
            error("labware $(CHESSCore.name(lw)) cannot be used as a target in its slotted location")
        end 
    end 

    if length(targets) > 1 
        designs = DataFrame[]
        for i in eachindex(targets)
            idxs = findall(x-> x==i ,tgt_idx)
            lw_design = design[:,idxs]
            push!(designs,lw_design)
        end 
        return designs, source_names 
    else


        return design, source_names 
    end 
end 


function write_tempest_dl(filename::String,design::DataFrame,target::Labware,source_names::Vector{String},config::Configuration{Tempest})
    n_stocks=nrow(design)
    outfile=open(filename,"w")
    platefilename=plate_name(config,target)
    print(outfile,join(["Version            :", 6],'\t'),"\r\n")
    print(outfile,join(["Plate type name    :", platefilename],'\t'),"\r\n")
    print(outfile,join(["Priority Delays    :", 0],'\t'),"\r\n")
    R,C=CHESSCore.shape(target)

    for i in 1:n_stocks 
        vols=Vector(design[i,:])
        vols=reshape(vols,R,C)
        print(outfile,join(["Reagent Name    :", source_names[i]],'\t'),"\r\n")
        print(outfile,join(["Barcode            :"],'\t'),"\r\n")
        print(outfile,join(["Priority           :", 1],'\t'),"\r\n")
        for r in 1:R
            print(outfile,join(vols[r,:],'\t'),"\r\n")
        end 
    end 
    close(outfile)
end
    
function write_instrument_files(directory::AbstractString,design::DataFrame,sources::Vector{<:Labware},targets::Vector{<:Labware},config::Configuration{Tempest},slotting::SlottingDict=slotting_greedy(vcat(sources,targets),config);kwargs...) 

    protocol_name = basename(directory)
    dispenses, source_names =convert_design(design,sources,targets,slotting,config)
    if ~isdir(directory)
        mkdir(directory)
    end


    N = 1 
    if dispenses isa Vector{DataFrame}
        N = length(dispenses) 
    end 
    if N == 1  # single dispense file 
        filename=joinpath(directory,protocol_name*".dl.txt")
        write_tempest_dl(filename,dispenses,targets[1],source_names,config)
    else  # multidispense 

        allequal(kindname.(targets)) || error("all targets must be the same plate type for a tempest multidispense protocol")

        # one dispense file per target plate, processed by the stacker in slot order
        order = sortperm([slotting[t][2] for t in targets])
        dl_names = [protocol_name*"_"*string(rank)*".dl.txt" for rank in 1:N]
        for (rank,i) in enumerate(order)
            write_tempest_dl(joinpath(directory,dl_names[rank]),dispenses[i],targets[i],source_names,config)
        end 
        mdlbasename=protocol_name*".mdl.txt"
        outpath=joinpath(directory,mdlbasename)
        open(outpath,"w") do outfile
            # The plate type is written with a second ".pd.txt", as in the files the instrument software produces. We
            # checked that all targets are the same plate type, so the first one names it.
            print(outfile,join(["LP:$(plate_name(config,targets[1])).pd.txt"],'\t'),"\r\n")
            for rank in 1:N
                print(outfile,join(["P:$rank","TP:1","DL:$(dl_names[rank])"],'\t'),"\r\n")
            end
        end
    end
    
    #delay_header=vcat(n_stocks,repeat([0,""],n_stocks))

    return nothing 
end

