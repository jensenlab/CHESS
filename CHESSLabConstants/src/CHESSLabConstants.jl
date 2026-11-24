module CHESSLabConstants

using CHESSCore, Unitful, DataFrames, SQLite, DBInterface, HTTP, JSON

# Product data (materials, holding interfaces, labware, heads, instruments and configurations), one TOML file per entry.
CHESSCore.@library_data "../library"

include("./pubchem.jl")
include("./chemicals/chemical_utils.jl")
include("./pubchem_audit.jl")

include("./environments/attributes.jl")
include("./reads/reads.jl")

include("./locations/locations.jl")
include("./locations/instruments.jl")
include("./locations/occupancy_rules.jl")

include("./chemicals/ions.jl")
include("./chemicals/solids.jl")
include("./chemicals/liquids.jl")
include("./chemicals/electrolytes.jl")
include("./chemicals/pKa_data.jl")

include("./organisms/organism_utils.jl")
include("./organisms/organisms.jl")

include("./standard_stocks/thy.jl")
include("./standard_stocks/cdm.jl")
include("./standard_stocks/align_base_media.jl")

export get_mw_density, get_molecular_formula, register_reagent!, register_organism!, register_species!, fetch_pubchem_records, audit_pubchem

function __init__()
    CHESSCore.register_lab(CHESSLabConstants)
    _register_occupancy_rules!()
    _register_electrolyte_dissolutions!()
    _register_acid_base_systems!()
    _register_ion_parameters!()
end

end # module CHESSLabConstants
