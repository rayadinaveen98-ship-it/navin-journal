part of 'journal_vault.dart';

/// Schema-4 disposable fixture boundary. Requires a closed schema-3 source,
/// empty private media directory and exclusive vault lease owned by caller.
/// No host/worker activation, automatic rollback, orphan adoption or cleanup.
/// Old schema-3 reader rejects schema 4; never open a parallel empty vault.
class MediaCatalogMigration {
  static const version=4;
  static const _table='media_file_manifest';
  static const _triggerPrefix='prepared_freeze_media_file_manifest_';

  static void _create(Database db){
    db.execute('''
      CREATE TABLE media_file_manifest (
        attachment_id TEXT PRIMARY KEY NOT NULL CHECK(length(attachment_id)=32),
        entry_id TEXT NOT NULL,
        live_entry_id TEXT REFERENCES entries(id) ON DELETE RESTRICT,
        manifest_json TEXT NOT NULL CHECK(length(manifest_json)<=4096),
        retired INTEGER NOT NULL DEFAULT 0 CHECK(retired IN (0,1)),
        CHECK((retired=0 AND live_entry_id IS NOT NULL AND live_entry_id=entry_id) OR
          (retired=1 AND live_entry_id IS NULL))
      ) STRICT
    ''');
  }
  static void _freeze(Database db){
    for(final op in ['INSERT','UPDATE','DELETE']){
      db.execute('CREATE TRIGGER '+_triggerPrefix+op.toLowerCase()+
        ' BEFORE '+op+' ON '+_table+
        " BEGIN SELECT RAISE(ABORT, 'Media catalog is prepared only'); END");
    }
  }
  static void _verifySchema(Database db){
    if(db.userVersion!=version)throw const JournalUnavailable();
    final reference=sqlite3.openInMemory();
    try{
      JournalVault._(reference,null)._initialize();
      MetadataMigration._tables(reference);
      MetadataMigration._freeze(reference);
      _create(reference);_freeze(reference);
      if(MetadataMigration._schema(db)!=MetadataMigration._schema(reference)){
        throw const JournalUnavailable();
      }
    }finally{reference.close();}
    final marker=db.select('SELECT marker FROM vault_identity');
    if(marker.length!=1||marker.single['marker']!=JournalVault.identity||
      db.select('PRAGMA integrity_check').single.columnAt(0)!='ok'||
      db.select('PRAGMA foreign_key_check').isNotEmpty||
      db.select('SELECT id FROM attachments LIMIT 1').isNotEmpty){
      throw const JournalUnavailable();
    }
  }
  static Future<void> _validateMetadata(Map<String,dynamic> snapshot)async{
    final bytes=await ProductSnapshotV4Codec().encode(snapshot);
    bytes.fillRange(0,bytes.length,0);
  }
  static Map<String,dynamic> _metadata(Database db,String stamp)=>
    MetadataMigration._prepared(db,MetadataMigration._base(db,stamp));

