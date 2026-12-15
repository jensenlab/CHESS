using PourfectoCore, JuMP, Test

# check_solve_status! and diagnose_infeasibility read a model's status after optimize!. A mock optimizer
# lets each status be set directly, so every branch runs without a solve.
@testset "Solve diagnostics" begin
    MOI = JuMP.MOI

    function mock_model(term,primal;results=1,silent=true)
        mock = MOI.Utilities.MockOptimizer(MOI.Utilities.UniversalFallback(MOI.Utilities.Model{Float64}()))
        m = JuMP.direct_model(mock)
        @variable(m,x >= 0)
        set_time_limit_sec(m,7)
        silent ? set_silent(m) : MOI.set(m,MOI.Silent(),false)
        MOI.set(mock,MOI.TerminationStatus(),term)
        MOI.set(mock,MOI.PrimalStatus(),primal)
        MOI.set(mock,MOI.ResultCount(),results)
        return m
    end

    @testset "optimal" begin
        out = mktemp() do path,io
            redirect_stdout(io) do
                @test PourfectoCore.check_solve_status!(mock_model(MOI.OPTIMAL,MOI.FEASIBLE_POINT),3) === nothing
            end
            flush(io)
            read(path,String)
        end
        @test occursin("Optimal Solution Found For Level 3",out)
        err = @test_throws ErrorException PourfectoCore.check_solve_status!(mock_model(MOI.OPTIMAL,MOI.NO_SOLUTION),2)
        @test occursin("No solution exists For Level 2",err.value.msg)
    end

    @testset "time limit" begin
        @test_logs (:warn,r"level 1.*sub-optimal.*7.0s time limit") PourfectoCore.check_solve_status!(mock_model(MOI.TIME_LIMIT,MOI.FEASIBLE_POINT),1)
        # an incumbent without a confirmed feasible status is still usable, with a warning that says so
        @test_logs (:warn,r"without confirming the solution is feasible") PourfectoCore.check_solve_status!(mock_model(MOI.TIME_LIMIT,MOI.UNKNOWN_RESULT_STATUS),"scheduling")
        err = @test_throws ErrorException PourfectoCore.check_solve_status!(mock_model(MOI.TIME_LIMIT,MOI.NO_SOLUTION;results=0),"scheduling")
        @test occursin("unable to find a feasible solution for level scheduling",err.value.msg)
    end

    @testset "infeasible" begin
        for term in (MOI.INFEASIBLE,MOI.INFEASIBLE_OR_UNBOUNDED)
            err = @test_throws PourfectoCore.InfeasibleSolveError PourfectoCore.check_solve_status!(mock_model(term,MOI.NO_SOLUTION),4)
            e = err.value
            @test e.level == 4
            @test isempty(e.causes)
            @test occursin("infeasible at priority level 4",e.msg)
            @test !occursin("native solver output",e.msg)
            @test sprint(showerror,e) == e.msg
        end
        # a solver that prints its own log: the error explains that the text above it is native chatter
        err = @test_throws PourfectoCore.InfeasibleSolveError PourfectoCore.check_solve_status!(mock_model(MOI.INFEASIBLE,MOI.NO_SOLUTION;silent=false),"scheduling")
        @test startswith(err.value.msg,"(the solver log printed above")
        @test err.value.level == "scheduling"
        @test occursin("infeasible at priority level scheduling",err.value.msg)
    end

    @testset "unexpected status" begin
        err = @test_throws ErrorException PourfectoCore.check_solve_status!(mock_model(MOI.NUMERICAL_ERROR,MOI.NO_SOLUTION),1)
        @test occursin("unexpected status (NUMERICAL_ERROR) for level 1",err.value.msg)
    end

    @testset "diagnose_infeasibility on a real solve" begin
        m = Model(SCIP.Optimizer)
        set_silent(m)
        @variable(m,0 <= x <= 1)
        @constraint(m,x >= 2)
        optimize!(m)
        e = PourfectoCore.diagnose_infeasibility(m,2)
        @test e isa PourfectoCore.InfeasibleSolveError
        @test e.level == 2 && isempty(e.causes)
        @test occursin("Check that the targets are consistent",e.msg)
        @test occursin("doesn't support conflict/IIS analysis",e.msg) # SCIP has no conflict analysis
    end

    @testset "diagnose_infeasibility translates a conflict into PourfectoCore terms" begin
        m = mock_model(MOI.INFEASIBLE,MOI.NO_SOLUTION)
        x = m[:x]
        c1 = @constraint(m,x >= 3)
        c2 = @constraint(m,x <= 1)
        c3 = @constraint(m,x <= 100)
        m.ext[:pourfecto_constraints] = Dict{JuMP.ConstraintRef,NamedTuple}(
            c1 => (category=:overdraft,description="source A cannot supply the 3 units of glucose that target T1 needs"),
            c2 => (category=:mass_balance,description="the components of T1 must balance"),
            c3 => (category=:capacity,description="not in the conflict"))
        mock = JuMP.backend(m)
        MOI.set(mock,MOI.ConflictStatus(),MOI.CONFLICT_FOUND)
        for (c,st) in ((c1,MOI.IN_CONFLICT),(c2,MOI.IN_CONFLICT),(c3,MOI.NOT_IN_CONFLICT))
            MOI.set(mock,MOI.ConstraintConflictStatus(),JuMP.index(c),st)
        end
        e = PourfectoCore.diagnose_infeasibility(m,5)
        @test length(e.causes) == 2
        @test Set(c.category for c in e.causes) == Set([:overdraft,:mass_balance])
        @test occursin("infeasible at priority level 5. The following constraints cannot be satisfied together:",e.msg)
        @test occursin("  - source A cannot supply",e.msg)
        @test !occursin("not in the conflict",e.msg)
        @test occursin("can't cover the required target composition",e.msg) # the hint of the pair
        # the same text through check_solve_status!
        err = @test_throws PourfectoCore.InfeasibleSolveError PourfectoCore.check_solve_status!(m,5)
        @test occursin("source A cannot supply",err.value.msg)
        # causes without a recognized pattern carry no hint line
        pop!(m.ext[:pourfecto_constraints],c2)
        e = PourfectoCore.diagnose_infeasibility(m,5)
        @test length(e.causes) == 1
        @test !occursin("This usually means",e.msg)
    end

    @testset "infeasibility_hint" begin
        cause(cat) = (category=cat,description="d")
        hint(cats...) = PourfectoCore.infeasibility_hint(Dict{Symbol,Vector{NamedTuple}}(c=>[cause(c)] for c in cats))
        @test occursin("priority-0",hint(:pinning,:priority0))
        @test occursin("exceeds",hint(:pinning,:capacity))
        @test occursin("cannot weigh",hint(:unit_mismatch))
        @test occursin("physically route",hint(:invalid_flow))
        @test occursin("minimum shot",hint(:minimum_shot,:priority0))
        @test occursin("minimum shot",hint(:minimum_shot,:mass_balance))
        @test occursin("can't cover",hint(:overdraft,:mass_balance))
        # combinations that were never seen cause an unrecognized pattern: no guess
        @test hint(:minimum_shot) === nothing
        @test hint(:overdraft) === nothing
        @test hint() === nothing
        # the order of the checks: pinning with priority0 wins over a unit mismatch present as well
        @test occursin("priority-0",hint(:pinning,:priority0,:unit_mismatch))
    end
end
