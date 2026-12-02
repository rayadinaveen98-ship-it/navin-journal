part of 'journal_vault.dart';

/// Offline schema-3 fixture operations ONLY. Normal JournalVault.open remains
/// blocked. Every operation owns a short-lived handle and returns only after
/// complete V4 snapshot validation and commit. No live app activation.
class MetadataFixtureStore {
  final String path;
  final TestVaultKey key;
  final void Function(String checkpoint)? injectFailure;
  final EncryptedMediaStore? mediaFixture;
  MetadataFixtureStore({required this.path, required this.key, this.injectFailure,this.mediaFixture});

  Future<Map<String,dynamic>> read() =>
    MetadataMigration.inspectFixture(path:path,key:key);

  /// Worker projection only, deliberately not a complete archive.
  Future<Map<String,dynamic>> readProjection() async{
    final media=mediaFixture;
    if(media==null)return read();
    final inspection=await MediaCatalogMigration.inspectFixture(path:path,key:key,
      media:media,verifyFiles:false);
    return {...inspection.textMetadata,'format':'NJR-MEDIA-FIXTURE-PROJECTION-1',
      'attachments':[for(final m in inspection.manifests)
        {'id':m['attachmentId'],'entryId':m['entryId'],'name':m['name'],'mime':m['mime'],
         'length':m['length'],'sha256':m['cipherSha256'],'storage':'encrypted-file-v1'}]};
  }
  Future<Uint8List> exportV4(RecoveryKey recoveryKey) async {
    if(mediaFixture!=null)throw const JournalUnavailable();
    return ProductArchiveV4Codec().export(recoveryKey:recoveryKey,snapshot:await read());
  }
  Future<void> attachPublished({required Map<String,Object?> record,required int expectedVersion}){
    final media=mediaFixture;
    if(media==null)throw const JournalUnavailable();
    return MediaCatalogMigration.attachPublishedFixture(path:path,key:key,media:media,
      record:record,expectedVersion:expectedVersion,injectFailure:injectFailure);
  }
  /// Fixture-only import. No plaintext files; caller controls source and lease.
  Future<void> importMediaFixture({required String id,required String entryId,
    required int expectedVersion,required String name,required String mime,
    required int length,required MediaRead read}) async{
    final media=mediaFixture;
    if(media==null)throw const JournalUnavailable();
    final identity=MediaBlobIdentity(entryId:entryId,attachmentId:id,plaintextLength:length);
    MediaFileManifest.validateLabel(name,mime);
    final projection=await readProjection();
    final entries=(projection['entries'] as List).where((e)=>e['id']==entryId).toList();
    if(entries.length!=1||entries.single['version']!=expectedVersion||
      entries.single['deletedAtMs']!=null)throw const JournalConflict();
    final journals=(projection['journals'] as List).where((j)=>j['id']==entries.single['journalId']).toList();
    if(journals.length!=1||journals.single['archived']!=false||
      journals.single['deletedAtMs']!=null)throw const JournalConflict();
    // Include retired IDs in the preflight. Catalog is checked again on commit.
    final db=MetadataMigration._open(path,key,readOnly:true);
    try{
      MediaCatalogMigration._verifySchema(db);
      if(db.select('SELECT attachment_id FROM '+MediaCatalogMigration._table+
        ' WHERE attachment_id=?',[id]).isNotEmpty)throw const JournalConflict();
    }finally{db.close();}
    final manifest=await media.publish(identity:identity,name:name,mime:mime,read:read);
    await attachPublished(record:manifest.toMap(),expectedVersion:expectedVersion);
  }

