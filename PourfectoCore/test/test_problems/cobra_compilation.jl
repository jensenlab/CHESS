using PourfectoCore, CHESSCore, Unitful

# A Cobra pourcast over two target plates and a deep well plate holding twelve reagents and
# their water, compiled and checked for the dispense files. The targets follow a fixed pattern:
# a random mixture of the same size takes the solver minutes, while this one solves in seconds.

nr = 12
reagents = [string_to_component("R$i",Solid) for i in 1:nr]
water = string_to_component("water",Liquid)

source_deep_well = build_location(loc"DeepWP96")

for r in eachindex(reagents)
    wells(source_deep_well)[r].stock = 2u"ml" * water + 2u"g" * reagents[r]
    wells(source_deep_well)[r+nr].stock = 2u"ml" * water
end

n_plates = 2

target_plates = Labware[]

for p in 1:n_plates
    plt = build_location(loc"WP96")
    for (i,well) in enumerate(wells(plt))
        well.stock = 100u"µL" * water
        for (r,reagent) in enumerate(reagents)
            (i + r + p) % 3 == 0 && (well.stock += (i % 3 == 0 ? 15 : 5)u"mg" * reagent)
        end
    end
    push!(target_plates,plt)
end

configurations["cobra_default"].settings["cobra_path"] = "C:\\Cobra\\"

pc1 = pourfecto([source_deep_well],target_plates,[configurations["cobra_default"]])

test_pourcast_compilation("Cobra Compilation",pc1)
