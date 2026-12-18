
# a trigger that refuses `event` ("UPDATE" or "DELETE") on `table`, for the tables that are only appended to
_append_only_trigger(table,event) = """
    CREATE TRIGGER $(table)_no_$(lowercase(event)) BEFORE $event ON $table
    BEGIN SELECT RAISE(ABORT,'$table is append-only'); END;
    """

"""
    create_db(path)

Create a new CHESS database at `path`: every table described on the Database Architecture manual
page, plus the first ledger entry (sequence ID 1). The file must not already contain these tables.
`create_db` does not connect to the new database; call [`connect_SQLite`](@ref) afterward.
"""
function create_db(path)
    # Create database connection
    db = SQLite.DB(path)
    DBInterface.execute(db, "PRAGMA foreign_keys = ON;")
    
    
    create_Experiments = """
    CREATE TABLE Experiments (
        ID INTEGER PRIMARY KEY NOT NULL ,
        Name Text, 
        User TEXT,
        IsPublic INTEGER,
        Time INTEGER
    );
    """
    
    create_Runs= """
    CREATE TABLE Runs (
        ID INTEGER PRIMARY KEY NOT NULL ,
        ExperimentID INTEGER,
        LocationID INTEGER,
        Controls Text,
        Blanks Text,
        FOREIGN KEY (ExperimentID) REFERENCES Experiments(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );

    """

    # Persists CHESSExperiments.Experiment's design matrix + metadata -- both open-ended (arbitrary
    # factor columns / arbitrary keys), so stored as JSON rather than a normalized schema.
    create_Designs = """
    CREATE TABLE Designs (
        ID INTEGER PRIMARY KEY NOT NULL,
        ExperimentID INTEGER,
        Name TEXT,
        MatrixJSON TEXT,
        MetadataJSON TEXT,
        FOREIGN KEY (ExperimentID) REFERENCES Experiments(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    # Persists CHESSExperiments' :layout metadata: one row per physical well, once scheduled.
    # This is the literal fusion point between CHESSExperiments' language and CHESSCore's -- LocationID
    # (nullable until the well is actually committed) links a layout row to a physical CHESSCore.Location.
    create_RunAssignments = """
    CREATE TABLE RunAssignments (
        ID INTEGER PRIMARY KEY NOT NULL,
        DesignID INTEGER,
        Well TEXT NOT NULL,
        Row INTEGER NOT NULL,
        Col INTEGER NOT NULL,
        IsRun INTEGER NOT NULL,
        IsPositive INTEGER NOT NULL,
        IsNegative INTEGER NOT NULL,
        RunIndex INTEGER,
        Labware TEXT,
        LocationID INTEGER,
        MetadataJSON TEXT,
        FOREIGN KEY (DesignID) REFERENCES Designs(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """


    create_Components="""
        CREATE TABLE Components(
            ID INTEGER PRIMARY KEY NOT NULL,
            Type TEXT,
            Origin TEXT
            );
    """

    create_Reagents="""
        CREATE TABLE Reagents(
            ComponentID INTEGER PRIMARY KEY NOT NULL,
            Name TEXT,
            Type TEXT,
            MolecularWeight REAL,
            Density REAL,
            CID INTEGER,
            FOREIGN KEY(ComponentID) REFERENCES Components(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
            Unique(Name,Type)
        );
        """

    create_Species="""
        CREATE TABLE Species(
            ID INTEGER PRIMARY KEY NOT NULL,
            Name TEXT,
            Charge INTEGER,
            Formula TEXT,
            MolecularWeight REAL,
            CID INTEGER,
            Origin TEXT,
            Unique(Name,Charge)
        );
        """

    create_Dissolutions="""
        CREATE TABLE Dissolutions(
            ID INTEGER PRIMARY KEY NOT NULL,
            ReagentComponentID INTEGER,
            SpeciesID INTEGER,
            Coefficient INTEGER,
            FOREIGN KEY(ReagentComponentID) REFERENCES Components(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
            FOREIGN KEY(SpeciesID) REFERENCES Species(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
            Unique(ReagentComponentID,SpeciesID)
        );
        """

    # a dated snapshot of the definition of a reagent (Kind "Reagent", SubjectID a Components.ID) or species
    # (Kind "Species", SubjectID a Species.ID), with everything the definition refers to; see definitions.jl
    create_Definitions=["""
        CREATE TABLE Definitions(
            ID INTEGER PRIMARY KEY NOT NULL,
            Kind TEXT NOT NULL,
            SubjectID INTEGER NOT NULL,
            Hash TEXT NOT NULL,
            Definition TEXT NOT NULL,
            Origin TEXT,
            RecordedAt REAL NOT NULL
        );
        ""","CREATE INDEX idx_definitions_subject ON Definitions(Kind,SubjectID,RecordedAt);",
        _append_only_trigger("Definitions","UPDATE"),_append_only_trigger("Definitions","DELETE")]

    # the libraries, versions and content hashes that wrote to the database
    create_LibraryLog=["""
        CREATE TABLE LibraryLog(
            ID INTEGER PRIMARY KEY NOT NULL,
            Library TEXT NOT NULL,
            Version TEXT NOT NULL,
            Hash TEXT NOT NULL,
            Time REAL NOT NULL,
            Unique(Library,Version,Hash)
        );
        ""","CREATE INDEX idx_librarylog_library ON LibraryLog(Library);",
        _append_only_trigger("LibraryLog","UPDATE"),_append_only_trigger("LibraryLog","DELETE")]

    create_Strains="""
        CREATE TABLE Strains(
            ID INTEGER PRIMARY KEY NOT NULL,
            ComponentID INTEGER,
            Name TEXT NOT NULL,
            FOREIGN KEY(ComponentID) REFERENCES Components(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
            Unique(Name)
        );
        """


    create_CachedDescendants="""
    CREATE TABLE CachedDescendants(
        ID INTEGER PRIMARY KEY NOT NULL,
        LocationID INTEGER,
        ChildSetID INTEGER,
        LedgerID INTEGER,
        Time INTEGER,
         FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ChildSetID) REFERENCES CachedChildSets(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
        );
    """

    create_CachedAncestors="""
    CREATE TABLE CachedAncestors(
        ID INTEGER PRIMARY KEY NOT NULL,
        LocationID INTEGER,
        ParentID INTEGER,
        LedgerID INTEGER,
        Time Integer,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ParentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """




    create_CachedChildSets="""
    CREATE TABLE CachedChildSets(
        ID INTEGER PRIMARY KEY NOT NULL,
        ChildSetHash BLOB
    );
    """

    create_CachedChildren="""
    CREATE TABLE CachedChildren(
        ID INTEGER PRIMARY KEY NOT NULL,
        CachedChildSetID INTEGER,
        ChildID INTEGER,
        RowIdx INTEGER,
        ColIdx INTEGER,
        Slot TEXT,
        AnchorRow INTEGER,
        AnchorCol INTEGER,
        Rotation INTEGER,
        StackEnd TEXT,
        FOREIGN KEY(CachedChildSetID) REFERENCES CachedChildSets(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ChildID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_CachedEnvironments="""
    CREATE TABLE CachedEnvironments(
        ID INTEGER PRIMARY KEY NOT NULL,
        LocationID INTEGER,
        AttributeSetID INTEGER,
        LedgerID INTEGER,
        Time Integer,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(AttributeSetID) REFERENCES CachedAttributeSets(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
"""




    create_CachedAttributeSets="""
    CREATE TABLE CachedAttributeSets(
        ID INTEGER PRIMARY KEY NOT NULL,
        AttributeSetHash BLOB

        );
    """
    create_CachedAttributes="""
    CREATE TABLE CachedAttributes(
        ID INTEGER PRIMARY KEY NOT NULL,
        AttributeSetID INTEGER,
        AttributeID TEXT,
        Value REAL,
        Unit TEXT,
        FOREIGN KEY(AttributeSetID) REFERENCES CachedAttributeSets(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(AttributeID) REFERENCES Attributes(Attribute) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """


    create_CachedContents="""
    CREATE TABLE CachedContents(
        ID INTEGER PRIMARY KEY NOT NULL,
        LocationID INTEGER,
        StockID INTEGER, 
        LedgerID INTEGER,
        Time INTEGER,
        IsSterile INTEGER DEFAULT 0,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(StockID) REFERENCES CachedStocks(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
        );
    """


    create_CachedStocks="""
    CREATE TABLE CachedStocks(
        ID INTEGER PRIMARY KEY NOT NULL,
        StockHash BLOB
    );
    """

    create_CachedComponents="""
    CREATE TABLE CachedComponents(
        ID INTEGER PRIMARY KEY NOT NULL,
        StockID INTEGER,
        ComponentID INTEGER, 
        Quantity REAl,
        Unit TEXT,
        FOREIGN KEY(StockID) REFERENCES CachedStocks(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ComponentID) REFERENCES Components(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
"""

    create_CachedLockActivity="""
    CREATE TABLE CachedLockActivity(
        ID INTEGER PRIMARY KEY NOT NULL,
        LocationID INTEGER,
        IsLocked INTEGER,
        IsActive INTEGER,
        LedgerID INTEGER,
        Time INTEGER,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """


    create_LocationTypes="""
    CREATE TABLE LocationTypes( 
        Name TEXT PRIMARY KEY
    );
    """
  
    create_Locations="""
    CREATE TABLE Locations(
        ID INTEGER PRIMARY KEY NOT NULL,
        Name TEXT,
        Type TEXT,
        TypeHash TEXT,
        Capacity REAL,
        CapacityUnit TEXT,
        ConfigurationName TEXT,
        ConfigurationHash TEXT,
        FOREIGN KEY(Type) REFERENCES LocationTypes(Name) ON UPDATE CASCADE ON DELETE RESTRICT 
    )
    """

    create_Attributes="""
    CREATE TABLE Attributes(
        Attribute TEXT PRIMARY KEY,
        BaseUnit TEXT
    );
    """

    create_EnvironmentAttributes="""
    CREATE TABLE EnvironmentAttributes(
        ID Integer PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        Attribute TEXT,
        Value Real,
        Unit TEXT,
        Time Integer,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Attribute) REFERENCES Attributes(Attribute) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """


    

    create_Transfers= """
    CREATE TABLE Transfers(
        ID INTEGER PRIMARY KEY NOT NULL ,
        LedgerID INTEGER,
        Source INTEGER,
        Destination INTEGER,
        Quantity REAL,
        Unit TEXT,
        Time Integer,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        Aseptic INTEGER DEFAULT 1,
        ComponentClass TEXT,
        FOREIGN KEY(Source) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Destination) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,

        CHECK (Source != Destination)
    );
    """



    create_Movements="""
    CREATE TABLE Movements(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        Parent Integer,
        Child Integer,
        Slot TEXT,
        AnchorRow INTEGER,
        AnchorCol INTEGER,
        Rotation INTEGER,
        StackEnd TEXT,
        Time Integer,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        FOREIGN KEY(Child) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Parent) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        CHECK (Parent != Child)
    );
    """

    create_Locks="""
    CREATE TABLE Locks(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        IsLocked INTEGER,
        Time Integer,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    

    create_Reads="""
    CREATE TABLE Reads(
        ID INTEGER PRIMARY KEY NOT NULL ,
        LedgerID INTEGER,
        LocationID INTEGER,
        Type TEXT,
        Value TEXT,
        Unit TEXT,
        Time INTEGER,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        StrainComponentID INTEGER,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(StrainComponentID) REFERENCES Components(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_InstrumentSettings="""
    CREATE TABLE InstrumentSettings(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        InstrumentID INTEGER,
        Setting TEXT,
        Value TEXT,
        InstrumentTime INTEGER,
        Time INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_Ledger="""
    CREATE TABLE Ledger(
        ID INTEGER PRIMARY KEY NOT NULL ,
        SequenceID INTEGER,
        Time INTEGER
    );
    """

    create_Barcodes="""
    CREATE TABLE Barcodes(
        Barcode TEXT PRIMARY KEY,
        LocationID Integer,
        Name TEXT,
        FOREIGN KEY (LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT  
    );
    """

    create_Activity="""
    CREATE TABLE Activity(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        IsActive INTEGER,
        Time INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    # Observations: ground-truth statements about one facet of a location at a ledger position,
    # made without any claim about how the state came about. Replay applies them in sequence with
    # the operations above. ReadLedgerID optionally points at the Read that produced the observation.
    observation_columns = """
        Time INTEGER,
        InstrumentID INTEGER,
        InstrumentTime INTEGER,
        ReadLedgerID INTEGER,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(InstrumentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ReadLedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    """

    create_ObservedComponents="""
    CREATE TABLE ObservedComponents(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        ComponentID INTEGER,
        Quantity REAL,
        Unit TEXT,
        $observation_columns,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ComponentID) REFERENCES Components(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    # IsInherited = 1 when the observed value matched what the location already inherited from its
    # parent: the row is kept for audit and discrepancy reporting, but replay skips it so the
    # location keeps following its parent.
    create_ObservedAttributes="""
    CREATE TABLE ObservedAttributes(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        Attribute TEXT,
        Value REAL,
        Unit TEXT,
        IsInherited INTEGER,
        $observation_columns,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Attribute) REFERENCES Attributes(Attribute) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_ObservedParents="""
    CREATE TABLE ObservedParents(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        Parent INTEGER,
        Child INTEGER,
        Slot TEXT,
        AnchorRow INTEGER,
        AnchorCol INTEGER,
        Rotation INTEGER,
        StackEnd TEXT,
        $observation_columns,
        FOREIGN KEY(Parent) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Child) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        CHECK (Parent != Child)
    );
    """

    create_ObservedLocks="""
    CREATE TABLE ObservedLocks(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        IsLocked INTEGER,
        $observation_columns,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_ObservedActivity="""
    CREATE TABLE ObservedActivity(
        ID INTEGER PRIMARY KEY NOT NULL,
        LedgerID INTEGER,
        LocationID INTEGER,
        IsActive INTEGER,
        $observation_columns,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """


    create_Protocols="""
    CREATE TABLE Protocols( 
        ID INTEGER PRIMARY KEY NOT NULL, 
        ExperimentID INTEGER,
        Name Text,
        LedgerIDCreatedAt INTEGER,
        EstimatedTime Real,
        FOREIGN KEY (ExperimentID) REFERENCES Experiments(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (LedgerIDCreatedAt) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        Unique(ExperimentID,Name)
    );
    """

    create_ProtocolEnforcement="""
    CREATE TABLE ProtocolEnforcement(
        ID INTEGER PRIMARY KEY NOT NULL,
        ProtocolID INTEGER, 
        LedgerID INTEGER,
        IsEnforced INTEGER,
        Time INTEGER,
        FOREIGN KEY (ProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (LedgerID) REFERENCES Ledger(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_Encumbrances="""
    CREATE TABLE Encumbrances( 
        ID INTEGER PRIMARY KEY NOT NULL,
        ProtocolID INTEGER,  
        FOREIGN KEY(ProtocolID) REFERENCES Protocols(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_EncumbranceCompletion="""
    CREATE TABLE EncumbranceCompletion(
        ID INTEGER PRIMARY KEY NOT NULL ,
        LedgerID INTEGER,
        EncumbranceID INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LedgerID) REFERENCES Ledger(ID)ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """



    create_EncumberedCachedContents="""
    CREATE TABLE EncumberedCachedContents(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        StockID INTEGER,
        IsSterile INTEGER DEFAULT 0,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(StockID) REFERENCES CachedStocks(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """


    create_EncumberedCachedEnvironments="""
    CREATE TABLE EncumberedCachedEnvironments(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        AttributeSetID INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(AttributeSetID) REFERENCES CachedAttributeSets(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """
    create_EncumberedCachedAncestors="""
    CREATE TABLE EncumberedCachedAncestors(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        ParentID INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ParentID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """
    create_EncumberedCachedDescendants="""
    CREATE TABLE EncumberedCachedDescendants(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        ChildSetID INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(ChildSetID) REFERENCES CachedChildSets(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """
    create_EncumberedCachedLockActivity="""
    CREATE TABLE EncumberedCachedLockActivity(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER, 
        LocationID INTEGER,
        IsLocked INTEGER,
        IsActive INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
        );
        """



    create_EncumberedTransfers="""
    CREATE TABLE EncumberedTransfers( 
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        Source INTEGER,
        Destination INTEGER, 
        Quantity REAL,
        Unit TEXT,
        Configuration TEXT,
        Aseptic INTEGER DEFAULT 1,
        ComponentClass TEXT,
        FOREIGN KEY(Source) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Destination) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        
        CHECK (Source != Destination)
    );
    """
    #FOREIGN KEY(Configuration) REFERENCES Configuration(ID) ON UPDATE CASCADE ON DELETE RESTRICT,


    create_EncumberedEnvironments="""
    CREATE TABLE EncumberedEnvironments( 
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        Attribute TEXT,
        Value Real,
        Unit,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT, 
        FOREIGN KEY(Attribute) REFERENCES Attributes(Attribute) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY (LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT 
    )
    """

    create_EncumberedMovements="""
    CREATE TABLE EncumberedMovements(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        Parent INTEGER,
        Child INTEGER,
        Slot TEXT,
        AnchorRow INTEGER,
        AnchorCol INTEGER,
        Rotation INTEGER,
        StackEnd TEXT,
        FOREIGN KEY(Child) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(Parent) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        CHECK (Parent != Child) 
    )
    """ 

    create_EncumberedActivity="""
    CREATE TABLE EncumberedActivity(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        Activate INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    create_EncumberedLocks="""
    CREATE TABLE EncumberedLocks(
        ID INTEGER PRIMARY KEY NOT NULL,
        EncumbranceID INTEGER,
        LocationID INTEGER,
        Lock INTEGER,
        FOREIGN KEY(EncumbranceID) REFERENCES Encumbrances(ID) ON UPDATE CASCADE ON DELETE RESTRICT,
        FOREIGN KEY(LocationID) REFERENCES Locations(ID) ON UPDATE CASCADE ON DELETE RESTRICT
    );
    """

    #main 
    DBInterface.execute(db,create_Ledger)
    DBInterface.execute(db,create_Barcodes)
    DBInterface.execute(db,create_LocationTypes)
    DBInterface.execute(db,create_Locations)
    DBInterface.execute(db, create_Components)
    DBInterface.execute(db,create_Reagents)
    DBInterface.execute(db,create_Species)
    DBInterface.execute(db,create_Dissolutions)
    DBInterface.execute(db,create_Strains)
    foreach(stmt->DBInterface.execute(db,stmt),create_Definitions)
    foreach(stmt->DBInterface.execute(db,stmt),create_LibraryLog)
    DBInterface.execute(db,create_Attributes)
    DBInterface.execute(db,create_EnvironmentAttributes)
    #operations
    DBInterface.execute(db, create_Transfers)
    DBInterface.execute(db,create_Movements)
    DBInterface.execute(db, create_Reads)
    DBInterface.execute(db, create_Activity)
    DBInterface.execute(db,create_Locks)
    DBInterface.execute(db,create_InstrumentSettings)
    #observations
    DBInterface.execute(db,create_ObservedComponents)
    DBInterface.execute(db,create_ObservedAttributes)
    DBInterface.execute(db,create_ObservedParents)
    DBInterface.execute(db,create_ObservedLocks)
    DBInterface.execute(db,create_ObservedActivity)
    _create_sterility_table!(db)
    _create_lot_tables!(db)
    _create_containment_table!(db)
    _create_discard_table!(db)
    _create_barcode_event_table!(db)
    _create_name_table!(db)
    _create_void_table!(db)
    for tbl in ("ObservedComponents","ObservedAttributes","ObservedParents","ObservedLocks","ObservedActivity")
        DBInterface.execute(db,"CREATE INDEX idx_$(lowercase(tbl))_ledger ON $tbl(LedgerID);")
    end

    # indexes on InstrumentID columns -- added from day one, unlike the rest of the schema (see the
    # earlier caching/indexing critique this design followed from)
    DBInterface.execute(db,"CREATE INDEX idx_movements_instrument ON Movements(InstrumentID);")
    DBInterface.execute(db,"CREATE INDEX idx_transfers_instrument ON Transfers(InstrumentID);")
    DBInterface.execute(db,"CREATE INDEX idx_environmentattributes_instrument ON EnvironmentAttributes(InstrumentID);")
    DBInterface.execute(db,"CREATE INDEX idx_reads_instrument ON Reads(InstrumentID);")
    DBInterface.execute(db,"CREATE INDEX idx_instrumentsettings_instrument ON InstrumentSettings(InstrumentID);")
    # caching 
    DBInterface.execute(db,create_CachedChildSets)
    DBInterface.execute(db,create_CachedChildren)
    DBInterface.execute(db,create_CachedAttributeSets)
    DBInterface.execute(db,create_CachedAttributes)
    DBInterface.execute(db,create_CachedStocks)
    DBInterface.execute(db,create_CachedComponents)
    DBInterface.execute(db,create_CachedContents)
    DBInterface.execute(db,create_CachedDescendants)
    DBInterface.execute(db,create_CachedEnvironments)
    DBInterface.execute(db,create_CachedAncestors)
    DBInterface.execute(db,create_CachedLockActivity)

    # experiments and encumbrances
    DBInterface.execute(db, create_Experiments)
    DBInterface.execute(db, create_Runs)
    DBInterface.execute(db, create_Designs)
    DBInterface.execute(db, create_RunAssignments)
    DBInterface.execute(db,create_Protocols)
    DBInterface.execute(db,create_ProtocolEnforcement)
    DBInterface.execute(db,create_Encumbrances)
    DBInterface.execute(db,create_EncumbranceCompletion)
    DBInterface.execute(db,create_EncumberedTransfers)
    DBInterface.execute(db,create_EncumberedLocks)
    DBInterface.execute(db,create_EncumberedMovements)
    DBInterface.execute(db,create_EncumberedEnvironments)
    DBInterface.execute(db,create_EncumberedActivity)
    _create_encumbered_observation_table!(db)
    _create_encumbered_discard_table!(db)
    _create_encumbered_read_table!(db)
    DBInterface.execute(db, create_EncumberedCachedContents)
    DBInterface.execute(db, create_EncumberedCachedAncestors)
    DBInterface.execute(db, create_EncumberedCachedDescendants)
    DBInterface.execute(db,create_EncumberedCachedEnvironments)
    DBInterface.execute(db,create_EncumberedCachedLockActivity)



    _create_indexes!(db) # the tables are empty, so this is instant

    init_time=db_time(Dates.now())
    DBInterface.execute(db,"""INSERT INTO Ledger(SequenceID, Time) Values(1,$init_time)""")
end
#=
file="./src/database/test_create_db.db"
rm(file)
create_db(file)
=#

_table_exists(name::String) = nrow(query_db("SELECT name FROM sqlite_master WHERE type='table' AND name=?",(name,)))>0
_column_exists(table::String,col::String) = col in query_db("SELECT name FROM pragma_table_info('$table')").name

_needs_chemistry_migration() = (_table_exists("Chemicals") && !_table_exists("Species")) ||
                               (_table_exists("CompositionRules") && !_table_exists("Dissolutions")) ||
                               (_table_exists("Species") && !_column_exists("Species","CID"))

# A database written before definition snapshots existed is not migrated: it has no snapshot tables or origin columns.
_predates_definitions() = _table_exists("Locations") && !_table_exists("Definitions")

function _warn_if_unmigrated()
    if _predates_definitions()
        @warn "This database was written before definition snapshots and the library log existed. It is not migrated: reading works, but uploading components fails. Create a new database with create_db."
    end
    if _needs_chemistry_migration()
        @warn "This database uses the old Chemicals/CompositionRules tables or has no Species.CID column; run migrate_chemistry!() to convert it before using it."
    end
    return nothing
end

"""
    migrate_chemistry!()

Convert the connected database from the old `Chemicals` and `CompositionRules` tables to the
`Species` and `Dissolutions` tables: rename `Chemicals` to `Species` and add its nullable `Formula`
column, rename `CompositionRules` to `Dissolutions`, and rename the `ChemicalID` column of
`Dissolutions` to `SpeciesID`. Existing rows keep their stored molecular weights and have no formula.
It also adds the nullable `CID` column to `Species`, which holds a species' PubChem ID, and gives each
species the `CID` of the one reagent it is the only product of, since PubChem IDs used to be stored on
reagents. The reagents' own `CID` column is left in place and no longer read. Returns `true` if the database was converted and `false` if there was nothing to do (already
migrated, or a new database). Run it once per existing database; the changes are made in a single
transaction.
"""
function migrate_chemistry!()
    _needs_chemistry_migration() || return false
    sql_transaction() do
        if _table_exists("Chemicals") && !_table_exists("Species")
            execute_db("ALTER TABLE Chemicals RENAME TO Species")
        end
        _column_exists("Species","Formula") || execute_db("ALTER TABLE Species ADD COLUMN Formula TEXT")
        if _table_exists("CompositionRules") && !_table_exists("Dissolutions")
            execute_db("ALTER TABLE CompositionRules RENAME TO Dissolutions")
        end
        if _table_exists("Dissolutions") && _column_exists("Dissolutions","ChemicalID")
            execute_db("ALTER TABLE Dissolutions RENAME COLUMN ChemicalID TO SpeciesID")
        end
        if !_column_exists("Species","CID")
            execute_db("ALTER TABLE Species ADD COLUMN CID INTEGER")
            if _table_exists("Reagents") && _column_exists("Reagents","CID")
                execute_db("""
                    UPDATE Species SET CID = (
                        SELECT r.CID FROM Reagents r INNER JOIN Dissolutions d ON d.ReagentComponentID = r.ComponentID
                        WHERE d.SpeciesID = Species.ID AND r.CID IS NOT NULL
                          AND (SELECT COUNT(*) FROM Dissolutions d2 WHERE d2.ReagentComponentID = r.ComponentID) = 1
                        LIMIT 1)
                    WHERE CID IS NULL""")
            end
        end
    end
    return true
end
