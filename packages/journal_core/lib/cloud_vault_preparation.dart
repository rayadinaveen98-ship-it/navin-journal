part of 'journal_vault.dart';

/// R07-D3b1: isolated schema-5 QA vault preparation, never a live migration.
/// Same database as actual journal records, but deliberately frozen until
/// typed mutation, atomic local capture and archive compatibility are ready.
/// Caller owns exclusive vault lease; no real account enrollment implied.
class CloudVaultPreparation {
  static const version=5;
  static const _ddl=[
    'CREATE TABLE cloud_identity (singleton INTEGER PRIMARY KEY CHECK(singleton=1), vault TEXT NOT NULL, epoch INTEGER NOT NULL CHECK(epoch>=1)) STRICT',
    'CREATE TABLE cloud_checkpoint (singleton INTEGER PRIMARY KEY CHECK(singleton=1), cursor INTEGER NOT NULL CHECK(cursor BETWEEN 0 AND 4096), head INTEGER NOT NULL CHECK(head BETWEEN cursor AND 4096)) STRICT',
    'CREATE TABLE cloud_entry_map (target_id TEXT PRIMARY KEY NOT NULL CHECK(length(target_id)=32), entry_id TEXT NOT NULL UNIQUE REFERENCES entries(id) ON DELETE RESTRICT, local_version INTEGER NOT NULL CHECK(local_version>=1), remote_revision INTEGER NOT NULL CHECK(remote_revision>=0)) STRICT',
    'CREATE TABLE cloud_inbox_receipt (sequence INTEGER PRIMARY KEY CHECK(sequence BETWEEN 1 AND 4096), head INTEGER NOT NULL CHECK(head BETWEEN sequence AND 4096), operation_id TEXT NOT NULL UNIQUE, digest TEXT NOT NULL, target_id TEXT NOT NULL, revision INTEGER NOT NULL CHECK(revision>=1), wire TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN (\'applied\',\'ownEcho\'))) STRICT',
    'CREATE TABLE cloud_inbox_blocked (singleton INTEGER PRIMARY KEY CHECK(singleton=1), sequence INTEGER NOT NULL, head INTEGER NOT NULL, operation_id TEXT NOT NULL, digest TEXT NOT NULL, wire TEXT NOT NULL) STRICT',
    'CREATE TABLE cloud_local_capture (operation_id TEXT PRIMARY KEY NOT NULL, target_id TEXT NOT NULL REFERENCES cloud_entry_map(target_id) ON DELETE RESTRICT, local_version INTEGER NOT NULL CHECK(local_version>=2), base_revision INTEGER NOT NULL CHECK(base_revision BETWEEN 0 AND 2147483646), digest TEXT NOT NULL, wire TEXT NOT NULL, attempts INTEGER NOT NULL DEFAULT 0 CHECK(attempts BETWEEN 0 AND 5), dispatch_state TEXT NOT NULL DEFAULT \'pending\' CHECK(dispatch_state IN (\'pending\',\'uncertain\',\'confirmed\',\'conflict\',\'paused\')), remote_sequence INTEGER CHECK(remote_sequence BETWEEN 1 AND 4096), UNIQUE(target_id,local_version), UNIQUE(target_id,base_revision)) STRICT',
    'CREATE TABLE cloud_retired_capture (operation_id TEXT PRIMARY KEY NOT NULL, target_id TEXT NOT NULL REFERENCES cloud_entry_map(target_id) ON DELETE RESTRICT, local_version INTEGER NOT NULL, base_revision INTEGER NOT NULL, digest TEXT NOT NULL, wire TEXT NOT NULL, conflict_digest TEXT NOT NULL, conflict_sequence INTEGER NOT NULL REFERENCES cloud_inbox_receipt(sequence) ON DELETE RESTRICT) STRICT',
  ];
  static const _names=['cloud_identity','cloud_checkpoint','cloud_entry_map','cloud_inbox_receipt','cloud_inbox_blocked','cloud_local_capture','cloud_retired_capture'];
  static bool _id(String value)=>value.length==32&&RegExp(r'^[a-f0-9]{32}$').hasMatch(value);
  static void _freezeOne(Database db,String table,String op){
    db.execute('CREATE TRIGGER cloud_freeze_'+table+'_'+op.toLowerCase()+
      ' BEFORE '+op+' ON '+table+
      " BEGIN SELECT RAISE(ABORT, 'Cloud vault is prepared only'); END");
  }
  static void _create(Database db){
    for(final sql in _ddl){db.execute(sql);}
    for(final table in _names){
      for(final op in ['INSERT','UPDATE','DELETE']){_freezeOne(db,table,op);}
    }
  }
  static void _initial(Database db,String vault,int epoch,Map<String,String> targets){
    const tables=['cloud_identity','cloud_checkpoint','cloud_entry_map'];
    for(final table in tables){db.execute('DROP TRIGGER cloud_freeze_'+table+'_insert');}
    db.execute('INSERT INTO cloud_identity VALUES(1,?,?)',[vault,epoch]);
    db.execute('INSERT INTO cloud_checkpoint VALUES(1,0,0)');
    for(final pair in targets.entries){
      final rows=db.select('SELECT version,journal_id,deleted_at_ms FROM entries WHERE id=?',[pair.value]);
      if(rows.length!=1||rows.single['deleted_at_ms']!=null)throw const JournalUnavailable();
      MetadataFixtureStore._writable(db,rows.single['journal_id'] as String);
      db.execute('INSERT INTO cloud_entry_map VALUES(?,?,?,0)',
        [pair.key,pair.value,rows.single['version']]);
    }
    for(final table in tables){_freezeOne(db,table,'INSERT');}
  }
  static void _verify(Database db,String vault,int epoch){
    if(db.userVersion!=version)throw const JournalUnavailable();
    final reference=sqlite3.openInMemory();
    try{
      JournalVault._(reference,null)._initialize();
      MetadataMigration._tables(reference);MetadataMigration._freeze(reference);
      MediaCatalogMigration._create(reference);MediaCatalogMigration._freeze(reference);
      _create(reference);
      if(MetadataMigration._schema(db)!=MetadataMigration._schema(reference)){
        throw const JournalUnavailable();
      }
    }finally{reference.close();}
    final identity=db.select('SELECT * FROM cloud_identity');
    final marker=db.select('SELECT marker FROM vault_identity');
    final checkpoint=db.select('SELECT * FROM cloud_checkpoint');
    if(identity.length!=1||identity.single['singleton']!=1||
      identity.single['vault']!=vault||identity.single['epoch']!=epoch||
      marker.length!=1||marker.single['marker']!=JournalVault.identity||
      checkpoint.length!=1||checkpoint.single['singleton']!=1||
      db.select('PRAGMA integrity_check').single.columnAt(0)!='ok'||
      db.select('PRAGMA foreign_key_check').isNotEmpty||
      db.select('SELECT id FROM attachments LIMIT 1').isNotEmpty){
      throw const JournalUnavailable();
    }
    final cursor=checkpoint.single['cursor'] as int,head=checkpoint.single['head'] as int;
    final stats=db.select('SELECT COUNT(*) AS n,COALESCE(MIN(sequence),0) AS first,COALESCE(MAX(sequence),0) AS last,COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_inbox_receipt').single;
    if(cursor<0||head<cursor||head>4096||stats['n']!=cursor||
      stats['first']!=(cursor==0?0:1)||stats['last']!=cursor||
      (stats['bytes'] as int)>16*1024*1024||
      (cursor==0?head!=0:db.select('SELECT head FROM cloud_inbox_receipt WHERE sequence=?',[cursor]).single['head']!=head)){
      throw const JournalUnavailable();
    }
    final blocked=db.select('SELECT sequence,head,length(CAST(wire AS BLOB)) AS bytes FROM cloud_inbox_blocked');
    if(blocked.length>1||(blocked.isNotEmpty&&(blocked.single['sequence']!=cursor+1||
      (blocked.single['head'] as int)<max(head,cursor+1)||(blocked.single['head'] as int)>4096||
      (blocked.single['bytes'] as int)>CloudOperationCodec.maxWireBytes))){
      throw const JournalUnavailable();
    }
    final captures=db.select('SELECT COUNT(*) AS n,COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_local_capture').single;
    if((captures['n'] as int)>4096||
      (captures['bytes'] as int)>16*1024*1024)throw const JournalUnavailable();
    final pending=db.select('SELECT operation_id,target_id,local_version,base_revision,digest,attempts,dispatch_state,remote_sequence,length(CAST(wire AS BLOB)) AS bytes FROM cloud_local_capture');
    for(final row in pending){
      final map=db.select('SELECT local_version,remote_revision FROM cloud_entry_map WHERE target_id=?',[row['target_id']]);
      if(!_id(row['operation_id'] as String)||!cloudDigestValid(row['digest'] as String)||
        (row['bytes'] as int)<1||(row['bytes'] as int)>CloudOperationCodec.maxWireBytes||
        ((row['dispatch_state']=='confirmed')!=(row['remote_sequence']!=null))||
        (row['remote_sequence']!=null&&(row['remote_sequence'] as int)<=cursor)||
        map.length!=1||(map.single['local_version'] as int)<(row['local_version'] as int)||
        (map.single['remote_revision'] as int)>(row['base_revision'] as int)||
        db.select('SELECT sequence FROM cloud_inbox_receipt WHERE operation_id=?',[row['operation_id']]).isNotEmpty){
        throw const JournalUnavailable();
      }
    }
    final retired=db.select('SELECT COUNT(*) AS n,COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_retired_capture').single;
    if((retired['n'] as int)>4096||(retired['bytes'] as int)>16*1024*1024||
      db.select('SELECT r.operation_id FROM cloud_retired_capture r LEFT JOIN cloud_inbox_receipt i ON i.sequence=r.conflict_sequence WHERE i.sequence IS NULL OR i.digest!=r.conflict_digest OR i.target_id!=r.target_id OR EXISTS(SELECT 1 FROM cloud_local_capture c WHERE c.operation_id=r.operation_id) OR EXISTS(SELECT 1 FROM cloud_inbox_receipt j WHERE j.operation_id=r.operation_id) LIMIT 1').isNotEmpty){
      throw const JournalUnavailable();
    }
    for(final row in db.select('SELECT operation_id,digest,conflict_digest,local_version,base_revision,length(CAST(wire AS BLOB)) AS bytes FROM cloud_retired_capture')){
      if(!_id(row['operation_id'] as String)||!cloudDigestValid(row['digest'] as String)||
        !cloudDigestValid(row['conflict_digest'] as String)||(row['local_version'] as int)<2||
        (row['base_revision'] as int)<0||(row['bytes'] as int)<1||
        (row['bytes'] as int)>CloudOperationCodec.maxWireBytes)throw const JournalUnavailable();
    }
    final count=db.select('SELECT COUNT(*) AS n FROM cloud_entry_map').single['n'] as int;
    if(count<1||count>ProductSnapshotCodec.maxEntries)throw const JournalUnavailable();
    final mappings=db.select('SELECT * FROM cloud_entry_map');
    // No routing ID may equal ANY local entry ID, mapped or unmapped.
    for(final row in mappings){
      final target=row['target_id'] as String,entryId=row['entry_id'] as String;
      if(!_id(target)||!_id(entryId)||(row['remote_revision'] as int)>0x7fffffff||
        db.select('SELECT id FROM entries WHERE id=?',[target]).isNotEmpty){
        throw const JournalUnavailable();
      }
      final entry=db.select('SELECT version,journal_id,deleted_at_ms FROM entries WHERE id=?',[entryId]);
      if(entry.length!=1||entry.single['version']!=row['local_version']||
        entry.single['deleted_at_ms']!=null)throw const JournalUnavailable();
      MetadataFixtureStore._writable(db,entry.single['journal_id'] as String);
      final remote=db.select('SELECT COALESCE(MAX(revision),0) AS r FROM cloud_inbox_receipt WHERE target_id=?',[target]).single['r'];
      if(remote!=row['remote_revision'])throw const JournalUnavailable();
      final chain=db.select('SELECT local_version,base_revision,dispatch_state,attempts,remote_sequence FROM cloud_local_capture WHERE target_id=? ORDER BY local_version',[target]);
      if(chain.length>64)throw const JournalUnavailable();
      for(var i=0;i<chain.length;i++){
        final item=chain[i];
        if(item['local_version']!=(row['local_version'] as int)-chain.length+1+i||
          item['base_revision']!=(row['remote_revision'] as int)+i||
          (i>0&&(item['dispatch_state']!='pending'||item['attempts']!=0||item['remote_sequence']!=null))){
          throw const JournalUnavailable();
        }
      }
    }
  }

