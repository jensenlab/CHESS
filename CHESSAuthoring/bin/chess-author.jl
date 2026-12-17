# The command line that the skills use.
#
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl search  LIBRARY TERM...
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl preview LIBRARY SPEC.json
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl publish LIBRARY SPEC.json TOKEN [--push]
#   julia --project=CHESSAuthoring CHESSAuthoring/bin/chess-author.jl check   LIBRARY

using CHESSAuthoring, JSON

function main(args)
    length(args) >= 2 || return println("usage: chess-author.jl search|preview|publish|check LIBRARY ...")
    command, library, rest = args[1], abspath(expanduser(args[2])), args[3:end]
    if command == "search"
        foreach(e -> println(JSON.json(e)), search(library, rest))
    elseif command == "check"
        warnings = check(library)
        foreach(w -> println("warning: ", w), warnings)
        println("check passed")
    elseif command == "preview"
        p = preview(library, JSON.parsefile(rest[1]))
        print(p.summary)
        foreach(w -> println("warning: ", w), p.warnings)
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