  Future<VerifiedMediaReader> openMediaReaderFixture(String entryId,String id)async{
    final media=mediaFixture;
    if(media==null)throw const JournalUnavailable();
    final inspection=await MediaCatalogMigration.inspectFixture(path:path,key:key,
      media:media,verifyFiles:false);
    final entries=(inspection.textMetadata['entries'] as List).where((e)=>e['id']==entryId).toList();
    if(entries.length!=1||entries.single['deletedAtMs']!=null)throw const JournalUnavailable();
    final journals=(inspection.textMetadata['journals'] as List).where((j)=>j['id']==entries.single['journalId']).toList();
    if(journals.length!=1||journals.single['deletedAtMs']!=null)throw const JournalUnavailable();
    final matches=inspection.manifests.where((m)=>m['attachmentId']==id&&m['entryId']==entryId).toList();
    if(matches.length!=1)throw const JournalUnavailable();
    return media.openVerifiedReader(matches.single);
  }

  Future<void> streamMediaFixture({required String entryId,required String id,
    required MediaWrite sink}) async{
    final media=mediaFixture;
    if(media==null)throw const JournalUnavailable();
    final inspection=await MediaCatalogMigration.inspectFixture(path:path,key:key,
      media:media,verifyFiles:false);
    final entries=(inspection.textMetadata['entries'] as List).where((e)=>e['id']==entryId).toList();
    if(entries.length!=1||entries.single['deletedAtMs']!=null)throw const JournalUnavailable();
    final journals=(inspection.textMetadata['journals'] as List).where((j)=>j['id']==entries.single['journalId']).toList();
    if(journals.length!=1||journals.single['deletedAtMs']!=null)throw const JournalUnavailable();
    final matches=inspection.manifests.where((m)=>m['attachmentId']==id&&m['entryId']==entryId).toList();
    if(matches.length!=1)throw const JournalUnavailable();
    await media.streamVerified(matches.single,sink);
  }

  Future<List<String>> mediaInventory(){
    final media=mediaFixture;
    if(media==null)throw const JournalUnavailable();
    return media.inventory();
  }

  static Map<String,dynamic> _capture(Database db) => MetadataMigration._prepared(
    db,MetadataMigration._base(db,DateTime.now().toUtc().toIso8601String()));

  static Future<void> _validate(Map<String,dynamic> snapshot) async {
    final encoded=await ProductSnapshotV4Codec().encode(snapshot);
    encoded.fillRange(0,encoded.length,0);
  }

