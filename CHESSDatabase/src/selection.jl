# Selection: a transfer or discard can take one class of component (Liquid, Solid, Strain or Solution, see
# `withdraw!`) instead of a proportional slice of everything. The class is recorded in the ComponentClass column of
# the operation's row, and replay applies it with the same CHESSCore functions. NULL means every component, which
# is what every row made before the column existed did.

# the classes a row can record, and the text stored for each
# the text for Strain stays "organism", the value rows already hold
const _CLASS_TEXT = Dict{Any,String}(Liquid=>"liquid",Solid=>"solid",Strain=>"organism",Solution=>"solution")
const _CLASS_FROM_TEXT = Dict{String,Any}(v=>k for (k,v) in _CLASS_TEXT)

# the value written to ComponentClass: `missing` (NULL) for no class
_class_text(::Nothing) = missing
function _class_text(class)
    haskey(_CLASS_TEXT,class) || throw(ArgumentError("class must be Liquid, Solid, Strain or Solution, not $class"))
    return _CLASS_TEXT[class]
end

# The class of a row of a closure (or of a table): `nothing` for NULL. Strict, unlike `_is_aseptic`: a frame without the
# column, or a value that is not a class, throws, so that a path that lost the column fails instead of replaying a
# selective row as a proportional one.
function _row_class(row)
    hasproperty(row,:ComponentClass) || error("the transfer rows have no ComponentClass column, so a selective transfer or discard could be replayed as a proportional one")
    text = row.ComponentClass
    ismissing(text) && return nothing
    haskey(_CLASS_FROM_TEXT,text) || error("unknown ComponentClass $(repr(text)) in the ledger; expected one of $(join(sort!(collect(keys(_CLASS_FROM_TEXT))),", "))")
    return _CLASS_FROM_TEXT[text]
end

# the columns a database made before selection lacks: (table, column, definition). A NULL class means every component,
# so no existing row changes meaning.
const _selection_columns = (
    ("Transfers","ComponentClass","TEXT"),
    ("Discards","ComponentClass","TEXT"),
    ("EncumberedTransfers","ComponentClass","TEXT"),
)

# a planned discard: like a planned transfer without a destination
const _encumbered_discard_table_statements = (
    """
    CREATE TABLE IF NOT EXISTS EncumberedDiscards(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        Source INTEGER,
        Quantity REAL,
        Unit TEXT,
        ComponentClass TEXT,
        Aseptic INTEGER DEFAULT 1,
        FOREIGN KEY(Source) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
)

_create_encumbered_discard_table!(db) = foreach(s->DBInterface.execute(db,s),_encumbered_discard_table_statements)

# a database made before selection gains the columns and the table when it is connected to
function _ensure_selection_schema!()
    _table_exists("Locations") || return nothing
    for (table,column,definition) in _selection_columns
        _table_exists(table) && !_column_exists(table,column) && execute_db("ALTER TABLE $table ADD COLUMN $column $definition")
    end
    _table_exists("Encumbrances") && !_table_exists("EncumberedDiscards") && foreach(execute_db,_encumbered_discard_table_statements)
    return nothing
end

# the keywords `upload`, `update` and `encumber` pass on to an operation and its writer; only those that are given
_operation_kwargs(aseptic,class) = merge(_operation_kwargs(aseptic),isnothing(class) ? NamedTuple() : (class=class,))

# how much of `class` a stock holds, in the unit of the class; `class` is not `nothing`
function _class_total(st::Stock,class)
    if class === Solid
        return sum(values(solids(st));init=0u"g")
    elseif class === Strain
        return sum(values(organisms(st));init=0u"OD*mL")
    else # Liquid and Solution are both measured as a volume of liquid
        return sum(values(liquids(st));init=0u"mL")
    end
end
