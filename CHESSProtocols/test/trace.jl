# Trace, progress, manual marks and revisions. The core part runs on a memory target; the database part needs the
# CHESSDatabase extension.

using CHESSDatabase, Dates

# a step with no operation: a timing hold
register_step_type!(FunctionStepType("trace_hold", 1; parse = (step, ctx) -> step.params["hours"]))

@testset "trace: step traces and content hashes" begin
    roles, _, _ = sample_roles()
    t = MemoryTarget(roles)
    c = compile(sample_protocol(), t)
    tr = step_traces(c)
    @test [x.step_id for x in tr] == ["s1", "s2"] && [x.position for x in tr] == [1, 2]
    @test [x.instructions for x in tr] == [[1], [2, 3]] && tr[1].type == "placeholder_transfer@1"
    @test all(x -> length(x.content_hash) == 64, tr) && tr[1].content_hash != tr[2].content_hash
    # the same compile on equal state gives the same hashes
    roles2, _, _ = sample_roles()
    @test [x.content_hash for x in step_traces(compile(sample_protocol(), MemoryTarget(roles2)))] == [x.content_hash for x in tr]
    # a changed parameter changes that step's hash and no other
    p2 = Protocol("demo", [Step("s1", "placeholder_transfer", 1, Dict("source" => "src/A1", "destination" => "dst/B2", "quantity" => 60, "unit" => "µL")),
                           sample_protocol().steps[2]]; roles = ["src", "dst"])
    roles3, _, _ = sample_roles()
    tr3 = step_traces(compile(p2, MemoryTarget(roles3)))
    @test tr3[1].content_hash != tr[1].content_hash && tr3[2].content_hash == tr[2].content_hash
    # the hash follows the location a role is bound to
    s = sample_protocol().steps[1]
    ins = [Instruction(:transfer; source = LocRef("src", ["A1"]), destination = LocRef("dst", ["B2"]), quantity = 50u"µL")]
    @test step_content_hash(s, ins, Dict("src" => 1, "dst" => 2)) == step_content_hash(s, ins, Dict("src" => 1, "dst" => 2))
    @test step_content_hash(s, ins, Dict("src" => 1, "dst" => 2)) != step_content_hash(s, ins, Dict("src" => 1, "dst" => 3))
    @test step_content_hash(s, ins, Dict("src" => 1, "dst" => 2)) != step_content_hash(s, Instruction[], Dict("src" => 1, "dst" => 2))
    # a time course of composites: every leaf instruction belongs to its protocol step, in order
    plate = build_location(ProtocolTestLab.PPlate96, "tc plate")
    ctc = compile(Protocol("tc", [Step("tc", "placeholder_time_course", 1, Dict("plate" => "plate", "count" => 3))]; roles = ["plate"]),
                  MemoryTarget(Dict("plate" => plate)))
    @test only(step_traces(ctc)).instructions == collect(1:288)
    # a step that emits nothing has an empty trace
    hold = compile(Protocol("h", [Step("w", "trace_hold", 1, Dict("hours" => 16))]), MemoryTarget(Dict{String,Any}()))
    @test succeeded(hold) && only(step_traces(hold)).instructions == Int[]
    @test stamp_dict(c.stamp)["protocol_hash"] == c.stamp.protocol_hash && stamp_dict(c.stamp)["target"] == c.stamp.target
end

@testset "trace: progress state" begin
    @test progress_state(0, 3) == :not_started && progress_state(2, 3) == :partial && progress_state(3, 3) == :done
    @test progress_state(0, 0) == :not_started && progress_state(0, 0, true) == :done
    @test progress_state(0, 3, true) == :not_started && progress_state(1, 3, true) == :partial # a mark does not change a step with instructions
end

include("trace_database.jl")
