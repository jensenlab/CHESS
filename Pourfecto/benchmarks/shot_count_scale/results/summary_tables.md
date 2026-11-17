ERROR: LoadError: ArgumentError: Package CSV not found in current path.
- Run `import Pkg; Pkg.add("CSV")` to install the CSV package.
Stacktrace:
 [1] macro expansion
   @ ./loading.jl:2403 [inlined]
 [2] macro expansion
   @ ./lock.jl:376 [inlined]
 [3] __require(into::Module, mod::Symbol)
   @ Base ./loading.jl:2386
 [4] require(into::Module, mod::Symbol)
   @ Base ./loading.jl:2362
 [5] include(mod::Module, _path::String)
   @ Base ./Base.jl:306
 [6] exec_options(opts::Base.JLOptions)
   @ Base ./client.jl:317
 [7] _start()
   @ Base ./client.jl:550
in expression starting at /Users/BDavid/Documents/GitHub/CHESS/.claude/worktrees/exciting-golick-718f53/Pourfecto/benchmarks/shot_count_scale/summarise.jl:2
