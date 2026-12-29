abstract type PlateMaster <: InstrumentModel end


# The labware the PlateMaster uses is data: the entries of the `PlateMaster` model in `labware_entries`.

## Masks

# Add method for effective head size with well-plate-kind labware and platemaster

# THIS funciton does not handle plates with well spacing denser than a 96 well plate

function effective_head_size(h::Head{PlateMaster},l::Labware,direction::Symbol)
     H,L = compute_mask_sizes(h,l,direction)
     has_rule(h,l) || return H
     r = H[1]
     c = H[2]
     if H[1] > L[1] && H[1] <= 8 # based on typical spacing
       r = L[1]
     end
     if H[2] > L[2] && H[2] <= 12 #based on typical spacing
        c = L[2]
     end
     return (r,c)
end

