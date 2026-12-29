# Starter AttributeKind registry, covering the environmental variables the incubator/thermal-cycler
# instruments already defined in locations/instruments.jl control. Wiring these onto individual
# instruments' actuatable_attributes is separate, later work.

const Temperature = add_attribute_kind!(:Temperature, u"°C") # every incubator/thermal cycler
const Humidity = add_attribute_kind!(:Humidity, u"percent") # cell-culture incubators (Incubator/BioSpa/AnaerobicChamber)
const CO2 = add_attribute_kind!(:CO2, u"percent") # cell-culture incubators, same group
const O2 = add_attribute_kind!(:O2, u"percent") # anaerobic chamber oxygen setpoint (Panopticon)
const Pressure = add_attribute_kind!(:Pressure, u"atm") # Autoclave (steam sterilization)
const LinearShaking = add_attribute_kind!(:LinearShaking, u"Hz") # BioSpa's shaking-incubation function
