# The command line that the skills use.
#
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl search  LIBRARY TERM...
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl preview LIBRARY SPEC.json
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl publish LIBRARY SPEC.json TOKEN [--push]
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl check   LIBRARY
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl collisions LIBRARY
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl catalog LIBRARY OUTPUT.html
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl create  DIRECTORY NAME [DEPENDENCY...]

using CHESSAuthoring, JSON

function main(args)
    length(args) >= 2 || return println("usage: chess-author.jl search|preview|publish|check|collisions|catalog|create LIBRARY ...")
    command, library, rest = args[1], abspath(expanduser(args[2])), args[3:end]
    if command == "search"
        foreach(e -> println(JSON.json(e)), search(library, rest))
    elseif command == "check"
        warnings = check(library)
        foreach(w -> println("warning: ", w), warnings)
        println("check passed")
    elseif command == "collisions"
        found = collisions(library)
        foreach(println, found)
        isempty(found) && println("no names or entries in common with other libraries")
    elseif command == "create"
        println("written: ", create_library(library, rest[1]; depends=isempty(rest[2:end]) ? ["CHESSLibrary"] : rest[2:end]))
    elseif command == "catalog"
        println("written: ", build_catalog(rest[1], library))
    elseif command == "preview"
        p = preview(library, JSON.parsefile(rest[1]))
        print(p.summary)
        println("token: ", p.token)
    elseif command == "publish"
        commit = publish(library, JSON.parsefile(rest[1]), rest[2]; via="--push" in rest ? "push" : "pr")
        println("merged: ", commit)
    else
        println("unknown command ", command)
        exit(1)
    end
end

try
    main(ARGS)
catch e
    e isa AuthoringError || rethrow()
    println(stderr, sprint(showerror, e))
    exit(1)
end
