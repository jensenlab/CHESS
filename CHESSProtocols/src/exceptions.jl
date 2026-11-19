"""
    DuplicateRegistrationError

Raised when a step type is registered under a name and version that are already taken (see
[`register_step_type!`](@ref)).
"""
struct DuplicateRegistrationError <: Exception
    msg::String
end

Base.showerror(io::IO, e::DuplicateRegistrationError) = print(io, "DuplicateRegistrationError: ", e.msg)

"""
    ProtocolFormatError

Raised when a protocol file or dictionary does not have the protocol file format (missing field, wrong
type, unsupported format version, malformed JSON).
"""
struct ProtocolFormatError <: Exception
    msg::String
end

Base.showerror(io::IO, e::ProtocolFormatError) = print(io, "ProtocolFormatError: ", e.msg)

"""
    StepError(msg)

Thrown by a step type's pass methods to reject a step. The pass driver catches it and records a
[`Diagnostic`](@ref) carrying the step ID and composite path; the step's remaining passes are skipped
and the run continues with the next step. A pass that finds several problems can instead call
[`report!`](@ref) for each and return normally.
"""
struct StepError <: Exception
    msg::String
end

Base.showerror(io::IO, e::StepError) = print(io, "StepError: ", e.msg)

"""
    RoleError(msg)

Raised by [`resolve_role`](@ref) when a role is unbound, a labware path matches nothing, or a path
segment matches more than one child (an ambiguous path).
"""
struct RoleError <: Exception
    msg::String
end

Base.showerror(io::IO, e::RoleError) = print(io, "RoleError: ", e.msg)
