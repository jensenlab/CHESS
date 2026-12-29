# The list of documentation sites, shared by the build, check and deploy scripts.

const REPO_ROOT = dirname(@__DIR__)

# Where the sites are published. Links from one site to another start with this address. Setting CHESS_DOCS_URL
# builds sites whose links point somewhere else, such as a local server.
const BASE_URL = rstrip(get(ENV, "CHESS_DOCS_URL", "https://jensenlab.github.io/CHESS"), '/') * "/"

# Name => (docs folder, path under BASE_URL). The order decides which site an ambiguous `@ref` resolves to.
const SITES = [
    "CHESS" => ("docs", ""),
    "CHESSCore" => ("CHESSCore/docs", "chesscore"),
    "CHESSDatabase" => ("CHESSDatabase/docs", "chessdatabase"),
    "CHESSLibrary" => ("CHESSLibrary/docs", "chesslibrary"),
    "CHESSAuthoring" => ("CHESSAuthoring/docs", "chessauthoring"),
    "CHESSParsers" => ("CHESSParsers/docs", "chessparsers"),
    "CHESSExperiments" => ("CHESSExperiments/docs", "chessexperiments"),
    "CHESSProcessing" => ("CHESSProcessing/docs", "chessprocessing"),
    "CHESSProtocols" => ("CHESSProtocols/docs", "chessprotocols"),
    "RunMaps" => ("RunMaps/docs", "runmaps"),
    "PlateMaps" => ("PlateMaps/docs", "platemaps"),
    "CHESSRendering" => ("CHESSRendering/docs", "chessrendering"),
    "Pourfecto" => ("Pourfecto/docs", "pourfecto"),
]

site_root(name) = joinpath(REPO_ROOT, Dict(SITES)[name][1])
site_build(name) = joinpath(site_root(name), "build")
site_path(name) = Dict(SITES)[name][2]
# build_all.jl keeps the inventories of its first pass here, so that a site that fails in the second pass, which
# empties its build folder, does not break the references of the sites after it.
const INVENTORIES = joinpath(REPO_ROOT, "docs", "inventories")
function site_inventory(name)
    kept = joinpath(INVENTORIES, "$name.inv")
    return isfile(kept) ? kept : joinpath(site_build(name), "objects.inv")
end

site_url(name) = BASE_URL * (isempty(site_path(name)) ? "" : site_path(name) * "/") * "dev/"
