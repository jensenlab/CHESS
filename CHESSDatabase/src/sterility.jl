# Sterility: whether a well is sterile is a state replayed from the ledger. An observation sets it (ObservedSterility),
# a transfer or discard carries it (the Aseptic column), and `reconstruct_contents` replays both, since the flag moves
# between wells with the transfers that move their contents. See `reconstruct_sterility.jl`.

const _sterility_table_statements = (
    """
    CREATE TABLE IF NOT EXISTS ObservedSterility(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        IsSterile INTEGER,
        Time INTEGER,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        ReadLedgerID INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ReadLedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """,
    "CREATE INDEX IF NOT EXISTS idx_observedsterility_ledger ON ObservedSterility(LedgerID);",
)

_create_sterility_table!(db) = foreach(s->DBInterface.execute(db,s),_sterility_table_statements)

# the columns a database made before sterility lacks: (table, column, definition). Every existing transfer and
# discard reads as aseptic and every cached well as not sterile, so every existing well replays as not sterile.
const _sterility_columns = (
    ("Transfers","Aseptic","INTEGER DEFAULT 1"),
    ("Discards","Aseptic","INTEGER DEFAULT 1"),
    ("EncumberedTransfers","Aseptic","INTEGER DEFAULT 1"),
    ("CachedContents","IsSterile","INTEGER DEFAULT 0"),
    ("EncumberedCachedContents","IsSterile","INTEGER DEFAULT 0"),
)

# a database made before sterility gains the table and the columns when it is connected to
function _ensure_sterility_schema!()
    _table_exists("Locations") || return nothing
    _table_exists("ObservedSterility") || foreach(execute_db,_sterility_table_statements)
    for (table,column,definition) in _sterility_columns
        _table_exists(table) && !_column_exists(table,column) && execute_db("ALTER TABLE $table ADD COLUMN $column $definition")
    end
    return nothing
end
