abstract type PlannerExample <: InstrumentModel end

@testset "Cost summary, planners and the compile total" begin
    piston = Piston{ContinuousActuator,MultiRepeater}((20u"µL",200u"µL"),(10u"µL",200u"µL"),1)
    example_head = Head{PlannerExample}([piston],[PourfectoCore.PipetteChannel(220u"µL")],trues(1,1))
    deck_ = [UnconstrainedPosition("Deck",true,true,"square")]
    cfg = Configuration{PlannerExample}(example_head,deck_,InstrumentSettings("tip_change_time"=>10,"wash_time"=>30,"aspirate_time"=>2,"dispense_time"=>1,"tip_price"=>0.5))
    bare = Configuration{PlannerExample}(example_head,deck_)

    @testset "exports" begin
        for name in (:place_labware,:plan_actions,:write_actions,:check_actions,:cost_summary,:plan_channels,:plan_single_channel,:action_list)
            @test name in names(PourfectoCore)
        end
        # the default placement leaves the slotting alone
        src = build_location(loc"Conical50","place_src"); tgt = build_location(loc"DeepWP96","place_tgt")
        sl = SlottingDict(src=>(deck_[1],1),tgt=>(deck_[1],2))
        @test place_labware(sl,DataFrame(zeros(1,96),:auto),[src],[tgt],cfg) === sl
    end

    @testset "cost_summary" begin
        acts = action_list()
        push_action!(acts,1,:tip_change,1)
        push_action!(acts,1,:tip_change,2) # two tips in one step: two tips, one change time
        push_action!(acts,2,:aspirate,1;labware="a",well="A1",volume=100)
        push_action!(acts,3,:dispense,1;labware="t",well="A1",volume=50)
        push_action!(acts,4,:dispense,1;labware="t",well="A2",volume=50)
        push_action!(acts,5,:wash,1)
        push_action!(acts,6,:flush,1)
        c = cost_summary(acts,cfg)
        @test (c.tips,c.washes,c.flushes,c.aspirations,c.dispense_steps) == (2,1,1,1,2)
        @test c.time == 10 + 30 + 2 + 2*1
        @test c.price == 2 * 0.5
        @test ismissing(cost_summary(acts,bare).time) && ismissing(cost_summary(acts,bare).price)
        @test cost_summary(acts,bare).tips == 2
    end

    @testset "compile_total" begin
        rows = DataFrame(instrument=["A","A","B"],manual_loads=[3,4,2],tips=[1,2,missing],washes=[0,1,missing],flushes=[0,0,missing],
            aspirations=[2,3,missing],dispense_steps=[5,6,missing],time=[missing,missing,missing],price=[1.0,2.0,missing])
        t = compile_total(rows)
        @test t.instrument == ["A","B"] && t.protocols == [2,1] && t.manual_loads == [7,2]
        @test t.tips[1] == 3 && ismissing(t.tips[2])
        @test ismissing(t.time[1]) && t.price[1] == 3.0
    end

    @testset "planner and writer" begin
        source = build_location(loc"Conical50","planner_source")
        target = build_location(loc"DeepWP96","planner_target")
        slotting = SlottingDict(source=>(deck_[1],1),target=>(deck_[1],2))
        design = DataFrame(zeros(1,96),:auto); design[1,1] = 50; design[1,2] = 40
        tname = CHESSCore.name(target)

        PourfectoCore.plan_actions(d,s,t,c::Configuration{PlannerExample},sl::SlottingDict;kwargs...) = begin
            a = action_list()
            push_action!(a,1,:tip_change,1)
            push_action!(a,2,:aspirate,1;labware="planner_source",well="A1",volume=90)
            push_action!(a,3,:dispense,1;labware=tname,well="A1",volume=50)
            push_action!(a,4,:dispense,1;labware=tname,well="B1",volume=get(kwargs,:second,40))
            a
        end

        mktempdir() do dir
            acts = PourfectoCore.write_protocol(dir,design,[source],[target],cfg,slotting)
            @test nrow(acts) == 4
            @test isfile(joinpath(dir,"action_list.csv"))
            @test !isfile(joinpath(dir,"transfer_table.csv"))
            # an action list that does not deliver the design is rejected before anything is written
            @test_throws ErrorException PourfectoCore.write_protocol(mktempdir(),design,[source],[target],cfg,slotting;second=20)
            # the default write_instrument_files takes the same path
            dir2 = mktempdir(); write_instrument_files(dir2,design,[source],[target],cfg,slotting)
            @test isfile(joinpath(dir2,"action_list.csv"))
            row = PourfectoCore.protocol_report_row(acts,cfg,slotting)
            @test row.instrument == "PlannerExample" && row.manual_loads == 2 && row.tips == 1
            PourfectoCore.write_compile_total(dir,[row,row])
            total = CSV.read(joinpath(dir,"compile_total.csv"),DataFrame)
            @test total.protocols == [2] && total.tips == [2]
        end

        # an instrument without a planner still writes its own files
        abstract type NoPlanner <: InstrumentModel end
        np = Configuration{NoPlanner}(Head{NoPlanner}([piston],[PourfectoCore.PipetteChannel(220u"µL")],trues(1,1)),deck_)
        @test isnothing(plan_actions(design,[source],[target],np,slotting))
        mktempdir() do dir
            @test isnothing(PourfectoCore.write_protocol(dir,design,[source],[target],np,slotting))
            @test isfile(joinpath(dir,"transfer_table.csv"))
        end
    end
end
