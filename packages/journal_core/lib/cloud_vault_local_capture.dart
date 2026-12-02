part of 'journal_vault.dart';

/// R07-D3b3a: atomic local rich-edit capture in the SAME encrypted
/// schema-5 fixture database. Dispatch is handled by the separate fixture
/// bridge; ordered immutable pending chains, no live writer.
/// Caller owns exclusive vault lease and supplies a new random operation
/// ID before saving; on unknown ACK use readCapture, never reseal/retry.
class CloudVaultLocalCaptureFixture {
  CloudVaultLocalCaptureFixture({required this.path,required this.key,
    required this.media,required this.namespace,this.injectFailure});
  final String path;
  final TestVaultKey key;
  final EncryptedMediaStore media;
  final CloudNamespace namespace;
  final void Function(String)? injectFailure;
  CloudVaultInboundFixture get _helper=>CloudVaultInboundFixture(
    path:path,key:key,media:media,namespace:namespace);

  /// Independently reopen and authenticate the exact persisted operation.
  /// Null only when the operation is absent in a valid fixture.
  Future<SealedCloudOperation?> readCapture(String operationId,Uint8List recoverySecret)async{
    if(!CloudVaultPreparation._id(operationId)||recoverySecret.length!=32)throw const CloudInboundRejected();
    final secret=Uint8List.fromList(recoverySecret);
    Database? handle;
    try{
      final db=_helper._open(true);handle=db;
      db.execute('BEGIN');_helper._verify(db);
      final rows=db.select('SELECT * FROM cloud_local_capture WHERE operation_id=?',[operationId]);
      if(rows.isEmpty){db.execute('COMMIT');return null;}
      final row=rows.single;
      final op=await CloudOperationCodec().parse(jsonDecode(row['wire'] as String) as Map<String,dynamic>);
      final h=op.header;
      if(h.operationId!=operationId||h.targetId!=row['target_id']||op.digest!=row['digest']||
        h.expectedRevision!=row['base_revision']||h.objects.isNotEmpty)throw const CloudInboundRejected();
      final payload=await CloudOperationCodec().open(op,secret,namespace);
      try{
        final proposed=_helper._parse(payload);
        final mapping=db.select('SELECT * FROM cloud_entry_map WHERE target_id=?',[h.targetId]).single;
        final entryId=mapping['entry_id'] as String,version=row['local_version'] as int;
        final old=version==mapping['local_version']?
          MetadataFixtureStore._entryRow(db,entryId,version):
          db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[entryId,version]).single;
        final snapshot=MetadataFixtureStore._capture(db);
        await MetadataFixtureStore._validate(snapshot);
        final current=CloudVaultInboundFixture._content(old,MetadataFixtureStore._annotation(snapshot,entryId,version));
        final desired={for(final field in current.keys)field:proposed[field]};
        if(await CloudVaultInboundFixture._digest(current)!=await CloudVaultInboundFixture._digest(desired)){
          throw const CloudInboundRejected();
        }
        // Verify the preceding revision is the exact base bound in the
        // sealed mutation, not merely an operation with the same ID.
        final prior=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',
          [entryId,version-1]).single;
        final previous=CloudVaultInboundFixture._content(prior,MetadataFixtureStore._annotation(snapshot,entryId,version-1));
        if(await CloudVaultInboundFixture._digest(previous)!=proposed['baseDigest'])throw const CloudInboundRejected();
      }finally{payload.fillRange(0,payload.length,0);}
      db.execute('COMMIT');return op;
    }finally{handle?.close();secret.fillRange(0,secret.length,0);}
  }

  /// Append a new immutable operation after earlier pending versions.
  /// The projected remote base is not dispatch authorization; only the
  /// head may be submitted, after its preceding echo has been consumed.
  Future<SealedCloudOperation> save({required String operationId,required String target,
    required int expectedLocalVersion,required String title,required String body,
    required int? eventAtMs,required String? mood,required List<String> tags,
    required bool favorite,required List<Map<String,dynamic>> spans,
    required Uint8List recoverySecret})async{
    if(!CloudVaultPreparation._id(operationId)||!CloudVaultPreparation._id(target)||
      expectedLocalVersion<1||recoverySecret.length!=32)throw const CloudInboundRejected();
    JournalVault._checkText(title,body);
    final data=MetadataFixtureStore._input(mood,tags,favorite,spans);
    final secret=Uint8List.fromList(recoverySecret);
    Database? handle;
    Uint8List? clear;
    try{
      final db=_helper._open(false);handle=db;
      db.execute('BEGIN IMMEDIATE');
      try{
        _helper._verify(db);
        if(db.select('SELECT operation_id FROM cloud_inbox_blocked WHERE operation_id=?',[operationId]).isNotEmpty||
          db.select('SELECT operation_id FROM cloud_local_capture WHERE operation_id=?',[operationId]).isNotEmpty||
          db.select('SELECT operation_id FROM cloud_inbox_receipt WHERE operation_id=?',[operationId]).isNotEmpty||
          db.select('SELECT operation_id FROM cloud_retired_capture WHERE operation_id=?',[operationId]).isNotEmpty){
          throw const CloudInboundRejected();
        }
        final mapping=db.select('SELECT * FROM cloud_entry_map WHERE target_id=?',[target]).single;
        if(mapping['local_version']!=expectedLocalVersion)throw const CloudInboundRejected();
        final id=mapping['entry_id'] as String,remote=mapping['remote_revision'] as int;
        final chain=db.select('SELECT dispatch_state FROM cloud_local_capture WHERE target_id=? ORDER BY local_version',[target]);
        // A paused or conflicted head prevents dispatch, not local saving.
        // Each new capture remains a never-dispatched immutable tail.
        if(chain.length>=64||remote+chain.length>=0x7fffffff){
          throw const CloudInboundRejected();
        }
        final base=remote+chain.length;
        if((db.select('SELECT COUNT(*) AS n FROM cloud_local_capture').single['n'] as int)>=4096){
          throw const CloudInboundRejected();
        }
        final old=MetadataFixtureStore._entryRow(db,id,expectedLocalVersion);
        if(old['deleted_at_ms']!=null)throw const CloudInboundRejected();
        MetadataFixtureStore._writable(db,old['journal_id'] as String);
        final before=MetadataFixtureStore._capture(db);
        await MetadataFixtureStore._validate(before);
        final mediaBefore=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
        final previous=CloudVaultInboundFixture._content(old,MetadataFixtureStore._annotation(before,id,expectedLocalVersion));
        final desired=<String,dynamic>{'title':title,'body':body,'eventAtMs':eventAtMs,
          'mood':data['mood'],'tags':data['tags'],'favorite':data['favorite'],'spans':data['spans']};
        final baseDigest=await CloudVaultInboundFixture._digest(previous);
        if(baseDigest==await CloudVaultInboundFixture._digest(desired))throw const CloudInboundRejected();
        final bytes=Uint8List.fromList(utf8.encode(jsonEncode({'format':'NJR-RICH-EDIT-1','baseDigest':baseDigest,...desired})));
        clear=bytes;
        final operation=await CloudOperationCodec().seal(CloudOperationHeader(namespace:namespace,
          operationId:operationId,targetId:target,expectedRevision:base,objects:[]),secret,bytes);
        final wire=jsonEncode(operation.toMap()),wireSize=utf8.encode(wire).length;
        final total=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_local_capture').single['bytes'] as int;
        if(wireSize>CloudOperationCodec.maxWireBytes||total+wireSize>16*1024*1024)throw const CloudInboundRejected();
        const journalWrites=[('revisions','INSERT'),('entries','UPDATE'),('entry_annotations','INSERT')];
        const cloudWrites=[('cloud_entry_map','UPDATE'),('cloud_local_capture','INSERT')];
        for(final (table,op) in journalWrites){_helper._unfreeze(db,table,op,false);}
        for(final (table,op) in cloudWrites){_helper._unfreeze(db,table,op,true);}
        final next=expectedLocalVersion+1;
        db.execute('INSERT INTO revisions(entry_id,version,journal_id,title,body,event_at_ms,updated_at_ms) VALUES(?,?,?,?,?,?,?)',
          [id,expectedLocalVersion,old['journal_id'],old['title'],old['body'],old['event_at_ms'],old['updated_at_ms']]);
        db.execute('UPDATE entries SET title=?,body=?,event_at_ms=?,updated_at_ms=?,version=? WHERE id=? AND version=? AND deleted_at_ms IS NULL',
          [title,body,eventAtMs,max(JournalVault._now(),old['updated_at_ms'] as int),next,id,expectedLocalVersion]);
        if(db.updatedRows!=1)throw const CloudInboundRejected();
        MetadataFixtureStore._putAnnotation(db,id,next,data);
        injectFailure?.call('after_local_edit_before_capture');
        db.execute('UPDATE cloud_entry_map SET local_version=? WHERE target_id=? AND local_version=? AND remote_revision=?',
          [next,target,expectedLocalVersion,remote]);
        if(db.updatedRows!=1)throw const CloudInboundRejected();
        db.execute('INSERT INTO cloud_local_capture(operation_id,target_id,local_version,base_revision,digest,wire) VALUES(?,?,?,?,?,?)',[operationId,target,next,base,operation.digest,wire]);
        for(final (table,op) in journalWrites){_helper._refreeze(db,table,op,false);}
        for(final (table,op) in cloudWrites){_helper._refreeze(db,table,op,true);}
        await MetadataFixtureStore._validate(MetadataFixtureStore._capture(db));
        final mediaAfter=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
        if(jsonEncode(mediaBefore)!=jsonEncode(mediaAfter))throw const CloudInboundRejected();
        _helper._verify(db);
        injectFailure?.call('before_local_capture_commit');db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_local_capture_commit');
      db.close();handle=null;
      final confirmed=await readCapture(operationId,secret);
      if(confirmed==null)throw const CloudInboundRejected();
      return confirmed;
    }finally{handle?.close();clear?.fillRange(0,clear.length,0);secret.fillRange(0,secret.length,0);}
  }
}
