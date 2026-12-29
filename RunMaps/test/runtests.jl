using Test, RunMaps, DataFrames, JSON



@testset "Construction" begin
    map = RunMap()
    @test n_runs(map) == 0
    @test n_edges(map) == 0

    typed = RunMap{Int}()
    @test typed isa RunMap{Int}
    @test n_edges(typed) == 0
end

@testset "add_run!" begin
    map = RunMap()
    add_run!(map, 1)
    @test has_run(map, 1)
    @test linked_runs(map, 1) == []

    add_run!(map, 1) # idempotent
    @test n_runs(map) == 1
end

@testset "link! basic round-trip" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)

    @test linked_runs(map, 1) == ["posA"]
    @test linking_runs(map, "posA") == [1]

    # implicit node creation
    @test has_run(map, 1)
    @test has_run(map, "posA")

    @test has_link(map, 1, "posA")
    @test has_link(map, 1, "posA"; type=:positive)
    @test !has_link(map, 1, "posA"; type=:negative)
end

@testset "multiple relation types per run" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 1, "negA", :negative)
    link!(map, 1, "blankA", :blank)

    @test Set(linked_runs(map, 1)) == Set(["posA", "negA", "blankA"])
    @test linked_runs(map, 1; type=:positive) == ["posA"]
    @test Set(relation_types(map, 1)) == Set([:positive, :negative, :blank])

    # string/symbol relation_type equivalence
    map2 = RunMap()
    link!(map2, 1, "posA", "positive")
    @test linked_runs(map2, 1; type=:positive) == ["posA"]
end

@testset "roles(map) -- all relation types across the whole map" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 2, "negA", :negative)
    link!(map, 3, "dupA", :duplicate)

    @test Set(roles(map)) == Set([:positive, :negative, :duplicate])
    @test roles(RunMap()) == Symbol[]
end

@testset "multiple runs linking to the same node" begin
    map = RunMap()
    link!(map, 1, "blank", :blank)
    link!(map, 2, "blank", :blank)
    link!(map, 3, "blank", :blank)

    @test Set(linking_runs(map, "blank")) == Set([1, 2, 3])
    @test Set(roles(map, "blank")) == Set([:blank])
end

@testset "a run as another run's linked node (chain)" begin
    map = RunMap()
    link!(map, "A", "B", :control) # A's linked node is B
    link!(map, "B", "C", :control) # B (itself someone's linked node) has its own linked node, C

    @test Set(linked_runs(map, "A")) == Set(["B"])
    @test Set(linking_runs(map, "B")) == Set(["A"]) # B is linked-to by A
    @test Set(linked_runs(map, "B")) == Set(["C"])  # B also has its own linked node
    @test Set(linking_runs(map, "C")) == Set(["B"])

    @test n_runs(map) == 3       # one pool, three distinct nodes
    @test n_components(map) == 1 # A-B-C forms one connected chain
end

@testset "duplicate link! calls" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 1, "posA", :positive)
    @test n_edges(map) == 1

    link!(map, 1, "posA", :positive; metadata=Dict(:a => 1))
    link!(map, 1, "posA", :positive; metadata=Dict(:b => 2))
    @test n_edges(map) == 1
    @test edge_metadata(map, 1, "posA", :positive) == Dict(:a => 1, :b => 2)
end

@testset "unlink!" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 1, "posA", :negative)

    unlink!(map, 1, "posA", :positive)
    @test !has_link(map, 1, "posA"; type=:positive)
    @test has_link(map, 1, "posA"; type=:negative)

    unlink!(map, 1, "posA")
    @test !has_link(map, 1, "posA")
    @test has_run(map, 1) # orphan node survives
    @test has_run(map, "posA")

    # no-op on nonexistent edge
    unlink!(map, 999, "nope")
    @test n_edges(map) == 0
end

@testset "remove_run!" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 1, "negA", :negative)
    link!(map, 2, "posA", :positive)

    remove_run!(map, 1)
    @test !has_run(map, 1)
    @test linked_runs(map, 1) == []
    @test linking_runs(map, "posA") == [2]
    @test linking_runs(map, "negA") == []

    remove_run!(map, "posA")
    @test !has_run(map, "posA")
    @test linked_runs(map, 2) == []

    # no-op on never-registered node
    remove_run!(map, 999)