  Future<T> _mutate<T>(T Function(Database,Map<String,dynamic>) operation) async {
    final db=MetadataMigration._open(path,key,readOnly:false);
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        final media=mediaFixture;
        if(media==null){MetadataMigration._verify(db,MetadataMigration.preparedVersion);}
        else{MediaCatalogMigration._verifySchema(db);await MediaCatalogMigration._records(db,media,verifyFiles:false);}
        final before=_capture(db);
        await _validate(before);
        // Triggers are removed and recreated inside this SAME write
        // transaction. Other connections cannot observe an unfrozen state.
        for(final table in [...MetadataMigration._baseTables,...MetadataMigration._newTables]){
          for(final op in ['insert','update','delete']){
            db.execute('DROP TRIGGER prepared_freeze_'+table+'_'+op);
          }
        }
        if(media!=null)db.execute('DROP TRIGGER '+MediaCatalogMigration._triggerPrefix+'update');
        final result=operation(db,before);
        injectFailure?.call('after_metadata_mutation');
        await _validate(_capture(db));
        MetadataMigration._freeze(db);
        if(media==null){MetadataMigration._verify(db,MetadataMigration.preparedVersion);}
        else{
          db.execute('CREATE TRIGGER '+MediaCatalogMigration._triggerPrefix+'update BEFORE UPDATE ON '+MediaCatalogMigration._table+
            " BEGIN SELECT RAISE(ABORT, 'Media catalog is prepared only'); END");
          MediaCatalogMigration._verifySchema(db);
          await MediaCatalogMigration._records(db,media,verifyFiles:false);
        }
        injectFailure?.call('before_metadata_mutation_commit');
        db.execute('COMMIT');
        return result;
      } catch(_){
        try{db.execute('ROLLBACK');}catch(_){/* reopen to reconcile */}
        rethrow;
      }
    } finally {db.close();}
  }

  static void _writable(Database db,String id) {
    final rows=db.select('SELECT archived,deleted_at_ms FROM journals WHERE id=?',[id]);
    if(rows.length!=1 || rows.single['archived']!=0 || rows.single['deleted_at_ms']!=null) {
      throw const JournalUnavailable();
    }
  }

  static Map<String,dynamic> _annotation(Map<String,dynamic> snapshot,String id,int version) {
    final rows=(snapshot['annotations'] as List).where((r)=>r['entryId']==id && r['version']==version);
    if(rows.isNotEmpty)return Map<String,dynamic>.from(rows.single as Map);
    return {'entryId':id,'version':version,'mood':null,'tags':<dynamic>[],
      'favorite':false,'spans':<dynamic>[]};
  }

  /// Explicit whole-entry update. The caller supplies the complete annotation
  /// for the resulting body. Never infer formatting offsets from changed text.
  /// Stale versions reject; previous metadata stays attached to old version.
  Future<int> editEntry({
    required String entryId, required int expectedVersion,
    required String title, required String body, required int? eventAtMs,
    required String? mood, required List<String> tags,
    required bool favorite, required List<Map<String,dynamic>> spans,
  }) {
    JournalVault._checkText(title,body);
    // Freeze caller data synchronously before any await.
    final encoded=jsonEncode({'mood':mood,'tags':tags,'favorite':favorite,'spans':spans});
    if(utf8.encode(encoded).length>ProductSnapshotCodec.maxPayloadBytes)throw const JournalUnavailable();
    final proposed=jsonDecode(encoded) as Map<String,dynamic>;
    return _mutate((db,before){
      final rows=db.select('SELECT * FROM entries WHERE id=?',[entryId]);
      if(rows.length!=1 || rows.single['deleted_at_ms']!=null)throw const JournalUnavailable();
      final old=rows.single;
      if(old['version']!=expectedVersion)throw const JournalConflict();
      _writable(db,old['journal_id'] as String);
      final previous=_annotation(before,entryId,expectedVersion);
      final unchanged=['mood','tags','favorite','spans'].every((field)=>
        jsonEncode(previous[field])==jsonEncode(proposed[field]));
      if(unchanged && old['title']==title && old['body']==body && old['event_at_ms']==eventAtMs) {
        return expectedVersion;
      }
      final next=expectedVersion+1;
      db.execute('''INSERT INTO revisions(entry_id,version,journal_id,title,body,event_at_ms,updated_at_ms)
        VALUES(?,?,?,?,?,?,?)''',[entryId,expectedVersion,old['journal_id'],old['title'],
        old['body'],old['event_at_ms'],old['updated_at_ms']]);
      injectFailure?.call('after_metadata_revision');
      db.execute('''UPDATE entries SET title=?,body=?,event_at_ms=?,updated_at_ms=?,version=?
        WHERE id=? AND version=? AND deleted_at_ms IS NULL''',
        [title,body,eventAtMs,max(JournalVault._now(),old['updated_at_ms'] as int),next,entryId,expectedVersion]);
      if(db.updatedRows!=1)throw const JournalConflict();
      // Sparse default entries need no annotation row.
      if(proposed['mood']!=null || (proposed['tags'] as List).isNotEmpty ||
          proposed['favorite']==true || (proposed['spans'] as List).isNotEmpty){
        db.execute('''INSERT INTO entry_annotations(entry_id,version,mood,tags_json,favorite,spans_json)
          VALUES(?,?,?,?,?,?)''',[entryId,next,proposed['mood'],jsonEncode(proposed['tags']),
          proposed['favorite']==true?1:0,jsonEncode(proposed['spans'])]);
      }
      return next;
    });
  }

  /// Profile CAS compares both existing fields. Default must be writable.
  Future<void> updateProfile({
    required String expectedName, required String? expectedDefault,
    required String name, required String? defaultJournalId,
  }) => _mutate((db,before){
    final current=before['profile'] as Map;
    if(current['displayName']!=expectedName || current['defaultJournalId']!=expectedDefault) {
      throw const JournalConflict();
    }
    if(defaultJournalId!=null)_writable(db,defaultJournalId);
    db.execute('UPDATE journal_profile SET display_name=?,default_journal_id=? WHERE singleton=1',
      [name,defaultJournalId]);
  });

  Future<void> updateCover({required String journalId,required String expectedCover,required String cover}) =>
    _mutate((db,before){
      _writable(db,journalId);
      db.execute('UPDATE journal_presentation SET cover=? WHERE journal_id=? AND cover=?',
        [cover,journalId,expectedCover]);
      if(db.updatedRows!=1)throw const JournalConflict();
    });

  /// Exact complete order, including archived and trashed journals. Delete
  /// and recreate presentation rows inside one transaction to avoid unique
  /// rank collisions. Cover values are carried unchanged.
  Future<void> reorder({required List<String> expectedOrder,required List<String> newOrder}){
    final expected=List<String>.of(expectedOrder);
    final desired=List<String>.of(newOrder);
    return _mutate((db,before){
      final presentation=before['journalPresentation'] as List;
      final current=presentation.map((r)=>r['journalId'] as String).toList();
      if(jsonEncode(current)!=jsonEncode(expected))throw const JournalConflict();
      if(desired.length!=current.length || desired.toSet().length!=current.length ||
          !desired.toSet().containsAll(current))throw const JournalUnavailable();
      final covers={for(final r in presentation)r['journalId']:r['cover']};
      db.execute('DELETE FROM journal_presentation');
      for(var i=0;i<desired.length;i++){
        db.execute('INSERT INTO journal_presentation(journal_id,cover,sort_order) VALUES(?,?,?)',
          [desired[i],covers[desired[i]],i]);
      }
    });
  }

  static void _putAnnotation(Database db,String id,int version,Map<String,dynamic> data) {
    if(data['mood']==null && (data['tags'] as List).isEmpty &&
        data['favorite']==false && (data['spans'] as List).isEmpty)return;
    db.execute('''INSERT INTO entry_annotations(entry_id,version,mood,tags_json,favorite,spans_json)
      VALUES(?,?,?,?,?,?)''',[id,version,data['mood'],jsonEncode(data['tags']),
      data['favorite']==true?1:0,jsonEncode(data['spans'])]);
  }
  static Map<String,dynamic> _input(String? mood,List<String> tags,bool favorite,List<Map<String,dynamic>> spans) {
    if(tags.length>ProductSnapshotV4Codec.maxTags || spans.length>ProductSnapshotV4Codec.maxSpans) {
      throw const JournalUnavailable();
    }
    final raw=jsonEncode({'mood':mood,'tags':tags,'favorite':favorite,'spans':spans});
    if(utf8.encode(raw).length>ProductSnapshotCodec.maxPayloadBytes)throw const JournalUnavailable();
    return jsonDecode(raw) as Map<String,dynamic>;
  }
  static void _checkId(String id) {
    if(!RegExp(r'^[a-f0-9]{32}$').hasMatch(id))throw const JournalUnavailable();
  }
  static Row _entryRow(Database db,String id,int expected) {
    final rows=db.select('SELECT * FROM entries WHERE id=?',[id]);
    if(rows.length!=1)throw const JournalUnavailable();
    if(rows.single['version']!=expected)throw const JournalConflict();
    return rows.single;
  }
  void _revise(Database db,Row old) {
    db.execute('''INSERT INTO revisions(entry_id,version,journal_id,title,body,event_at_ms,updated_at_ms)
      VALUES(?,?,?,?,?,?,?)''',[old['id'],old['version'],old['journal_id'],old['title'],
      old['body'],old['event_at_ms'],old['updated_at_ms']]);
    injectFailure?.call('after_metadata_revision');
  }

  /// Caller retains an opaque ID before the first request. A duplicate ID
  /// is refused, never replaced. On unknown ACK read by this same ID.
  Future<void> createEntry({
    required String entryId,required String journalId,required String title,
    required String body,required int? eventAtMs,required String? mood,
    required List<String> tags,required bool favorite,required List<Map<String,dynamic>> spans,
  }) {
    _checkId(entryId);
    JournalVault._checkText(title,body);
    final data=_input(mood,tags,favorite,spans);
    return _mutate((db,before){
      _writable(db,journalId);
      if(db.select('SELECT id FROM entries WHERE id=?',[entryId]).isNotEmpty)throw const JournalConflict();
      final now=JournalVault._now();
      db.execute('''INSERT INTO entries(id,journal_id,title,body,created_at_ms,updated_at_ms,event_at_ms,version,deleted_at_ms)
        VALUES(?,?,?,?,?,?,?,1,NULL)''',[entryId,journalId,title,body,now,now,eventAtMs]);
      _putAnnotation(db,entryId,1,data);
    });
  }

  /// Moving/trashing/restoring copies the exact current annotation to the
  /// next version. Historical restore copies the selected version instead.
  /// Media and conflict receipts stay attached to original entry identity.
  Future<int> changeEntry({
    required String entryId,required int expectedVersion,required String operation,
    String? destinationJournalId,int? revision,
  }) => _mutate((db,before){
    final old=_entryRow(db,entryId,expectedVersion);
    final source=old['journal_id'] as String;
    final deleted=old['deleted_at_ms'] as int?;
    var target=source;
    var title=old['title'] as String;
    var body=old['body'] as String;
    var event=old['event_at_ms'] as int?;
    var tombstone=deleted;
    var annotation=_annotation(before,entryId,expectedVersion);
    final now=max(JournalVault._now(),old['updated_at_ms'] as int);
    if(operation=='restore'){
      if(deleted==null)throw const JournalUnavailable();
      target=destinationJournalId??source;
      _writable(db,target);
      tombstone=null;
    } else {
      if(deleted!=null)throw const JournalUnavailable();
      _writable(db,source);
      if(operation=='move'){
        if(destinationJournalId==null || destinationJournalId==source)throw const JournalUnavailable();
        target=destinationJournalId;
        _writable(db,target);
      }else if(operation=='trash'){
        tombstone=max(now,old['created_at_ms'] as int);
      }else if(operation=='restore_revision'){
        final rows=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[entryId,revision]);
        if(rows.length!=1)throw const JournalUnavailable();
        final historical=rows.single;
        title=historical['title'] as String;
        body=historical['body'] as String;
        event=historical['event_at_ms'] as int?;
        annotation=_annotation(before,entryId,revision!);
      }else{throw const JournalUnavailable();}
    }
    _revise(db,old);
    final next=expectedVersion+1;
    db.execute('''UPDATE entries SET journal_id=?,title=?,body=?,event_at_ms=?,updated_at_ms=?,version=?,deleted_at_ms=?
      WHERE id=? AND version=?''',[target,title,body,event,now,next,tombstone,entryId,expectedVersion]);
    if(db.updatedRows!=1)throw const JournalConflict();
    _putAnnotation(db,entryId,next,annotation);
    return next;
  });

  Future<void> createJournal({required String journalId,required String name,required String cover}) {
    _checkId(journalId);
    final clean=JournalVault._name(name);
    return _mutate((db,before){
      if(db.select('SELECT id FROM journals WHERE id=?',[journalId]).isNotEmpty)throw const JournalConflict();
      final order=db.select('SELECT COALESCE(MAX(sort_order),-1)+1 AS n FROM journal_presentation').single['n'] as int;
      if(order>=ProductSnapshotCodec.maxJournals)throw const JournalUnavailable();
      db.execute('INSERT INTO journals(id,name,archived,created_at_ms) VALUES(?,?,0,?)',
        [journalId,clean,JournalVault._now()]);
      db.execute('INSERT INTO journal_presentation(journal_id,cover,sort_order) VALUES(?,?,?)',[journalId,cover,order]);
    });
  }

  /// Compare existing identity and state. Clear default atomically when
  /// archive/trash makes it unwritable. Never remove presentation on Trash.
  Future<void> changeJournal({
    required String journalId,required String expectedName,required bool expectedArchived,
    required int? expectedDeletedAtMs,required String operation,String? name,
  }) => _mutate((db,before){
    final rows=db.select('SELECT * FROM journals WHERE id=?',[journalId]);
    if(rows.length!=1)throw const JournalUnavailable();
    final row=rows.single;
    if(row['name']!=expectedName || (row['archived']==1)!=expectedArchived ||
        row['deleted_at_ms']!=expectedDeletedAtMs)throw const JournalConflict();
    if(operation=='restore'){
      if(expectedDeletedAtMs==null)throw const JournalUnavailable();
      db.execute('UPDATE journals SET deleted_at_ms=NULL WHERE id=?',[journalId]);
      return;
    }
    if(expectedDeletedAtMs!=null)throw const JournalUnavailable();
    if(operation=='rename'){
      if(name==null)throw const JournalUnavailable();
      db.execute('UPDATE journals SET name=? WHERE id=?',[JournalVault._name(name),journalId]);
      return;
    }
    if(operation=='unarchive'){
      db.execute('UPDATE journals SET archived=0 WHERE id=?',[journalId]);
      return;
    }
    if(operation!='archive' && operation!='trash')throw const JournalUnavailable();
    if(!expectedArchived){
      final others=db.select('SELECT COUNT(*) AS n FROM journals WHERE archived=0 AND deleted_at_ms IS NULL AND id<>?',[journalId]).single['n'] as int;
      if(others==0)throw const JournalUnavailable();
    }
    if(operation=='archive'){
      db.execute('UPDATE journals SET archived=1 WHERE id=?',[journalId]);
    }else{
      db.execute('UPDATE journals SET deleted_at_ms=? WHERE id=?',
        [max(JournalVault._now(),row['created_at_ms'] as int),journalId]);
    }
    db.execute('UPDATE journal_profile SET default_journal_id=NULL WHERE default_journal_id=?',[journalId]);
  });

  /// Logical permanent deletion only, never a physical flash-erasure claim.
  /// Preserve every receipt and unrelated historical reference; refuse when
  /// deletion would require removing another page's provenance.
  static void _deletePage(Database db,String id){
    if(db.select('SELECT operation_id FROM conflict_copy_receipts WHERE source_entry_id=? OR copy_entry_id=?',[id,id]).isNotEmpty){
      throw const JournalConflict();
    }
    if(db.userVersion==MediaCatalogMigration.version){
      db.execute('UPDATE '+MediaCatalogMigration._table+' SET retired=1,live_entry_id=NULL WHERE entry_id=? AND retired=0',[id]);
    }
    db.execute('DELETE FROM entry_annotations WHERE entry_id=?',[id]);
    db.execute('DELETE FROM attachments WHERE entry_id=?',[id]);
    db.execute('DELETE FROM revisions WHERE entry_id=?',[id]);
    db.execute('DELETE FROM entries WHERE id=?',[id]);
    if(db.updatedRows!=1)throw const JournalConflict();
  }
  Future<void> purgePage({required String entryId,required int expectedVersion,required int expectedDeletedAtMs}) =>
    _mutate((db,before){
      final row=_entryRow(db,entryId,expectedVersion);
      if(row['deleted_at_ms']!=expectedDeletedAtMs)throw const JournalConflict();
      _deletePage(db,entryId);
      injectFailure?.call('after_purge_page');
    });

  /// Confirm the exact trash journal AND complete membership/version set.
  /// A moved page's historical revision may still reference this journal.
  Future<void> purgeJournal({required String journalId,required int expectedDeletedAtMs,
    required Map<String,int> expectedVersions}) {
    final expected=Map<String,int>.of(expectedVersions);
    return _mutate((db,before){
      final journals=db.select('SELECT * FROM journals WHERE id=?',[journalId]);
      if(journals.length!=1||journals.single['deleted_at_ms']!=expectedDeletedAtMs)throw const JournalConflict();
      final rows=db.select('SELECT id,version FROM entries WHERE journal_id=?',[journalId]);
      if(rows.length!=expected.length||rows.any((r)=>expected[r['id']]!=r['version']))throw const JournalConflict();
      if(db.select('SELECT r.entry_id FROM revisions r JOIN entries e ON e.id=r.entry_id WHERE r.journal_id=? AND e.journal_id<>?',[journalId,journalId]).isNotEmpty||
        db.select('SELECT operation_id FROM conflict_copy_receipts WHERE journal_id=?',[journalId]).isNotEmpty){
        throw const JournalConflict();
      }
      for(final row in rows){_deletePage(db,row['id'] as String);}
      db.execute('DELETE FROM journal_presentation WHERE journal_id=?',[journalId]);
      db.execute('DELETE FROM journals WHERE id=?',[journalId]);
      if(db.updatedRows!=1)throw const JournalConflict();
      // Preserve order, compact holes in ascending order to avoid collisions.
      final order=db.select('SELECT journal_id,sort_order FROM journal_presentation ORDER BY sort_order');
      for(var i=0;i<order.length;i++){
        if(order[i]['sort_order']!=i)db.execute('UPDATE journal_presentation SET sort_order=? WHERE journal_id=?',[i,order[i]['journal_id']]);
      }
      injectFailure?.call('after_purge_journal');
    });
  }

  Future<void> removeMedia({required String entryId,required int expectedVersion,
    required String id,required String expectedDigest})=>_mutate((db,before){
      final row=_entryRow(db,entryId,expectedVersion);
      if(row['deleted_at_ms']!=null)throw const JournalConflict();
      _writable(db,row['journal_id'] as String);
      if(mediaFixture==null){
        db.execute('DELETE FROM attachments WHERE id=? AND entry_id=? AND sha256=?',[id,entryId,expectedDigest]);
      }else{
        final rows=db.select('SELECT manifest_json FROM '+MediaCatalogMigration._table+' WHERE attachment_id=? AND entry_id=? AND retired=0',[id,entryId]);
        if(rows.length!=1)throw const JournalConflict();
        final manifest=jsonDecode(rows.single['manifest_json'] as String) as Map;
        if(manifest['cipherSha256']!=expectedDigest)throw const JournalConflict();
        db.execute('UPDATE '+MediaCatalogMigration._table+' SET retired=1,live_entry_id=NULL WHERE attachment_id=? AND entry_id=? AND retired=0',[id,entryId]);
      }
      if(db.updatedRows!=1)throw const JournalConflict();
    });

  /// Attach bytes to a saved entry identity, not a historical text revision.
  /// Stable caller-supplied ID rejects duplicate insertion; no overwrite.
  Future<void> attachMedia({required String id,required String entryId,
    required int expectedVersion,required String name,required String mime,
    required Uint8List bytes}) async {
    if(mediaFixture!=null)throw const JournalUnavailable();
    _checkId(id);
    const allowed={'image/jpeg','image/png','audio/mpeg','audio/mp4','audio/wav','audio/x-wav','audio/ogg','audio/aac'};
    if(!allowed.contains(mime)||bytes.isEmpty||bytes.length>ProductSnapshotCodec.maxMediaBytes||
      name.trim().isEmpty||name=='..'||name=='.'||name.contains('/')||name.contains('\\')||
      name.runes.length>160||name.runes.any((r)=>r<32||r==127))throw ArgumentError('Unsupported media');
    final owned=Uint8List.fromList(bytes);
    try{
      final digest=base64Encode((await Sha256().hash(owned)).bytes);
      await _mutate((db,before){
        final row=_entryRow(db,entryId,expectedVersion);
        if(row['deleted_at_ms']!=null)throw const JournalUnavailable();
        _writable(db,row['journal_id'] as String);
        if(db.select('SELECT id FROM attachments WHERE id=?',[id]).isNotEmpty)throw const JournalConflict();
        if((before['attachments'] as List).length>=ProductSnapshotCodec.maxAttachments)throw const JournalUnavailable();
        db.execute('INSERT INTO attachments(id,entry_id,name,mime,bytes,sha256) VALUES(?,?,?,?,?,?)',
          [id,entryId,name,mime,owned,digest]);
      });
    }finally{owned.fillRange(0,owned.length,0);}
  }

  /// Preserve an explicitly supplied losing draft only after checking the
  /// exact competing version. One durable operation receipt, same transaction.
  /// Retries verify the already-created copy; they never create a second one.
  Future<String> preserveConflictCopy({
    required String operationId,required String sourceEntryId,required String journalId,
    required int expectedOriginalVersion,required int competingVersion,
    required String title,required String body,required int? eventAtMs,
    required String? mood,required List<String> tags,required bool favorite,
    required List<Map<String,dynamic>> spans,
  }) {
    if(!RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(operationId) ||
        expectedOriginalVersion<1 || competingVersion<=expectedOriginalVersion)throw const JournalConflict();
    JournalVault._checkText(title,body);
    final annotation=_input(mood,tags,favorite,spans);
    return _mutate((db,before){
      final receipts=db.select('SELECT * FROM conflict_copy_receipts WHERE operation_id=?',[operationId]);
      if(receipts.isNotEmpty){
        final receipt=receipts.single;
        if(receipt['source_entry_id']!=sourceEntryId || receipt['journal_id']!=journalId ||
            receipt['source_expected_version']!=expectedOriginalVersion ||
            receipt['source_competing_version']!=competingVersion)throw const JournalConflict();
        final copyId=receipt['copy_entry_id'] as String;
        final copy=_entryRow(db,copyId,1);
        final data=_annotation(before,copyId,1);
        if(copy['deleted_at_ms']!=null || copy['journal_id']!=journalId ||
            copy['title']!=title || copy['body']!=body || copy['event_at_ms']!=eventAtMs ||
            !['mood','tags','favorite','spans'].every((f)=>jsonEncode(data[f])==jsonEncode(annotation[f]))) {
          throw const JournalConflict();
        }
        return copyId;
      }
      final source=_entryRow(db,sourceEntryId,competingVersion);
      if(source['journal_id']!=journalId || source['deleted_at_ms']!=null)throw const JournalUnavailable();
      _writable(db,journalId);
      final copyId=JournalVault._id();
      final now=max(JournalVault._now(),source['created_at_ms'] as int);
      db.execute('''INSERT INTO entries(id,journal_id,title,body,created_at_ms,updated_at_ms,event_at_ms,version,deleted_at_ms)
        VALUES(?,?,?,?,?,?,?,1,NULL)''',[copyId,journalId,title,body,now,now,eventAtMs]);
      _putAnnotation(db,copyId,1,annotation);
      injectFailure?.call('after_metadata_conflict_copy');
      db.execute('''INSERT INTO conflict_copy_receipts(operation_id,source_entry_id,source_expected_version,
        source_competing_version,copy_entry_id,journal_id,created_at_ms) VALUES(?,?,?,?,?,?,?)''',
        [operationId,sourceEntryId,expectedOriginalVersion,competingVersion,copyId,journalId,now]);
      return copyId;
    });
  }
}
