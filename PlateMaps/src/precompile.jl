# Compile the planner ahead of the first call. This run keeps every block whole, so it needs no Gurobi
# license.
PrecompileTools.@compile_workload begin
    needs = RunMap()
    for i in 1:4
        RunMaps.link!(needs, Symbol("s", i), :positive, :positive)
        RunMaps.link!(needs, Symbol("s", i), :negative, :negative)
    end
    plan = plan_plates(needs, controls_then_random([:positive, :negative]); control_copies = 2)
    json_to_plan(plan_to_json(plan))
    DataFrame(plan)
end
