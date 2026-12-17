# Builds every documentation site, assembles the sites in the published layout under docs/site, and checks
# every internal link.
#
#     julia --project=docs docs/build_all.jl
#
# The first pass writes the inventory of each site. The second pass resolves the references between sites, runs the
# doctests, and fails on any unresolved reference. To browse the result locally, set CHESS_DOCS_URL to the address
# of a server whose root is docs/site, for example http://localhost:8000.

include("sites.jl")
include("check_links.jl")

function make(name; strict)
    script = joinpath(site_root(name), "make.jl")
    command = `$(Base.julia_cmd()) --startup-file=no --project=$(joinpath(REPO_ROOT, "docs")) $script`
    env = ("CHESS_DOCS_STRICT" => string(strict), "CHESS_DOCS_DOCTEST" => string(strict))
    return success(pipeline(addenv(command, env...); stdout, stderr))
end

# Inventories left by an earlier build would hide a page that has since been removed.
foreach(((name, _),) -> rm(site_build(name); force=true, recursive=true), SITES)
rm(INVENTORIES; force=true, recursive=true)

for strict in (false, true)
    failed = [name for (name, _) in SITES if (@info("Building $name", strict); !make(name; strict))]
    isempty(failed) || error("These sites failed to build: $(join(failed, ", "))")
    strict && continue
    mkpath(INVENTORIES)
    foreach(((name, _),) -> cp(joinpath(site_build(name), "objects.inv"), joinpath(INVENTORIES, "$name.inv")), SITES)
end

out = joinpath(REPO_ROOT, "docs", "site")
rm(out; force=true, recursive=true)
for (name, _) in SITES
    target = joinpath(out, site_path(name), "dev")
    mkpath(dirname(target))
    cp(site_build(name), target)
end

broken = check_links(out, BASE_URL)
isempty(broken) || error("$(length(broken)) broken links:\n" * join(broken, "\n"))
rm(INVENTORIES; recursive=true)
@info "Every internal link resolves" out
