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

# --- a nested table of a spec, written as it stands ----------------------------------------------------------------

const key_order = ["description", "instrument", "vendor", "catalog_number", "product_name", "notes", "interfaces",
                   "name", "kind"]
key_rank(k) = (i = findfirst(==(k), key_order); i === nothing ? (k == "source" ? 3 : 2) : 1) => k

is_table(x) = x isa AbstractDict
is_table_list(x) = x isa AbstractVector && !isempty(x) && all(is_table, x)

function write_table(io, path, table)
    keys_ = sort!(collect(String.(keys(table))); by=key_rank)
    for k in keys_
        v = table[k]
        # the date of a measurement is a TOML date
        k == "date" && v isa AbstractString && occursin(r"^\d{4}-\d{2}-\d{2}$", v) && (v = Dates.Date(v))
        (is_table(v) || is_table_list(v)) || println(io, tomlkey(k), " = ", tomlvalue(v))
    end
    for k in keys_
        v = table[k]
        here = isempty(path) ? tomlkey(k) : path * "." * tomlkey(k)
        if is_table(v)
            println(io, "\n[", here, "]")
            write_table(io, here, v)
        elseif is_table_list(v)
            for t in v
                println(io, "\n[[", here, "]]")
                write_table(io, here, t)
            end
        end
    end
end

"""
    data_toml(comments, table)

The text of a data file for a nested `table`: `#` comment lines, the plain values, then each subtable as `[a.b]` and
each list of tables as `[[a.b]]`, with `source` last.
"""
function data_toml(comments, table)
    io = IOBuffer()
    for c in comments, line in split(c, '\n')
        println(io, "# ", strip(line))
    end
    write_table(io, "", table)
    String(take!(io))
end
