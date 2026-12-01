part of 'journal_vault.dart';

/// Isolated disposable fixture migration. Normal clients reject schema 3.
/// All regular clients must be closed before preparation. No live upgrade.
class MetadataMigration {
  static const preparedVersion = 3;
  static const _baseTables = ['vault_identity','journals','entries','revisions','attachments','conflict_copy_receipts'];
  static const _newTables = ['entry_annotations','journal_presentation','journal_profile'];

  static Database _open(String path, TestVaultKey key, {required bool readOnly}) {
    if (FileSystemEntity.typeSync(path, followLinks: false) != FileSystemEntityType.file) {
      throw const JournalUnavailable();
    }
    final hex = key.hex;
    final db = sqlite3.open(path, mode: readOnly ? OpenMode.readOnly : OpenMode.readWrite);
    try {
      final supported = db.select('PRAGMA cipher');
      if (supported.isEmpty || supported.first.columnAt(0) == null) throw CryptoBackendUnavailable();
      db.execute("PRAGMA cipher = 'chacha20'");
      db.execute("PRAGMA hexkey = '$hex'");
      try { db.select('SELECT name FROM sqlite_master LIMIT 1'); }
      on SqliteException { throw VaultUnlockFailed(); }
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA busy_timeout = 5000');
      if (!readOnly) db.execute('PRAGMA synchronous = FULL');
      return db;
    } catch (_) { db.close(); rethrow; }
  }

  static void _tables(Database db) {
    db.execute('''
      CREATE TABLE entry_annotations (
        entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE RESTRICT,
        version INTEGER NOT NULL CHECK(version >= 1),
        mood TEXT,
        tags_json TEXT NOT NULL,
        favorite INTEGER NOT NULL CHECK(favorite IN (0,1)),
        spans_json TEXT NOT NULL,
        PRIMARY KEY(entry_id,version)
      ) STRICT
    ''');
    db.execute('''
      CREATE TABLE journal_presentation (
        journal_id TEXT PRIMARY KEY NOT NULL REFERENCES journals(id) ON DELETE RESTRICT,
        cover TEXT NOT NULL CHECK(cover IN ('sage','clay','linen','slate')),
        sort_order INTEGER NOT NULL UNIQUE CHECK(sort_order BETWEEN 0 AND 99)
      ) STRICT
    ''');
    db.execute('''
      CREATE TABLE journal_profile (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        display_name TEXT NOT NULL CHECK(length(display_name)<=80),
        default_journal_id TEXT REFERENCES journals(id) ON DELETE RESTRICT,
        provenance_origin TEXT NOT NULL CHECK(provenance_origin IN ('legacyV2Unknown','ledgerPresent'))
      ) STRICT
    ''');
  }

  // Temporary freeze prevents stale legacy writes. A later reviewed
  // activation must replace it with metadata-aware transactions.
  static void _freeze(Database db) {
    for (final table in [..._baseTables,..._newTables]) {
      for (final op in ['INSERT','UPDATE','DELETE']) {
        db.execute('CREATE TRIGGER prepared_freeze_' + table + '_' + op.toLowerCase() +
          ' BEFORE ' + op + ' ON ' + table + ' BEGIN ' +
          "SELECT RAISE(ABORT, 'Metadata vault is prepared only'); END");
      }
    }
  }

  static String _schema(Database db) => jsonEncode(db.select(
    "SELECT type,name,tbl_name,sql FROM sqlite_master "
    "WHERE name NOT LIKE 'sqlite_%' ORDER BY type,name"
  ).map((r)=>[r['type'],r['name'],r['tbl_name'],r['sql']]).toList());

