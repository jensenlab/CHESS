module CHESSReference

using CHESSCore, CHESSLibrary

# This lab's complete liquid-handler configurations, published as a worked example: the Nimbus deck layouts, the
# default run settings of every instrument configuration and placeholder plate names, one TOML file per entry.
# The heads, instruments, labware and the decks fixed by the manufacturer are in CHESSLibrary.
CHESSCore.@library_data "../library"

function __init__()
    CHESSCore.register_lab(CHESSReference)
end

end # module CHESSReference
