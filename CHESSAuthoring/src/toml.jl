# Writing data files with the key order and layout of the hand-written ones.

# An ordered table: a list of key => value pairs.
const Fields = Vector{Pair{String,Any}}

# One value as TOML text.
tomlvalue(x::Fields) = "{ " * join(("$(tomlkey(k)) = $(tomlvalue(v))" for (k, v) in x), ", ") * " }"
tomlvalue(x::AbstractDict) = "{ " * join(("$(tomlkey(k)) = $(tomlvalue(v))" for (k, v) in x), ", ") * " }"
tomlvalue(x::AbstractVector) =
    any(v -> v isa Fields, x) ? "[\n" * join(("  " * tomlvalue(v) * ",\n" for v in x)) * "]" :
    "[" * join((tomlvalue(v) for v in x), ", ") * "]"
function tomlvalue(x)
    line = sprint(TOML.print, Dict("k" => x))
    String(chomp(line[ncodeunits("k = ")+1:end]))
end

tomlkey(k) = occursin(r"^[A-Za-z0-9_-]+$", k) ? String(k) : tomlvalue(String(k))

# Missing and empty values are left out of a table.
present(v) = !(v === nothing || v === missing || v == "" || (v isa Union{AbstractVector,AbstractDict} && isempty(v)))

fields(pairs...) = Fields([String(first(p)) => last(p) for p in pairs if present(last(p))])

"""
    render(comments, top, sections)

The text of a data file: `#` comment lines, the top-level `top` fields, then each section as `header => fields`,
where a header is written as given (`"[composition]"` or `"[[product]]"`).
"""
function render(comments, top::Fields, sections=Pair{String,Fields}[])
    io = IOBuffer()
    for c in comments, line in split(c, '\n')
        println(io, "# ", strip(line))
    end
    for (k, v) in top
        println(io, tomlkey(k), " = ", tomlvalue(v))
    end
    for (header, body) in sections
        println(io)
        println(io, header)
        for (k, v) in body
            println(io, tomlkey(k), " = ", tomlvalue(v))
        end
    end
    String(take!(io))
end