  static void _verify(Database db,int expected) {
    if (db.userVersion != expected) throw const JournalUnavailable();
    final reference=sqlite3.openInMemory();
    try {
      JournalVault._(reference,null)._initialize();
      if (expected==preparedVersion) { _tables(reference); _freeze(reference); }
      if (_schema(db)!=_schema(reference)) throw const JournalUnavailable();
    } finally {reference.close();}
    final marker=db.select('SELECT marker FROM vault_identity');
    if(marker.length!=1 || marker.single['marker']!=JournalVault.identity ||
      db.select('PRAGMA integrity_check').single.columnAt(0)!='ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty) throw const JournalUnavailable();
  }

  static Map<String,dynamic> _base(Database db,String stamp) {
    final limits={
      'journals':ProductSnapshotCodec.maxJournals,
      'entries':ProductSnapshotCodec.maxEntries,
      'revisions':ProductSnapshotCodec.maxRevisions,
      'attachments':ProductSnapshotCodec.maxAttachments,
      'conflict_copy_receipts':ProductSnapshotV3Codec.maxReceipts,
    };
    for(final item in limits.entries){
      if((db.select('SELECT COUNT(*) AS n FROM '+item.key).single['n'] as int)>item.value) throw const JournalUnavailable();
    }
    var size=0;
    for(final table in ['entries','revisions']){
      size+=db.select('SELECT COALESCE(SUM(length(CAST(title AS BLOB))+length(CAST(body AS BLOB))),0) AS n FROM '+table).single['n'] as int;
    }
    size+=db.select('SELECT COALESCE(SUM(length(bytes)),0) AS n FROM attachments').single['n'] as int;
    if(size>ProductSnapshotCodec.maxPayloadBytes) throw const JournalUnavailable();
    return {
      'format':ProductSnapshotV3Codec.format,'exportedAtUtc':stamp,
      'journals':db.select('SELECT * FROM journals ORDER BY id').map(JournalVault._journal).toList(),
      'entries':db.select('SELECT * FROM entries ORDER BY id').map(JournalVault._entry).toList(),
      'revisions':db.select('SELECT * FROM revisions ORDER BY entry_id,version').map(JournalVault._revision).toList(),
      'attachments':db.select('SELECT * FROM attachments ORDER BY id').map(JournalVault._attachment).toList(),
      'conflictCopyReceipts':db.select('SELECT * FROM conflict_copy_receipts ORDER BY operation_id').map((r)=><String,dynamic>{
        'operationId':r['operation_id'],'sourceEntryId':r['source_entry_id'],
        'expectedOriginalVersion':r['source_expected_version'],'competingOriginalVersion':r['source_competing_version'],
        'copyEntryId':r['copy_entry_id'],'journalId':r['journal_id'],'createdAtMs':r['created_at_ms'],
      }).toList(),
    };
  }

  static Map<String,dynamic> _prepared(Database db,Map<String,dynamic> base){
    final profile=db.select('SELECT * FROM journal_profile');
    if(profile.length!=1 || profile.single['singleton']!=1) throw const JournalUnavailable();
    final p=profile.single;
    // Bound annotation storage before decoding JSON into memory.
    final stats = db.select('SELECT COUNT(*) AS n, COALESCE(SUM(length(CAST(tags_json AS BLOB))+length(CAST(spans_json AS BLOB))),0) AS bytes FROM entry_annotations').single;
    if ((stats['n'] as int) > ProductSnapshotCodec.maxEntries + ProductSnapshotCodec.maxRevisions ||
        (stats['bytes'] as int) > ProductSnapshotCodec.maxPayloadBytes) throw const JournalUnavailable();
    return Map<String,dynamic>.from(base)
      ..['format']=ProductSnapshotV4Codec.format
      ..['legacyConflictProvenance']=p['provenance_origin']
      ..['annotations']=db.select('SELECT * FROM entry_annotations ORDER BY entry_id,version').map((r)=><String,dynamic>{
        'entryId':r['entry_id'],'version':r['version'],'mood':r['mood'],
        'tags':jsonDecode(r['tags_json'] as String),'favorite':r['favorite']==1,
        'spans':jsonDecode(r['spans_json'] as String),
      }).toList()
      ..['journalPresentation']=db.select('SELECT * FROM journal_presentation ORDER BY sort_order').map((r)=><String,dynamic>{
        'journalId':r['journal_id'],'cover':r['cover'],'order':r['sort_order'],
      }).toList()
      ..['profile']={'displayName':p['display_name'],'defaultJournalId':p['default_journal_id']};
  }

  /// Additive DDL, defaults, full base comparison, freeze and version bump
  /// commit together. A failure after commit is ambiguous: inspect, don't retry.
  static Future<void> prepareFixture({required String path,required TestVaultKey key,
    void Function(String checkpoint)? injectFailure}) async {
    final db=_open(path,key,readOnly:false);
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        _verify(db,JournalVault.schemaVersion);
        final stamp=DateTime.now().toUtc().toIso8601String();
        final before=_base(db,stamp);
        final encoded=await ProductSnapshotV3Codec().encode(before);
        encoded.fillRange(0,encoded.length,0);
        _tables(db);
        injectFailure?.call('after_metadata_tables');
        final journals=db.select('SELECT id FROM journals ORDER BY created_at_ms DESC,id');
        for(var i=0;i<journals.length;i++){
          db.execute('INSERT INTO journal_presentation(journal_id,cover,sort_order) VALUES(?,?,?)',[journals[i]['id'],'sage',i]);
        }
        // Schema 2 cannot prove whether earlier V2 receipts were absent.
        db.execute("INSERT INTO journal_profile VALUES(1,'',NULL,'legacyV2Unknown')");
        injectFailure?.call('after_metadata_defaults');
        final after=_base(db,stamp);
        if(jsonEncode(before)!=jsonEncode(after))throw const JournalUnavailable();
        final complete=await ProductSnapshotV4Codec().encode(_prepared(db,after));
        complete.fillRange(0,complete.length,0);
        _freeze(db);
        db.userVersion=preparedVersion;
        _verify(db,preparedVersion);
        injectFailure?.call('before_metadata_commit');
        db.execute('COMMIT');
      } catch(_){try{db.execute('ROLLBACK');}catch(_){} rethrow;}
      injectFailure?.call('after_metadata_commit');
    } finally {db.close();}
  }

  /// Independent read-only reopen; plaintext map in memory only.
  static Future<Map<String,dynamic>> inspectFixture({required String path,required TestVaultKey key}) async {
    final db=_open(path,key,readOnly:true);
    try {
      db.execute('BEGIN');
      try {
        _verify(db,preparedVersion);
        final snapshot=_prepared(db,_base(db,DateTime.now().toUtc().toIso8601String()));
        final encoded=await ProductSnapshotV4Codec().encode(snapshot);
        encoded.fillRange(0,encoded.length,0);
        db.execute('COMMIT');
        return snapshot;
      } catch(_){try{db.execute('ROLLBACK');}catch(_){} rethrow;}
    } finally {db.close();}
  }
}
