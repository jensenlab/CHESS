# A small lab library for the examples of the CHESSCore manual. Its data files are copies of a few entries of a
# public library, so that the examples run with CHESSCore alone. The module is built in the docs process; the
# examples load it with `using ExampleLab`.
module ExampleLab

using CHESSCore, Unitful

CHESSCore.@library_data "library"

const Temperature = add_attribute_kind!(:Temperature, u"°C")
const Humidity = add_attribute_kind!(:Humidity, u"percent")
const CO2 = add_attribute_kind!(:CO2, u"percent")
const Pressure = add_attribute_kind!(:Pressure, u"atm")
const Absorbance = add_read_kind!(:Absorbance; unit=u"OD")
const Fluorescence = add_read_kind!(:Fluorescence; unit=u"RFU")

CHESSCore.@define_chemistry "library"

function __init__()
    CHESSCore.register_lab(ExampleLab)
    CHESSCore.register_acid_base_systems!(ExampleLab)
    # Dissolved atmospheric CO2 as the default water correction of `pH`.
    CHESSCore.set_default_water_correction!(
        CHESSCore.OpenSystemSpecies(CHESSCore.acid_base_system(sodium_bicarbonate), 1.7005985e-6u"mol/L"))
end

end # module ExampleLab
