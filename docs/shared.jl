# The settings that every site's make.jl uses. All sites build in the `docs` environment:
#
#     julia --project=docs <Package>/docs/make.jl
#
# A reference to another site is resolved from the inventory (objects.inv) of that site's local build. A site built
# before the others have been built leaves those references unresolved and prints a warning for each. The script
# docs/build_all.jl builds every site twice and fails on any unresolved reference.

# Unitful prints superscript exponents (mL⁻¹) by default only on macOS. Doctests record the superscript
# form, so turn it on for every platform.
ENV["UNITFUL_FANCY_EXPONENTS"] = "true"

using Documenter
using DocumenterInterLinks

include("sites.jl")

function build_site(name; pages, modules=Module[], html=(;), kwargs...)
    inventories = Pair[]
    for (other, _) in SITES
        inventory = site_inventory(other)
        other != name && isfile(inventory) && push!(inventories, other => (site_url(other), inventory))
    end
    strict = get(ENV, "CHESS_DOCS_STRICT", "false") == "true"
    footer = name == "CHESS" ? "Powered by [Documenter.jl](https://documenter.juliadocs.org)." :
             "Part of [CHESS]($(site_url("CHESS"))). Powered by [Documenter.jl](https://documenter.juliadocs.org)."
    makedocs(;
        root=site_root(name),
        sitename="$name.jl",
        modules,
        pages,
        repo=Documenter.Remotes.GitHub("jensenlab", "CHESS"),
        plugins=[InterLinks(inventories...), ExternalFallbacks(automatic=true)],
        format=Documenter.HTML(; inventory_version="dev", footer, html...),
        warnonly=strict ? false : [:cross_references, :external_cross_references],
        doctest=get(ENV, "CHESS_DOCS_DOCTEST", "true") == "true",
        kwargs...)
end
