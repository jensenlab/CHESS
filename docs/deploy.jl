# Deploys every built site to the gh-pages branch, one after another. Run docs/build_all.jl first.
#
#     julia --project=docs docs/deploy.jl

using Documenter
include("sites.jl")

for (name, _) in SITES
    # Another workflow run, such as that of a pull request, can push to gh-pages at the same time. deploydocs
    # fetches the current gh-pages on every call, so calling it again picks up the other push.
    for attempt in 1:5
        try
            deploydocs(
                root=site_root(name),
                repo="github.com/jensenlab/CHESS.git",
                dirname=site_path(name),
                devbranch="main",
                push_preview=true,
            )
            break
        catch err
            attempt == 5 && rethrow()
            @warn "deploydocs failed; retrying" name attempt exception=err
            sleep(5 * attempt + 10 * rand())
        end
    end
end
