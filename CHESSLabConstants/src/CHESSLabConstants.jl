module CHESSLabConstants

using CHESSCore, Unitful, DataFrames, SQLite, DBInterface, HTTP, JSON

# Product data (materials, holding interfaces, labware, heads, instruments and configurations), one TOML file per entry.
CHESSCore.@library_data "../library"

include("./pubchem.jl")
include("./chemicals/chemical_utils.jl")
include("./pubchem_audit.jl")

include("./environments/attributes.jl")
include("./reads/reads.jl")

# Species and reagents (with their dissolutions, products and acid/base systems), one TOML file per entry.
CHESSCore.@define_chemistry "../library"
include("./chemicals/lab_parameters.jl")

include("./organisms/organism_utils.jl")
include("./organisms/organisms.jl")

include("./standard_stocks/thy.jl")
include("./standard_stocks/cdm.jl")
include("./standard_stocks/align_base_media.jl")

export get_mw_density, get_molecular_formula, register_reagent!, register_organism!, register_species!, fetch_pubchem_records, audit_pubchem

function __init__()
    CHESSCore.register_lab(CHESSLabConstants)
    CHESSCore.register_acid_base_systems!(CHESSLabConstants)
    _register_water_correction!()
    _register_ion_parameters!()
end

end # module CHESSLabConstants
