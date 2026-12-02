part of 'journal_vault.dart';

/// R07-D4b2: explicit preserve-local-history / accept-remote resolution.
/// Fictional mapped rich-entry QA only. Caller owns exclusive vault lease,
/// authenticated feed and lookup. No network calls in write transactions.
/// No automatic merge, live UI, or unsupported/media conflict resolution.
class CloudVaultConflictFixture {
  CloudVaultConflictFixture({required this.capture,required this.port,this.injectFailure});
  final CloudVaultLocalCaptureFixture capture;
  final CloudDispatchPort port;
  final void Function(String)? injectFailure;
  CloudVaultInboundFixture get _helper=>capture._helper;
  CloudNamespace get namespace=>capture.namespace;

  /// Independently authenticate preserved operations after resolution.
  /// Never re-enqueue or reuse a retired operation ID.
  Future<List<SealedCloudOperation>> readRetired(String conflictDigest,Uint8List recoverySecret)async{
    if(!cloudDigestValid(conflictDigest)||recoverySecret.length!=32)throw const CloudInboundRejected();
    final secret=Uint8List.fromList(recoverySecret);
    Database? handle;
    try{
      final db=_helper._open(true);handle=db;
      db.execute('BEGIN');_helper._verify(db);
      final rows=db.select('SELECT * FROM cloud_retired_capture WHERE conflict_digest=? ORDER BY local_version',[conflictDigest]);
      final result=<SealedCloudOperation>[];
      final snapshot=MetadataFixtureStore._capture(db);
      await MetadataFixtureStore._validate(snapshot);
      for(final row in rows){
        final op=await CloudOperationCodec().parse(jsonDecode(row['wire'] as String) as Map<String,dynamic>);
        final h=op.header;
        if(h.operationId!=row['operation_id']||h.targetId!=row['target_id']||
          h.expectedRevision!=row['base_revision']||op.digest!=row['digest']||h.objects.isNotEmpty){
          throw const CloudInboundRejected();
        }
        final payload=await CloudOperationCodec().open(op,secret,namespace);
        try{
          final change=_helper._parse(payload);
          final map=db.select('SELECT entry_id FROM cloud_entry_map WHERE target_id=?',[h.targetId]).single;
          final id=map['entry_id'] as String,v=row['local_version'] as int;
          final saved=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,v]).single;
          final prior=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,v-1]).single;
          final content=CloudVaultInboundFixture._content(saved,MetadataFixtureStore._annotation(snapshot,id,v));
          final desired={for(final field in content.keys)field:change[field]};
          if(await CloudVaultInboundFixture._digest(content)!=await CloudVaultInboundFixture._digest(desired)||
            await CloudVaultInboundFixture._digest(CloudVaultInboundFixture._content(prior,
              MetadataFixtureStore._annotation(snapshot,id,v-1)))!=change['baseDigest'])throw const CloudInboundRejected();
        }finally{payload.fillRange(0,payload.length,0);}
        result.add(op);
      }
      db.execute('COMMIT');return List.unmodifiable(result);
    }finally{handle?.close();secret.fillRange(0,secret.length,0);}
  }

  /// Read a consistent review snapshot; cleartext exists only in memory.
  /// This is a trusted QA caller contract, not a live UI. Remote typed
  /// metadata is still fully validated before any resolution commits.
  Future<Map<String,dynamic>?> review(Uint8List recoverySecret)async{
    if(recoverySecret.length!=32)throw const CloudInboundRejected();
    final secret=Uint8List.fromList(recoverySecret);
    Database? handle;
    try{
      final db=_helper._open(true);handle=db;
      db.execute('BEGIN');_helper._verify(db);
      final rows=db.select('SELECT * FROM cloud_inbox_blocked');
      if(rows.isEmpty){db.execute('COMMIT');return null;}
      final row=rows.single;
      final op=await CloudOperationCodec().parse(jsonDecode(row['wire'] as String) as Map<String,dynamic>);
      if(op.digest!=row['digest']||op.header.operationId!=row['operation_id']||
        op.header.objects.isNotEmpty)throw const CloudInboundRejected();
      final clear=await CloudOperationCodec().open(op,secret,namespace);
      try{
        final change=_helper._parse(clear);
        final map=db.select('SELECT * FROM cloud_entry_map WHERE target_id=?',[op.header.targetId]).single;
        final id=map['entry_id'] as String,v=map['local_version'] as int;
        final current=MetadataFixtureStore._entryRow(db,id,v);
        final snapshot=MetadataFixtureStore._capture(db);
        await MetadataFixtureStore._validate(snapshot);
        final local=CloudVaultInboundFixture._content(current,MetadataFixtureStore._annotation(snapshot,id,v));
        final result=<String,dynamic>{'digest':op.digest,'localVersion':v,
          'local':local,'remote':{for(final field in local.keys)field:change[field]}};
        db.execute('COMMIT');return result;
      }finally{clear.fillRange(0,clear.length,0);}
    }finally{handle?.close();secret.fillRange(0,secret.length,0);}
  }

  /// Keep the reviewed local content current by atomically accepting the
  /// verified remote revision into history, then sealing a new operation
  /// on that exact remote base. Never re-use a retired operation ID.
  Future<void> keepLocal({required String expectedDigest,required int expectedLocalVersion,
    required String newOperationId,required Uint8List recoverySecret})=>
    _resolve(expectedDigest:expectedDigest,expectedLocalVersion:expectedLocalVersion,
      recoverySecret:recoverySecret,newOperationId:newOperationId);

  /// User explicitly chooses remote current. Preserve all prior local
  /// content and immutable operation bytes; reject stale review or ambiguity.
  /// On an unknown acknowledgement inspect checkpoint and readRetired;
  /// never blindly repeat or re-seal the operation.
  Future<void> preserveLocalHistoryAndAcceptRemote({required String expectedDigest,
    required int expectedLocalVersion,required Uint8List recoverySecret})=>
    _resolve(expectedDigest:expectedDigest,expectedLocalVersion:expectedLocalVersion,recoverySecret:recoverySecret);

  Future<void> _resolve({required String expectedDigest,required int expectedLocalVersion,
    required Uint8List recoverySecret,String? newOperationId})async{
    if(!cloudDigestValid(expectedDigest)||expectedLocalVersion<1||recoverySecret.length!=32||
      (newOperationId!=null&&!CloudVaultPreparation._id(newOperationId))){
      throw const CloudInboundRejected();
    }
    final secret=Uint8List.fromList(recoverySecret);
    Uint8List? clear;
    try{
      final remote=await _helper.readBlocked(secret);
      if(remote==null||remote.digest!=expectedDigest||remote.header.objects.isNotEmpty)throw const CloudInboundRejected();
      final h=remote.header;
      final read=_helper._open(true);
      late final List<Map<String,Object?>> pending;
      late final Map<String,Object?> blocked;
      try{
        read.execute('BEGIN');_helper._verify(read);
        blocked=Map<String,Object?>.from(read.select('SELECT * FROM cloud_inbox_blocked').single);
        pending=read.select('SELECT * FROM cloud_local_capture WHERE target_id=? ORDER BY local_version',[h.targetId])
          .map((r)=>Map<String,Object?>.from(r)).toList();
        read.execute('COMMIT');
      }finally{read.close();}
      if(blocked['digest']!=expectedDigest||pending.isEmpty||
        pending.first['base_revision']!=h.expectedRevision||
        pending.last['local_version']!=expectedLocalVersion||
        pending.any((r)=>r['dispatch_state']=='confirmed'))throw const CloudInboundRejected();
      final head=await capture.readCapture(pending.first['operation_id'] as String,secret);
      if(head==null||head.digest!=pending.first['digest'])throw const CloudInboundRejected();
      // The winning commit must own this exact base and feed sequence.
      // Head absence at that newer base proves old CAS cannot succeed.
      final absence=await port.lookup(head),winner=await port.lookup(remote);
      if(!absence.matches(head)||absence.confirmed||absence.revision!=h.expectedRevision+1||
        !winner.matches(remote)||!winner.confirmed||winner.sequence!=blocked['sequence']){
        throw const CloudInboundRejected();
      }
      for(final item in pending.skip(1)){
        final op=await capture.readCapture(item['operation_id'] as String,secret);
        if(op==null||op.digest!=item['digest']||item['attempts']!=0||item['dispatch_state']!='pending'){
          throw const CloudInboundRejected();
        }
      }
      final payload=await CloudOperationCodec().open(remote,secret,namespace);clear=payload;
      final change=_helper._parse(payload);
      final db=_helper._open(false);
      try{
        db.execute('BEGIN IMMEDIATE');
        try{
          _helper._verify(db);
          final current=_helper._checkpoint(db);
          final actual=Map<String,Object?>.from(db.select('SELECT * FROM cloud_inbox_blocked').single);
          final chain=db.select('SELECT * FROM cloud_local_capture WHERE target_id=? ORDER BY local_version',[h.targetId])
            .map((r)=>Map<String,Object?>.from(r)).toList();
          if(jsonEncode(actual)!=jsonEncode(blocked)||jsonEncode(chain)!=jsonEncode(pending)||
            actual['sequence']!=current.cursor+1)throw const CloudInboundRejected();
          final mapping=db.select('SELECT * FROM cloud_entry_map WHERE target_id=?',[h.targetId]).single;
          if(mapping['local_version']!=expectedLocalVersion||mapping['remote_revision']!=h.expectedRevision){
            throw const CloudInboundRejected();
          }
          final id=mapping['entry_id'] as String;
          final old=MetadataFixtureStore._entryRow(db,id,expectedLocalVersion);
          if(old['deleted_at_ms']!=null)throw const CloudInboundRejected();
          MetadataFixtureStore._writable(db,old['journal_id'] as String);
          final before=MetadataFixtureStore._capture(db);
          await MetadataFixtureStore._validate(before);
          final mediaBefore=await MediaCatalogMigration._records(db,capture.media,verifyFiles:true,includeRetired:true);
          final baseVersion=(chain.first['local_version'] as int)-1;
          final base=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,baseVersion]).single;
          if(await CloudVaultInboundFixture._digest(CloudVaultInboundFixture._content(base,
            MetadataFixtureStore._annotation(before,id,baseVersion)))!=change['baseDigest']){
            throw const CloudInboundRejected();
          }
          final count=db.select('SELECT COUNT(*) AS n,COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_retired_capture').single;
          final extra=chain.fold<int>(0,(n,r)=>n+utf8.encode(r['wire'] as String).length);
          final history=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_inbox_receipt').single['bytes'] as int;
          if((count['n'] as int)+chain.length>4096||(count['bytes'] as int)+extra>16*1024*1024||
            history+utf8.encode(actual['wire'] as String).length>16*1024*1024)throw const CloudInboundRejected();
          // Prepare a fresh operation only after exact winner verification.
          // The remote content is stored as a real intermediate revision,
          // so both the new capture and the retired chain can be read back.
          SealedCloudOperation? rebased;
          final localContent=CloudVaultInboundFixture._content(old,
            MetadataFixtureStore._annotation(before,id,expectedLocalVersion));
          final remoteContent={for(final field in localContent.keys)field:change[field]};
          if(newOperationId!=null){
            if(newOperationId==h.operationId||
              db.select('SELECT operation_id FROM cloud_local_capture WHERE operation_id=?',[newOperationId]).isNotEmpty||
              db.select('SELECT operation_id FROM cloud_retired_capture WHERE operation_id=?',[newOperationId]).isNotEmpty||
              db.select('SELECT operation_id FROM cloud_inbox_receipt WHERE operation_id=?',[newOperationId]).isNotEmpty){
              throw const CloudInboundRejected();
            }
            final baseDigest=await CloudVaultInboundFixture._digest(remoteContent);
            if(baseDigest==await CloudVaultInboundFixture._digest(localContent)){
              throw const CloudInboundRejected(); // choose accept-remote for identical content
            }
            final bytes=Uint8List.fromList(utf8.encode(jsonEncode({'format':'NJR-RICH-EDIT-1','baseDigest':baseDigest,...localContent})));
            try{
              rebased=await CloudOperationCodec().seal(CloudOperationHeader(namespace:namespace,
                operationId:newOperationId,targetId:h.targetId,expectedRevision:h.expectedRevision+1,objects:[]),secret,bytes);
            }finally{bytes.fillRange(0,bytes.length,0);}
            final size=utf8.encode(jsonEncode(rebased!.toMap())).length;
            final other=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_local_capture WHERE target_id!=?',[h.targetId]).single['bytes'] as int;
            if(size>CloudOperationCodec.maxWireBytes||other+size>16*1024*1024)throw const CloudInboundRejected();
          }
          const journalWrites=[('revisions','INSERT'),('entries','UPDATE'),('entry_annotations','INSERT')];
          const cloudWrites=[('cloud_entry_map','UPDATE'),('cloud_inbox_receipt','INSERT'),('cloud_checkpoint','UPDATE'),
            ('cloud_retired_capture','INSERT'),('cloud_local_capture','DELETE'),('cloud_inbox_blocked','DELETE'),
            if(rebased!=null)('cloud_local_capture','INSERT')];
          for(final (table,op) in journalWrites){_helper._unfreeze(db,table,op,false);}
          for(final (table,op) in cloudWrites){_helper._unfreeze(db,table,op,true);}
          final next=expectedLocalVersion+1;
          db.execute('INSERT INTO revisions(entry_id,version,journal_id,title,body,event_at_ms,updated_at_ms) VALUES(?,?,?,?,?,?,?)',
            [id,expectedLocalVersion,old['journal_id'],old['title'],old['body'],old['event_at_ms'],old['updated_at_ms']]);
          db.execute('UPDATE entries SET title=?,body=?,event_at_ms=?,updated_at_ms=?,version=? WHERE id=? AND version=? AND deleted_at_ms IS NULL',
            [change['title'],change['body'],change['eventAtMs'],max(JournalVault._now(),old['updated_at_ms'] as int),next,id,expectedLocalVersion]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          MetadataFixtureStore._putAnnotation(db,id,next,change);
          final sequence=actual['sequence'] as int,headSequence=actual['head'] as int;
          db.execute('INSERT INTO cloud_inbox_receipt VALUES(?,?,?,?,?,?,?,?)',
            [sequence,headSequence,h.operationId,remote.digest,h.targetId,h.expectedRevision+1,actual['wire'],'applied']);
          for(final item in chain){
            db.execute('INSERT INTO cloud_retired_capture VALUES(?,?,?,?,?,?,?,?)',
              [item['operation_id'],item['target_id'],item['local_version'],item['base_revision'],item['digest'],item['wire'],remote.digest,sequence]);
            db.execute('DELETE FROM cloud_local_capture WHERE operation_id=? AND digest=?',[item['operation_id'],item['digest']]);
            if(db.updatedRows!=1)throw const CloudInboundRejected();
          }
          var currentVersion=next;
          if(rebased!=null){
            final remoteRow=MetadataFixtureStore._entryRow(db,id,next);
            db.execute('INSERT INTO revisions(entry_id,version,journal_id,title,body,event_at_ms,updated_at_ms) VALUES(?,?,?,?,?,?,?)',
              [id,next,remoteRow['journal_id'],remoteRow['title'],remoteRow['body'],remoteRow['event_at_ms'],remoteRow['updated_at_ms']]);
            currentVersion=next+1;
            db.execute('UPDATE entries SET title=?,body=?,event_at_ms=?,updated_at_ms=?,version=? WHERE id=? AND version=?',
              [localContent['title'],localContent['body'],localContent['eventAtMs'],max(JournalVault._now(),remoteRow['updated_at_ms'] as int),currentVersion,id,next]);
            if(db.updatedRows!=1)throw const CloudInboundRejected();
            MetadataFixtureStore._putAnnotation(db,id,currentVersion,localContent);
            db.execute('INSERT INTO cloud_local_capture(operation_id,target_id,local_version,base_revision,digest,wire) VALUES(?,?,?,?,?,?)',
              [rebased.header.operationId,h.targetId,currentVersion,h.expectedRevision+1,rebased.digest,jsonEncode(rebased.toMap())]);
          }
          injectFailure?.call('after_conflict_preservation');
          db.execute('UPDATE cloud_entry_map SET local_version=?,remote_revision=? WHERE target_id=? AND local_version=? AND remote_revision=?',
            [currentVersion,h.expectedRevision+1,h.targetId,expectedLocalVersion,h.expectedRevision]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          db.execute('UPDATE cloud_checkpoint SET cursor=?,head=? WHERE singleton=1 AND cursor=?',[sequence,headSequence,current.cursor]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          db.execute('DELETE FROM cloud_inbox_blocked WHERE singleton=1 AND digest=?',[expectedDigest]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          for(final (table,op) in journalWrites){_helper._refreeze(db,table,op,false);}
          for(final (table,op) in cloudWrites){_helper._refreeze(db,table,op,true);}
          await MetadataFixtureStore._validate(MetadataFixtureStore._capture(db));
          final mediaAfter=await MediaCatalogMigration._records(db,capture.media,verifyFiles:true,includeRetired:true);
          if(jsonEncode(mediaBefore)!=jsonEncode(mediaAfter))throw const CloudInboundRejected();
          _helper._verify(db);
          injectFailure?.call('before_conflict_commit');db.execute('COMMIT');
        }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
        injectFailure?.call('after_conflict_commit');
      }finally{db.close();}
      final receipt=await _helper.readCheckpoint();
      final preserved=await readRetired(expectedDigest,secret);
      if(newOperationId!=null){
        final fresh=await capture.readCapture(newOperationId,secret);
        if(fresh==null||fresh.header.targetId!=h.targetId||fresh.header.expectedRevision!=h.expectedRevision+1){
          throw const CloudInboundRejected();
        }
      }
      if(receipt.last?.digest!=expectedDigest||receipt.last?.operationId!=h.operationId||
        jsonEncode(preserved.map((p)=>p.digest).toList())!=jsonEncode(pending.map((p)=>p['digest']).toList())){
        throw const CloudInboundRejected();
      }
    }finally{if(clear!=null)clear.fillRange(0,clear.length,0);secret.fillRange(0,secret.length,0);}
  }
}
