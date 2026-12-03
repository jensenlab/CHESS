"""
    letter_code(n::Integer) -> String

Bijective base-26 row label for row index `n` (1-indexed): `1->"A"`, ..., `26->"Z"`, `27->"AA"`,
`28->"AB"`, ..., `52->"AZ"`, `53->"BA"`, .... Matches the classic spreadsheet-column scheme, and
generalizes cleanly to arbitrary row counts (unlike a repeated-letter or fixed-length scheme).
"""
function letter_code(n::Integer)
    n < 1 && throw(DomainError(n,"must be positive"))
    s = ""
    while n > 0
        n -= 1
        s = string(Char('A'+n%26))*s
        n = n ÷ 26
    end
    return s
end

"""
    wellnames(active::AbstractMatrix) -> Matrix{String}

Well names ("A1", "H12", ...) for every cell of a grid shaped like `active`, using [`letter_code`](@ref)
for rows.
"""
wellnames(active::AbstractMatrix) = [string(letter_code(i),j) for i in 1:size(active,1), j in 1:size(active,2)]

"""
    display_name(name) -> String

A name written for people to read: underscores become spaces, words written together are split at a change of
case or between letters and digits ("TubeRack50ML_WellNames_0001" becomes "Tube Rack 50 mL Well Names 1"),
units are written as `mL` and `µL`, and leading zeros of numbers are dropped. A name that is already words, such as
"Position A1" or a well name such as "A12", is left as it is.
"""
function display_name(name::AbstractString)
    s = replace(String(name), "_" => " ")
    s = replace(s, r"(\d)\s*(?:mL|ML|ml)(?![A-Za-z])" => s"\1 ~ML")     # protect volume units from the case split
    s = replace(s, r"(\d)\s*(?:uL|µL|UL)(?![A-Za-z])" => s"\1 ~UL")
    words = map(split(s)) do w
        occursin(r"^[A-Z]\d{1,2}$", w) && return String(w)    # a well or position name such as "A12"
        w = replace(w, r"([a-z])([A-Z])" => s"\1 \2")
        w = replace(w, r"([A-Z])([A-Z][a-z])" => s"\1 \2")
        w = replace(w, r"([a-z])(\d)" => s"\1 \2")
        return replace(w, r"(\d)([A-Za-z])" => s"\1 \2")
    end
    s = join(words, " ")
    s = replace(s, "~ML" => "mL", "~UL" => "µL")
    s = replace(s, r"\b0+(\d)" => s"\1")
    s = replace(s, r"\bML\b" => "mL")
    s = replace(s, " Well Names" => "")
    s = replace(s, r"(?<![(\w])([a-z])([a-z]+)\b" => m -> (length(m) > 2 ? uppercasefirst(m) : m))
    return strip(replace(s, r"\s+" => " "))
end