end

@testset "remove_run! cascades both directions" begin
    map = RunMap()
    link!(map, "A", "B", :control) # B is the linked_run of A
    link!(map, "B", "C", :control) # B is also the run of an edge to C

    remove_run!(map, "B")
    @test !has_run(map, "B")
    @test linked_runs(map, "A") == [] # edge A->B gone
    @test linking_runs(map, "C") == [] # edge B->C gone
    @test has_run(map, "A") && has_run(map, "C") # A and C themselves survive
end

@testset "metadata" begin
    map = RunMap()
    @test edge_metadata(map, 1, "posA", :positive) === nothing

    link!(map, 1, "posA", :positive)
    @test edge_metadata(map, 1, "posA", :positive) == Dict{Symbol,Any}()

    link!(map, 2, "posB", :positive; metadata=Dict(:dilution => 10))
    @test edge_metadata(map, 2, "posB", :positive) == Dict(:dilution => 10)

    set_metadata!(map, 1, "posA", :positive, Dict(:note => "ok"))
    @test edge_metadata(map, 1, "posA", :positive) == Dict(:note => "ok")

    @test_throws ArgumentError set_metadata!(map, 999, "nope", :positive, Dict())
end

@testset "empty/missing lookups" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)

    @test linked_runs(map, 999) == []
    @test linking_runs(map, "nope") == []

    unlink!(map, 1, "posA")
    @test linked_runs(map, 1) == [] # orphaned but registered
end

@testset "edges/iteration" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 2, "negA", :negative)

    e = edges(map)
    @test length(e) == n_edges(map) == 2
    @test Set((x.run, x.linked_run, x.relation_type) for x in e) ==
          Set([(1, "posA", :positive), (2, "negA", :negative)])

    @test Set(collect(map)) == Set(e)
end

@testset "DataFrame round-trip" begin
    map = RunMap()
    link!(map, 1, "posA", :positive)
    link!(map, 1, "blankA", :blank; metadata=Dict(:note => "plate1"))
    link!(map, 2, "posA", :positive)

    df = DataFrame(map)
    @test df isa DataFrame
    @test nrow(df) == n_edges(map)
    @test Set(names(df)) == Set(["run", "linked_run", "relation_type", "metadata"])

    map2 = RunMap(df)
    @test Set(edges(map)) == Set(edges(map2))

    # custom column names
    df3 = DataFrame(map)
    rename!(df3, :run => :sample)
    map3 = RunMap(df3; run_col=:sample)
    @test Set(edges(map)) == Set(edges(map3))
end

@testset "components" begin
    @testset "single connected component" begin
        map = RunMap()
        link!(map, 1, "a", :positive)
        link!(map, 2, "a", :positive)
        link!(map, 2, "b", :negative)

        @test n_components(map) == 1
        comps = components(map)
        @test length(comps) == 1
        c = comps[1]
        @test Set(edges(c)) == Set(edges(map))
        @test Set(runs(c)) == Set(runs(map))
    end

    @testset "multiple disjoint components" begin
        map = RunMap()
        link!(map, 1, "a", :positive)
        link!(map, 2, "b", :positive)

        @test n_components(map) == 2
        node_sets = Set(Set(runs(c)) for c in components(map))
        @test node_sets == Set([Set([1, "a"]), Set([2, "b"])])
        @test Set(component_sizes(map)) == Set([2, 2])
    end

    @testset "orphan nodes as singletons" begin
        map = RunMap()
        link!(map, 1, "a", :positive)
        add_run!(map, 99)
        add_run!(map, "orphanC")

        @test n_components(map) == 3
        singleton_nodes = Set{Any}()
        for c in components(map)
            n_nodes(c) == 1 && push!(singleton_nodes, only(runs(c)))
        end
        @test singleton_nodes == Set(Any[99, "orphanC"])
    end

    @testset "n_nodes/component_sizes correctness" begin
        map = RunMap()
        link!(map, 1, "a", :positive)
        link!(map, 1, "b", :negative)
        link!(map, 2, "c", :positive)

        @test n_nodes(map) == n_runs(map)
        for c in components(map)
            @test n_nodes(c) == length(runs(c))
        end
        @test Set(component_sizes(map)) == Set(n_nodes.(components(map)))
    end

    @testset "edge/role fidelity per component" begin
        map = RunMap()
        link!(map, 1, "a", :positive)
        link!(map, 1, "blank1", :blank)
        link!(map, 2, "b", :positive)

        for c in components(map)
            comp_nodes = Set(runs(c))
            expected = Set(e for e in edges(map) if e.run in comp_nodes && e.linked_run in comp_nodes)
            @test Set(edges(c)) == expected
            for r in comp_nodes
                @test Set(relation_types(c, r)) == Set(relation_types(map, r))
                @test Set(roles(c, r)) == Set(roles(map, r))
            end
        end
    end

    @testset "metadata preservation and non-aliasing" begin
        map = RunMap()
        link!(map, 1, "a", :blank; metadata=Dict(:note => "x"))

        comp = only(components(map))
        @test edge_metadata(comp, 1, "a", :blank) == Dict(:note => "x")

        set_metadata!(comp, 1, "a", :blank, Dict(:note => "changed"))
        @test edge_metadata(map, 1, "a", :blank) == Dict(:note => "x")
    end

    @testset "empty map" begin
        map = RunMap()
        @test components(map) == RunMap{Any}[]
        @test n_components(map) == 0
        @test component_sizes(map) == Int[]
    end

    @testset "map not mutated" begin
        map = RunMap()
        link!(map, 1, "a", :positive)
        link!(map, 2, "b", :negative)

        before = (n_runs(map), n_edges(map), Set(edges(map)))
        components(map)
        n_components(map)
        component_sizes(map)
        after = (n_runs(map), n_edges(map), Set(edges(map)))
        @test before == after
    end
