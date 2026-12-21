# The two steps of an addition: show it, then merge exactly what was shown.

"""
    preview(library, spec)

Write `spec` into a copy of the library package at `library` and check it. Returns a named tuple with the `token`
that [`publish`](@ref) takes, the `summary` to show the person adding the entry and the `changes`. Entries already in
the library are audited by [`check`](@ref), not here. Throws [`AuthoringError`](@ref) if a required field is missing, the entry
looks like one that exists, or the library would not pass its check.

An entry that looks like an existing one is added only if `spec["not_a_duplicate"]` says why it is different.
"""
function preview(library, spec)
    changes = file_changes(spec, library)
    entries = load_copy(library, FileChange[], "index")["entries"]
    matches = duplicates(spec, changes, entries)
    isempty(matches) || present(get(spec, "not_a_duplicate", nothing)) ||
        throw(AuthoringError(vcat("this may already exist (set not_a_duplicate to the reason if it is different):", matches)))
    result = load_copy(library, changes, "check")
    result["problem"] === nothing || throw(AuthoringError(result["problem"]))
    (token = token(changes), summary = summary_text(changes), changes = changes)
end

git(library, args...) = String(strip(read(Cmd(`git $(collect(args))`; dir=library), String)))
has_upstream(library) = success(pipeline(Cmd(`git rev-parse --abbrev-ref --symbolic-full-name @\{u\}`; dir=library);
                                         stdout=devnull, stderr=devnull))

"""
    publish(library, spec, token; via="pr", branch="main")

Merge the addition that [`preview`](@ref) showed with `token` into the library's `branch`. `library` must be a clean
clone on that branch. The branch is updated first and the addition checked again. With `via = "pr"` it is merged
through a pull request made with `gh`; with `via = "push"` it is merged locally and pushed. Returns the commit.
"""
function publish(library, spec, confirmed; via="pr", branch="main")
    via in ("pr", "push") || throw(ArgumentError("via must be \"pr\" or \"push\""))
    git(library, "rev-parse", "--abbrev-ref", "HEAD") == branch ||
        throw(AuthoringError("the library clone is not on $branch"))
    isempty(git(library, "status", "--porcelain")) ||
        throw(AuthoringError("the library clone has uncommitted changes"))
    has_upstream(library) && git(library, "pull", "--ff-only", "--quiet")
    shown = preview(library, spec)
    shown.token == confirmed || throw(AuthoringError(
        "the files differ from the ones that were confirmed (the spec or the library changed); preview again"))

    name = get(spec, "name", get(spec, "reagent", nothing))
    before = git(library, "rev-parse", "HEAD")
    correction = spec["kind"] == "correction"
    topic = "$(correction ? "correct" : "add")/$(correction ? spec["entry"] : spec["kind"])-$name-$confirmed"
    message = correction ? "Correct $(spec["entry"]) $name\n\n$(spec["reason"])\n\nCorrected by $(spec["added_by"])." :
        "Add $(spec["kind"]) $name\n\nAdded by $(spec["added_by"])."
    git(library, "checkout", "--quiet", "-b", topic)
    try
        for c in shown.changes
            mkpath(dirname(joinpath(library, c.path)))
            write(joinpath(library, c.path), c.content)
            git(library, "add", c.path)
        end
        git(library, "commit", "--quiet", "-m", message)
        if via == "pr"
            git(library, "push", "--quiet", "-u", "origin", topic)
            run(Cmd(`gh pr create --fill --base $branch --head $topic`; dir=library))
            run(Cmd(`gh pr merge $topic --merge --delete-branch`; dir=library))
            git(library, "checkout", "--quiet", branch)
            git(library, "pull", "--ff-only", "--quiet")
        else
            git(library, "checkout", "--quiet", branch)
            git(library, "merge", "--quiet", "--no-ff", "-m", message, topic)
            has_upstream(library) && git(library, "push", "--quiet")
            git(library, "branch", "--quiet", "-d", topic)
        end
    catch
        # Leave the clone usable: back on its branch as it was, with the addition kept on its own branch.
        git(library, "checkout", "--quiet", "--force", branch)
        git(library, "reset", "--quiet", "--hard", before)
        @warn "the addition was not merged; it is on the branch $topic"
        rethrow()
    end
    git(library, "rev-parse", "HEAD")
end
