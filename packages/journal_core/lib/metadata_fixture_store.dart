part of 'journal_vault.dart';

/// Offline schema-3 fixture operations ONLY. Normal JournalVault.open remains
/// blocked. Every operation owns a short-lived handle and returns only after
/// complete V4 snapshot validation and commit. No live app activation.
class MetadataFixtureStore {
  final String path;
  final TestVaultKey key;
  final void Function(String checkpoint)? injectFailure;
  MetadataFixtureStore({required this.path, required this.key, this.injectFailure});

  Future<Map<String,dynamic>> read() =>
    MetadataMigration.inspectFixture(path:path,key:key);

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
        MetadataMigration._verify(db,MetadataMigration.preparedVersion);
        final before=_capture(db);
        await _validate(before);
        // Triggers are removed and recreated inside this SAME write
        // transaction. Other connections cannot observe an unfrozen state.
        for(final table in [...MetadataMigration._baseTables,...MetadataMigration._newTables]){
          for(final op in ['insert','update','delete']){
            db.execute('DROP TRIGGER prepared_freeze_'+table+'_'+op);
          }
        }
        final result=operation(db,before);
        injectFailure?.call('after_metadata_mutation');
        await _validate(_capture(db));
        MetadataMigration._freeze(db);
        MetadataMigration._verify(db,MetadataMigration.preparedVersion);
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
}
