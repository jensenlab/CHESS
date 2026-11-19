module CHESSProtocols

using CHESSCore, Unitful, JSON, SHA, Dates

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
include("database_target.jl")

__init__() = _register_database_target_hint()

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
export instruction_operation, target_stamp
export DatabaseTarget, CommitRecord, commit!

end # module CHESSProtocols
