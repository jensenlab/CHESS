module CHESSProtocols

using CHESSCore, CHESSRendering, Unitful, JSON, SHA, Dates

include("exceptions.jl")
include("json.jl")
include("protocol.jl")
include("diagnostics.jl")
include("steptypes.jl")
include("registry.jl")
include("targets.jl")
include("operations.jl")
include("memory_target.jl")
include("file_target.jl")
include("passes.jl")
include("steps/common.jl")
include("steps/operations.jl")
include("steps/pourcasts.jl")
include("steps/composites.jl")
include("trace.jl")
include("render.jl")
include("steps/register.jl")
include("recipes.jl")
include("stages.jl")
include("database_target.jl")

function __init__()
    register_step_types_v1!()
    _register_database_target_hint()
end

export DuplicateRegistrationError, ProtocolFormatError, StepError, RoleError
export Role, Step, Protocol, protocol_dict, protocol_from_dict, canonical_json, protocol_hash
export read_protocol, write_protocol, protocol_filename
export Diagnostic, Diagnostics, report!
export StepType, FunctionStepType, StepContext
export parse_step, bind_step, expand_step, verify_step, lower_step, require_role!
export step_type_name, step_type_version, child_step
export register_step_type!, get_step_type, step_type_versions, latest_step_version, step_type_registry
export LocRef, parse_locref, locref_string
export LoweringTarget, Instruction, SourceRef
export resolve_role, start_state, accept!, record_trace!, completion_source, instructions, trace
export MemoryTarget, FileTarget, file_record, write_record, read_record
export validate_protocol, dry_run, emit!, resolve
export compile, Compilation, StepRecord, CompileStamp, succeeded, PASSES
export pourcast_transfers, pourcast_steps, register_pourcast!, clear_pourcasts!
export recipe_protocol
export parse_quantity, quantity_string, STEP_TYPES_V1, register_step_types_v1!
export instruction_operation, target_stamp
export DatabaseTarget, CommitRecord, commit!
export stage_order, read_stages, compile_directory
export execution_gate, protocol_dependencies
export RenderedStep, RenderContext, render_protocol, render_step, render_generic, render_loc, render_quantity, render_code, render_image, has_render_template
export StepTrace, step_traces, step_content_hash, stamp_dict, StepProgress, progress_state
export step_progress, mark_step_done!, protocol_trace, protocol_compile, protocol_revisions, file_matches

end # module CHESSProtocols
