# Checkerboard optimality check: the schedules of the `min_cost_flow` and `min_active_flow` objectives on an 8 x 8
# checkerboard of two reagents, on all four liquid handling configurations.
#
# Expected at the default solver time limit: both schedules hit every target (rtol 1e-3), the two total flows agree
# (rtol 1e-3), `min_active_flow` uses no more active flows than `min_cost_flow`, and its optimum is 16 active flows.
# The test suite runs the same instance with a short time limit and checks only that the plans hit the targets and
# compile.
#
# Usage (from the CHESS repo root):
#   julia --project=Pourfecto Pourfecto/benchmarks/checkerboard_optimum/run_check.jl [solver_timelimit]

using Pourfecto, CHESSCore, Unitful
import Pourfecto: flows, planned_stocks, target_stocks

timelimit = isempty(ARGS) ? 30 : parse(Float64, ARGS[1])

A = string_to_component("A", Solid)
B = string_to_component("B", Solid)
water = string_to_component("water", Liquid)
A_reservoir = build_location(loc"DeepReservoir")
B_reservoir = build_location(loc"DeepReservoir")
target_plate = build_location(loc"WP96")

A_stock = 100u"g" * A + 100u"mL" * water
B_stock = 100u"g" * B + 100u"mL" * water
wells(A_reservoir)[1].stock = A_stock
wells(B_reservoir)[1].stock = B_stock

drug_vol = 80
for row in 1:8, col in 1:8
    wells(target_plate)[row, col].stock = (drug_vol - 10 * (row - 1))u"µL" * A_stock + (drug_vol - 10 * (col - 1))u"µL" * B_stock
end

configs = ["single_channel", "eight_channel_vertical", "eight_channel_horizontal", "plate_master"]
t1 = @elapsed pc1 = pourfecto([A_reservoir, B_reservoir], [target_plate], configs; solver_timelimit=timelimit)
t2 = @elapsed pc2 = pourfecto([A_reservoir, B_reservoir], [target_plate], configs; objective="min_active_flow", solver_timelimit=timelimit)

hits(pc) = all(isapprox(planned_stocks(pc)[i], target_stocks(pc)[i]; rtol=1e-3) for i in eachindex(planned_stocks(pc)))
active(pc) = sum(flows(pc) .> 1e-4)

println("objective        seconds  total flow  active flows  hits targets")
println("min_cost_flow    ", round(t1, digits=1), "     ", sum(flows(pc1)), "  ", active(pc1), "  ", hits(pc1))
println("min_active_flow  ", round(t2, digits=1), "     ", sum(flows(pc2)), "  ", active(pc2), "  ", hits(pc2))
println("total flows agree:                ", isapprox(sum(flows(pc1)), sum(flows(pc2)); rtol=1e-3))
println("min_active_flow has no more:      ", active(pc2) <= active(pc1))
println("min_active_flow optimum is 16:    ", active(pc2) == 16)
