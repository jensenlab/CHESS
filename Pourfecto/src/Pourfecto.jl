module Pourfecto

using Reexport

# The scheduling and compiling code, and the public liquid-handler data (heads, instruments, labware entries, decks and
# default configurations). `using Pourfecto` loads both, as `using CHESS` loads the CHESS packages.
@reexport using PourfectoCore
@reexport using PourfectoLibrary

end # module Pourfecto