  /// Closed, disposable schema-4 input only. Every target is explicitly
  /// supplied, independently generated and initially remote revision zero.
  /// Real remote bootstrap, account binding and local capture are pending.
  static Future<void> prepareFixture({required String path,required TestVaultKey key,
    required EncryptedMediaStore media,required String vault,required int epoch,
    required Map<String,String> targets,void Function(String)? injectFailure})async{
    final frozen=Map<String,String>.of(targets);
    if(!_id(vault)||epoch<1||epoch>0x7fffffff||frozen.isEmpty||
      frozen.length>ProductSnapshotCodec.maxEntries||
      frozen.values.toSet().length!=frozen.length||
      frozen.entries.any((p)=>!_id(p.key)||!_id(p.value)||frozen.containsKey(p.value))){
      throw const JournalUnavailable();
    }
    final db=MetadataMigration._open(path,key,readOnly:false);
    try{
      db.execute('PRAGMA temp_store = MEMORY');
      db.execute('BEGIN IMMEDIATE');
      try{
        MediaCatalogMigration._verifySchema(db);
        final stamp=DateTime.now().toUtc().toIso8601String();
        final before=MediaCatalogMigration._metadata(db,stamp);
        await MediaCatalogMigration._validateMetadata(before);
        final mediaBefore=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
        _create(db);_initial(db,vault,epoch,frozen);
        injectFailure?.call('after_cloud_ledger_preparation');
        db.userVersion=version;
        _verify(db,vault,epoch);
        final after=MediaCatalogMigration._metadata(db,stamp);
        final mediaAfter=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
        if(jsonEncode(before)!=jsonEncode(after)||jsonEncode(mediaBefore)!=jsonEncode(mediaAfter)){
          throw const JournalUnavailable();
        }
        await MediaCatalogMigration._validateMetadata(after);
        injectFailure?.call('before_cloud_prepare_commit');
        db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_cloud_prepare_commit');
    }finally{db.close();}
  }

  /// Independent read-only inspection, NOT a portable backup or a live
  /// writer. Schema 5 is intentionally rejected by all current app readers.
  static Future<Map<String,dynamic>> inspectFixture({required String path,
    required TestVaultKey key,required EncryptedMediaStore media,
    required String vault,required int epoch})async{
    final db=MetadataMigration._open(path,key,readOnly:true);
    try{
      db.execute('PRAGMA temp_store = MEMORY');
      db.execute('BEGIN');
      _verify(db,vault,epoch);
      final metadata=MediaCatalogMigration._metadata(db,DateTime.now().toUtc().toIso8601String());
      await MediaCatalogMigration._validateMetadata(metadata);
      final records=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
      final result=<String,dynamic>{
        'metadata':metadata,'media':records,
        'mappings':db.select('SELECT * FROM cloud_entry_map ORDER BY target_id').map((r)=>Map<String,Object?>.from(r)).toList(),
        'checkpoint':Map<String,Object?>.from(db.select('SELECT cursor,head FROM cloud_checkpoint').single),
      };
      db.execute('COMMIT');return result;
    }finally{db.close();}
  }
}
