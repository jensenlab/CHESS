using PourfectoCore, Test

@testset "Batching: ordering and limits" begin
    D = PourfectoCore.DispenseItem
    item(i,r,c,v=10) = D(i,CartesianIndex(r,c),v)

    @testset "cluster_batches max_items" begin
        items = [item(i,1,i,10) for i in 1:7]
        batches = PourfectoCore.cluster_batches(items,1000;max_items=3) # volume would allow all of them
        @test sort(length.(batches)) == [1,3,3]
        @test sum(length.(batches)) == 7
        @test length(PourfectoCore.cluster_batches(items,1000)) == 1 # without the cap they share one batch
    end

    @testset "order_exact finds the shortest tour" begin
        # four wells on a line, given out of order: the tour that starts anywhere and walks the line is 3 long
        batch = [item(1,1,1),item(2,1,4),item(3,1,2),item(4,1,3)]
        best = PourfectoCore.order_exact(batch)
        travel(t) = sum(PourfectoCore.grid_distance(t[i].position,t[i+1].position) for i in 1:length(t)-1)
        @test travel(best) == 3.0
        @test travel(PourfectoCore.order_greedy(batch)) >= travel(best)
        @test sort([i.col for i in best]) == [1,2,3,4]
        @test PourfectoCore.order_exact(batch[1:1]) == batch[1:1]
        @test isempty(PourfectoCore.order_exact(D[]))
    end

    @testset "order_exact falls back to the greedy order above its cap" begin
        n = PourfectoCore._order_exact_max_items + 1
        big = [item(i,1,i) for i in 1:n]
        result = @test_logs (:warn,r"exceeds the exact-ordering cap") PourfectoCore.order_exact(big)
        @test result == PourfectoCore.order_greedy(big)
        @test sort([i.col for i in result]) == collect(1:n)
        # at the cap itself the search still runs, without a warning
        at_cap = big[1:PourfectoCore._order_exact_max_items]
        @test_logs PourfectoCore.order_exact(at_cap)
    end

    @testset "order_batch dispatch" begin
        batch = [item(1,1,1),item(2,1,3),item(3,1,2)]
        @test PourfectoCore.order_batch(batch,:greedy) == PourfectoCore.order_greedy(batch)
        @test PourfectoCore.order_batch(batch,:exact) == PourfectoCore.order_exact(batch)
        err = @test_throws ArgumentError PourfectoCore.order_batch(batch,:annealing)
        @test occursin("unknown method annealing",err.value.msg)
        @test_throws ArgumentError PourfectoCore._batch_travel(batch,:annealing)
    end

    @testset "permutations" begin
        perms = PourfectoCore._permutations([1,2,3])
        @test length(perms) == 6 && length(unique(perms)) == 6
        @test all(sort(p) == [1,2,3] for p in perms)
        @test PourfectoCore._permutations([1]) == [[1]]
    end

    @testset "round_with_exact_sum" begin
        @test isempty(PourfectoCore.round_with_exact_sum(Float64[],2))
        @test PourfectoCore.round_with_exact_sum([1.234],2) == [1.23]
        vals = [0.1,0.2,0.3,0.4,0.15,0.35]
        out = PourfectoCore.round_with_exact_sum(vals,1)
        @test sum(out) == round(sum(vals),digits=1) # exact, not merely approximate
    end

    @testset "polish_batches keeps every item and the capacity" begin
        items = [item(i,1+(i%2)*10,i,10) for i in 1:6]
        batches = PourfectoCore.cluster_batches(items,30)
        polished = PourfectoCore.polish_batches(batches,30)
        @test sort([i.col for b in polished for i in b]) == 1:6
        @test all(sum(i.volume for i in b) <= 30 for b in polished)
        cost(bs) = sum(PourfectoCore._batch_travel(b,:greedy) for b in bs)
        @test cost(polished) <= cost(batches) + 1e-9
        # no moves are possible when there is a single batch
        @test PourfectoCore.polish_batches([items[1:3]],100) == [items[1:3]]
    end
end
