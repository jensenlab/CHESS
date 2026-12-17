#!/bin/bash
set -e
(cd CHESSCore && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSDatabase && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSLibrary && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSAuthoring && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSParsers && julia --project=. -e 'using Pkg; Pkg.test()')
(cd RunMaps && julia --project=. -e 'using Pkg; Pkg.test()')
(cd PlateMaps && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSRendering && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSExperiments && julia --project=. -e 'using Pkg; Pkg.test()')
(cd PourfectoLibrary && julia --project=. -e 'using Pkg; Pkg.test()')
(cd PourfectoCore && julia --project=. -e 'using Pkg; Pkg.test()')
(cd Pourfecto && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSProtocols && julia --project=. -e 'using Pkg; Pkg.test()')
(cd CHESSProcessing && julia --project=. -e 'using Pkg; Pkg.test()')
julia --project=. -e 'using Pkg; Pkg.test()'
