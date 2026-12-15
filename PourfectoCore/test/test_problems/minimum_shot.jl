using PourfectoCore, CHESSCore, Unitful
# small, single-source/single-target problem specifically to exercise the enforce_minimum_shot=true
# MIQP branch (adds binary QI variables) with a solver that supports it (SCIP) -- kept tiny so the
# MIQP solve stays fast.
A = string_to_component("A",Solid)
water = string_to_component("water",Liquid)

source = build_location(loc"Conical15","A source")
st = Empty()
st += 1u"g" * A
st += 5u"ml" * water
deposit!(wells(source)[1],st)

target = build_location(loc"Conical15","A target")
wells(target)[1].stock = 100u"mg" * A + 500u"µL" * water

pc = pourfecto([source],[target],["single_channel_default"];optimizer=SCIP.Optimizer,enforce_minimum_shot=true)

test_pourcast_compilation("Minimum Shot MIQP",pc)
