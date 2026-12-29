# Checkerboard optimality

`run_check.jl` schedules an 8 x 8 checkerboard of two reagents with the `min_cost_flow` and `min_active_flow` objectives on the single channel, the two eight channel and the PlateMaster configurations, and prints the solve times, the total and active flows, and three checks on the optima: the total flows agree, `min_active_flow` has no more active flows than `min_cost_flow`, and its optimum is 16 active flows.

These checks used to run in `test/test_problems/checkerboard.jl`. The test suite now runs the same instance with a 5 second solver limit and checks that the plans hit the targets and compile, because the optimum needs the full time limit.

```bash
julia --project=Pourfecto Pourfecto/benchmarks/checkerboard_optimum/run_check.jl [solver_timelimit]
```
