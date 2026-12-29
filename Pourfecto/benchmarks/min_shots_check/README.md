# min_shots Gurobi check

`run_check.jl` times `min_cost_flow`, the plan 7 probe `probe_int_shots` (integer shots at the piston limit) and `min_shots` (integer shots at the effective capacity) on the plan 7 instances `lv8`, `lv50`, `lv200` (Nimbus large vessels) and `tm1000` (Tempest, 1000 wells), each alone and cold on Gurobi, and compiles the `min_shots` schedule of the Nimbus instances to count Dispense rows. The instance generators and probes come from `../shot_count_scale` and `../shot_count_cost`, brought in unchanged by cherry-picking plan 6 (`325dc06`) and plan 7 (`b7b2ee1`). Results: `results/min_shots_gurobi.csv`.

```bash
julia --project=Pourfecto Pourfecto/benchmarks/min_shots_check/run_check.jl
```

`shots_planner` is the optimum of the integer objective; `shots_effective` recounts the solved flows `Q` at the effective capacity (979.94 uL on Nimbus).