  /// Old authenticated payloads are migrated with original stable IDs,
  /// exact names/MIME and SHA-256 equivalence. No legacy rows removed until
  /// every encrypted blob is verified. All SQL changes commit together.
  /// A fault can leave encrypted stage/final files; preserve them. Never
  /// retry this operation over a nonempty directory or delete uncertain files.
  static Future<void> prepareFixture({required String path,required TestVaultKey key,
    required EncryptedMediaStore media,void Function(String checkpoint)? injectFailure})async{
    if((await media.inventory()).isNotEmpty)throw const JournalUnavailable();
    final db=MetadataMigration._open(path,key,readOnly:false);
    try{
      db.execute('BEGIN IMMEDIATE');
      try{
        MetadataMigration._verify(db,MetadataMigration.preparedVersion);
        final stamp=DateTime.now().toUtc().toIso8601String();
        final before=_metadata(db,stamp);
        await _validateMetadata(before);
        _create(db);
        for(final row in before['attachments'] as List){
          final raw=base64Decode(row['data'] as String);
          try{
            final id=MediaBlobIdentity(entryId:row['entryId'] as String,
              attachmentId:row['id'] as String,plaintextLength:raw.length);
            var offset=0;
            final manifest=await media.publish(identity:id,name:row['name'] as String,
              mime:row['mime'] as String,read:(maximum)async{
                final end=min(raw.length,offset+maximum);
                final next=Uint8List.fromList(raw.sublist(offset,end));
                offset=end;return next;
              });
            await media.verifyLegacyPlaintext(manifest.toMap(),row['sha256'] as String);
            _insert(db,manifest);
            injectFailure?.call('after_legacy_media_verified');
          }finally{raw.fillRange(0,raw.length,0);}
        }
        // Unfreeze only the legacy attachment delete trigger inside the
        // same write transaction. Every other legacy freeze remains intact.
        db.execute('DROP TRIGGER prepared_freeze_attachments_delete');
        db.execute('DELETE FROM attachments');
        db.execute("CREATE TRIGGER prepared_freeze_attachments_delete BEFORE DELETE ON attachments BEGIN SELECT RAISE(ABORT, 'Metadata vault is prepared only'); END");
        final expected=Map<String,dynamic>.from(before)..['attachments']=<dynamic>[];
        final after=_metadata(db,stamp);
        if(jsonEncode(expected)!=jsonEncode(after))throw const JournalUnavailable();
        await _validateMetadata(after);
        if(db.select('SELECT attachment_id FROM '+_table).length!=(before['attachments'] as List).length){
          throw const JournalUnavailable();
        }
        _freeze(db);db.userVersion=version;
        _verifySchema(db);
        injectFailure?.call('before_media_catalog_commit');
        db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_media_catalog_commit');
    }finally{db.close();}
  }

  static void _insert(Database db,MediaFileManifest manifest){
    final json=jsonEncode(manifest.toMap());
    if(utf8.encode(json).length>4096)throw const JournalUnavailable();
    db.execute('INSERT INTO '+_table+'(attachment_id,entry_id,live_entry_id,manifest_json) VALUES(?,?,?,?)',
      [manifest.identity.attachmentId,manifest.identity.entryId,manifest.identity.entryId,json]);
  }
  static Future<List<Map<String,Object?>>> _records(Database db,EncryptedMediaStore media,
    {required bool verifyFiles,bool includeRetired=false})async{
    final stats=db.select('SELECT COUNT(*) AS n, COALESCE(SUM(length(CAST(manifest_json AS BLOB))),0) AS bytes FROM '+_table).single;
    if((stats['n'] as int)>10000||(stats['bytes'] as int)>16*1024*1024)throw const JournalUnavailable();
    final rows=db.select('SELECT attachment_id,entry_id,live_entry_id,manifest_json,retired FROM '+_table+' ORDER BY attachment_id');
    final result=<Map<String,Object?>>[];
    for(final row in rows){
      final raw=jsonDecode(row['manifest_json'] as String) as Map<String,dynamic>;
      final record=Map<String,Object?>.from(raw);
      final manifest=await MediaFileManifest.authenticate(record,media.keys);
      if(manifest.identity.attachmentId!=row['attachment_id']||
        manifest.identity.entryId!=row['entry_id'])throw const JournalUnavailable();
      if(row['retired']==0){
        if(row['live_entry_id']!=manifest.identity.entryId)throw const JournalUnavailable();
        if(verifyFiles)await media.verify(record);
        result.add(record);
      }else if(row['retired']!=1||row['live_entry_id']!=null){throw const JournalUnavailable();}
      if(includeRetired&&row['retired']==1)result.add({...record,'retired':true});
    }
    return result;
  }
  /// Independent read-only reopen and complete verification. Returned
  /// metadata is text-only V4 projection, NOT an exportable whole archive.
  /// Manifests are separate; callers must never export this as legacy V4.
  static Future<MediaCatalogInspection> inspectFixture({required String path,
    required TestVaultKey key,required EncryptedMediaStore media,
    bool verifyFiles=true,bool includeRetired=false})async{
    final db=MetadataMigration._open(path,key,readOnly:true);
    try{
      db.execute('BEGIN');
      try{
        _verifySchema(db);
        final metadata=_metadata(db,DateTime.now().toUtc().toIso8601String());
        await _validateMetadata(metadata);
        final records=await _records(db,media,verifyFiles:verifyFiles,includeRetired:includeRetired);
        db.execute('COMMIT');
        return MediaCatalogInspection._(metadata,records);
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
    }finally{db.close();}
  }

  /// Verify a published file, then commit exactly once under entry CAS.
  /// Caller owns exclusive lease and must reconcile failed acknowledgements.
  /// Neither failed commit nor duplicate ID deletes the published blob.
  static Future<void> attachPublishedFixture({required String path,
    required TestVaultKey key,required EncryptedMediaStore media,
    required Map<String,Object?> record,required int expectedVersion,
    void Function(String checkpoint)? injectFailure})async{
    final frozen=Map<String,Object?>.of(record);
    final manifest=await MediaFileManifest.authenticate(frozen,media.keys);
    final db=MetadataMigration._open(path,key,readOnly:false);
    try{
      db.execute('BEGIN IMMEDIATE');
      try{
        _verifySchema(db);
        final rows=db.select('SELECT version,journal_id,deleted_at_ms FROM entries WHERE id=?',
          [manifest.identity.entryId]);
        if(rows.length!=1||rows.single['version']!=expectedVersion||
          rows.single['deleted_at_ms']!=null)throw const JournalConflict();
        MetadataFixtureStore._writable(db,rows.single['journal_id'] as String);
        if(db.select('SELECT attachment_id FROM '+_table+' WHERE attachment_id=?',
          [manifest.identity.attachmentId]).isNotEmpty)throw const JournalConflict();
        await media.verify(frozen);
        db.execute('DROP TRIGGER '+_triggerPrefix+'insert');
        _insert(db,manifest);
        db.execute('CREATE TRIGGER '+_triggerPrefix+'insert BEFORE INSERT ON '+_table+
          " BEGIN SELECT RAISE(ABORT, 'Media catalog is prepared only'); END");
        _verifySchema(db);
        await _records(db,media,verifyFiles:false);
        injectFailure?.call('before_media_attach_commit');
        db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_media_attach_commit');
    }finally{db.close();}
  }
}

class MediaCatalogInspection {
  MediaCatalogInspection._(this.textMetadata,this.manifests);
  final Map<String,dynamic> textMetadata;
  final List<Map<String,Object?>> manifests;
}
