using PourfectoCore, CHESSCore, Unitful
# define four reagents for the problem 
A = string_to_component("A",Solid)
B = string_to_component("B",Solid) 
C = string_to_component("C",Solid)
D = string_to_component("D",Solid)
water = string_to_component("water",Liquid) 
# generate source and target labware
solids = [A,B,C,D]

conicals = Labware[]
for sol in solids 
    con = build_location(loc"Conical50","$(CHESSCore.name(sol))")
    st = Empty() 
    st+= 3u"g" * sol
    st += 15u"ml" * water 
    deposit!(wells(con)[1],st)
    push!(conicals,con)
end

con = build_location(loc"Conical50","water")
st = 15u"ml" * water 
deposit!(wells(con)[1],st) 
push!(conicals,con)

target_plates = Labware[]

for _ in 1:3


target_plate = build_location(loc"WP96")

# fill target plate in a checkerboard pattern 
for row in 1:8 
    for col in 1:12
        wells(target_plate)[row,col].stock = row *u"mg" * A + (9-row) * u"mg" * B  + col * u"mg" * C  + (13-col) *u"mg" *D + 200u"µl" * water  
    end 
end 

push!(target_plates,target_plate) 
end 

# the tests exercise scheduling and compiling, not the quality of the schedule, so a short solver time limit is enough
pc1 = pourfecto(conicals,[target_plates[1]],["tempest_default"];solver_timelimit=5) # single dispense file 
 
pc2 = pourfecto(conicals, target_plates, ["tempest_default"];solver_timelimit=5) 

test_pourcast_compilation("Tempest Single Dispense",pc1)
test_pourcast_compilation("Tempest Multi Dispense",pc2)