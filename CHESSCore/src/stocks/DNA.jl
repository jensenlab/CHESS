"""
    DNA(name; sequence=missing, topology=missing, strandedness=missing, length=missing,
        molecular_weight=missing, notes=missing)

DNA held in a container, such as a plasmid preparation, a PCR product, genomic DNA or a pooled library.
A [`Stock`](@ref) tracks it by mass, as it does a [`Solid`](@ref). DNA needs no library file: it is defined
where it is made or received, and CHESSDatabase stores it (see `get_dna`). A [`Construct`](@ref) is a
separate thing, which describes what a [`Strain`](@ref) carries.

A DNA is identified by its name: two values with the same name are equal whatever else is filled in.

- `sequence`: IUPAC DNA bases, stored in upper case.
- `topology`: `:linear` or `:circular`.
- `strandedness`: `:single` or `:double`.
- `length`: in bases or base pairs. A sequence determines it.
- `molecular_weight`: entered directly, for example for a modified oligonucleotide.
- `notes`: free text.

[`molecular_weight`](@ref) returns the entered weight if there is one. Otherwise it is calculated from the
sequence, topology and strandedness, or from the length and strandedness, and is `missing` without them. The
calculation assumes unmodified DNA with hydroxyl groups on the ends of each linear strand.

```julia
plasmid = DNA("pEX2"; sequence=seq, topology=:circular, strandedness=:double)
observe!(well, plasmid, 250u"ng")
```
"""
struct DNA <: AbstractSolid
    name::String
    sequence::Union{Missing,String}
    topology::Union{Missing,Symbol}
    strandedness::Union{Missing,Symbol}
    length::Union{Missing,Int}
    entered_weight::Union{Missing,Unitful.MolarMass}
    notes::Union{Missing,String}

    function DNA(name::AbstractString; sequence=missing, topology=missing, strandedness=missing,
            length=missing, molecular_weight=missing, notes=missing)
        isempty(strip(name)) && throw(ArgumentError("a DNA needs a name"))
        if !ismissing(sequence)
            sequence = uppercase(sequence)
            isempty(sequence) && throw(ArgumentError("DNA \"$name\": the sequence is empty"))
            bad = setdiff(sequence, keys(_iupac_bases))
            isempty(bad) || throw(ArgumentError("DNA \"$name\": the sequence holds characters that are not DNA bases: $(join(bad,", "))"))
            ismissing(length) || length == ncodeunits(sequence) ||
                throw(ArgumentError("DNA \"$name\": length $length does not match a sequence of $(ncodeunits(sequence)) bases"))
            length = ncodeunits(sequence)
        end
        ismissing(length) || length > 0 || throw(ArgumentError("DNA \"$name\": length must be positive"))
        ismissing(topology) || topology in (:linear, :circular) ||
            throw(ArgumentError("DNA \"$name\": topology must be :linear or :circular, not $(repr(topology))"))
        ismissing(strandedness) || strandedness in (:single, :double) ||
            throw(ArgumentError("DNA \"$name\": strandedness must be :single or :double, not $(repr(strandedness))"))
        ismissing(molecular_weight) || ustrip(molecular_weight) > 0 ||
            throw(ArgumentError("DNA \"$name\": molecular weight must be positive"))
        new(String(name), sequence, topology, strandedness, length, molecular_weight,
            ismissing(notes) ? missing : String(notes))
    end
end

# average masses in g/mol of the nucleotide monophosphate residues within a strand
const _residue_mass = Dict('A' => 313.21, 'C' => 289.18, 'G' => 329.21, 'T' => 304.20)
const _average_residue_mass = sum(values(_residue_mass)) / 4
# a linear strand with a hydroxyl on both ends has one phosphate less than it has residues
const _hydroxyl_ends = -61.96
# the bases each IUPAC code stands for, and the code of the complementary base
const _iupac_bases = Dict('A' => "A", 'C' => "C", 'G' => "G", 'T' => "T", 'R' => "AG", 'Y' => "CT",
    'S' => "CG", 'W' => "AT", 'K' => "GT", 'M' => "AC", 'B' => "CGT", 'D' => "AGT", 'H' => "ACT",
    'V' => "ACG", 'N' => "ACGT")
const _iupac_complement = Dict('A' => 'T', 'C' => 'G', 'G' => 'C', 'T' => 'A', 'R' => 'Y', 'Y' => 'R',
    'S' => 'S', 'W' => 'W', 'K' => 'M', 'M' => 'K', 'B' => 'V', 'D' => 'H', 'H' => 'D', 'V' => 'B', 'N' => 'N')

_code_mass(c::Char) = sum(_residue_mass[b] for b in _iupac_bases[c]) / ncodeunits(_iupac_bases[c])

function _calculated_weight(d::DNA)
    ismissing(d.strandedness) && return missing
    double = d.strandedness === :double
    if ismissing(d.sequence)
        ismissing(d.length) && return missing
        return d.length * _average_residue_mass * (double ? 2 : 1) * u"g/mol"
    end
    ismissing(d.topology) && return missing
    mass = sum(_code_mass, d.sequence)
    double && (mass += sum(c -> _code_mass(_iupac_complement[c]), d.sequence))
    d.topology === :linear && (mass += _hydroxyl_ends * (double ? 2 : 1))
    return mass * u"g/mol"
end

molecular_weight(d::DNA) = ismissing(d.entered_weight) ? _calculated_weight(d) : d.entered_weight
density(::DNA) = missing

"""
    dna_sequence(d::DNA)

The sequence of `d`, or `missing`.
"""
dna_sequence(d::DNA) = d.sequence

"""
    dna_length(d::DNA)

The length of `d` in bases or base pairs, or `missing`.
"""
dna_length(d::DNA) = d.length

"""
    topology(d::DNA)

`:linear`, `:circular` or `missing`.
"""
topology(d::DNA) = d.topology

"""
    strandedness(d::DNA)

`:single`, `:double` or `missing`.
"""
strandedness(d::DNA) = d.strandedness

Base.:(==)(a::DNA, b::DNA) = a.name == b.name
Base.hash(d::DNA, h::UInt) = hash("DNA", hash(d.name, h))
Base.show(io::IO, d::DNA) = print(io, d.name)