end

@testset "JSON round-trip" begin
    map = RunMap()
    add_run!(map, 3) # orphan node
    add_run!(map, "orphanControl") # orphan node
    link!(map, 1, "posA", :positive)
    link!(map, 1, "blankA", :blank; metadata=Dict(:note => "plate1"))
    link!(map, 2, "posA", :positive)

    s = runmap_to_json(map)
    @test s isa String

    map2 = json_to_runmap(s)
    @test Set(runs(map2)) == Set(runs(map))
    @test n_edges(map2) == n_edges(map)
    @test edge_metadata(map2, 1, "blankA", :blank) == Dict(:note => "plate1")

    mktempdir() do dir
        path = joinpath(dir, "map.json")
        write_json(path, map)
        map3 = read_runmap_json(path)
        @test n_edges(map3) == n_edges(map)
        @test Set(runs(map3)) == Set(runs(map))
    end

    # (row=,copy=) composite node identifiers must round-trip as NamedTuples,
    # not raw Dicts (see RunMaps/bug_reports/runmaps_json_bug.md).
    map4 = RunMap()
    add_run!(map4, (row=1, copy=1))
    add_run!(map4, (row=1, copy=2))
    link!(map4, (row=1, copy=1), (row=1, copy=2), :duplicate)

    map4b = json_to_runmap(runmap_to_json(map4))
    @test all(r -> r isa NamedTuple, runs(map4b))
    @test linked_runs(map4b, (row=1, copy=1); type=:duplicate) == [(row=1, copy=2)]

    # the file does not record node types: symbols come back as strings unless `node_type` says otherwise
    sym = RunMap{Symbol}()
    add_run!(sym, :lonely)
    link!(sym, :s1, :pos, :positive; metadata=Dict(:note => "x"))
    plain = json_to_runmap(runmap_to_json(sym))
    @test Set(runs(plain)) == Set(["s1", "pos", "lonely"])
    typed = json_to_runmap(runmap_to_json(sym); node_type=Symbol)
    @test typed isa RunMap{Symbol}
    @test Set(runs(typed)) == Set(runs(sym))
    @test edge_metadata(typed, :s1, :pos, :positive) == Dict(:note => "x")
    ints = RunMap{Int}(); link!(ints, 1, 2, :positive)
    @test json_to_runmap(runmap_to_json(ints); node_type=Int) isa RunMap{Int}
    mktempdir() do dir
        path = joinpath(dir, "sym.json")
        write_json(path, sym)
        @test Set(runs(read_runmap_json(path; node_type=Symbol))) == Set(runs(sym))
    end
end
