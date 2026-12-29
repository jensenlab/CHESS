"""
    STEP_TYPES_V1

The version 1 step types: eight operations, `hold` and `manual_mark`, and eighteen composites. See
[Step Types](@ref "Step Types") for the parameters of each.
"""
const STEP_TYPES_V1 = map(_with_template, (
    # operations as written
    TRANSFER_STEP, DISCARD_STEP, MOVE_STEP, SET_ENVIRONMENT_STEP, ACTIVATE_STEP, LOCK_STEP, OBSERVE_STEP, PLAN_READ_STEP,
    # non-operation forms
    HOLD_STEP, MANUAL_MARK_STEP,
    # composites
    WEIGH_IN_STEP, BRING_TO_VOLUME_STEP, MAKE_SOLUTION_STEP, DILUTE_TO_CONCENTRATION_STEP, SERIAL_DILUTION_STEP, TITRATE_STEP,
    DECANT_STEP, CENTRIFUGE_STEP, WASH_STEP, LYOPHILIZE_STEP, INOCULATE_STEP, START_CULTURE_STEP,
    READ_PLATE_STEP, KINETIC_READ_STEP, AUTOCLAVE_STEP, LOAD_DECK_STEP, POURCAST_RUN_STEP, POURCAST_STEP,
))

"""
    register_step_types_v1!()

Register the version 1 step types ([`STEP_TYPES_V1`](@ref)). The package does this when it loads; calling it
again does nothing.
"""
function register_step_types_v1!()
    for st in STEP_TYPES_V1
        haskey(step_type_registry, (step_type_name(st), step_type_version(st))) || register_step_type!(st)
    end
    return nothing
end
