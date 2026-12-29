module PourfectoLibrary

using CHESSCore, CHESSLibrary

# Public liquid-handler data, one TOML file per entry: head and instrument products, labware entries per instrument
# model, the decks fixed by the manufacturer and this lab's default configurations, with their decks, run settings and
# placeholder plate names. PourfectoCore reads the Pourfecto kinds of entry when it loads, in whichever order the two
# packages are loaded. Labware, materials and generic instruments are in CHESSLibrary.
CHESSCore.@library_data "../library"

function __init__()
    CHESSCore.register_lab(PourfectoLibrary)
end

end # module PourfectoLibrary
