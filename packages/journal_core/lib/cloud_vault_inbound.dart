part of 'journal_vault.dart';

/// R07-D3b2 isolated rich-edit receiver. The entire schema-5 fixture is
/// frozen outside reviewed fixture transactions. Pending local captures
/// block competing incoming writes; verified exact own echoes retire captures.
/// No live drafts, creation, move, deletion or media support.
class CloudVaultInboundFixture implements CloudInboundStore {
  CloudVaultInboundFixture({required this.path,required this.key,required this.media,
    required this.namespace,this.injectFailure});
  final String path;
  final TestVaultKey key;
  final EncryptedMediaStore media;
  final CloudNamespace namespace;
  final void Function(String)? injectFailure;

  static Map<String,dynamic> _content(Row entry,Map<String,dynamic> annotation)=>{
    'title':entry['title'],'body':entry['body'],'eventAtMs':entry['event_at_ms'],
    'mood':annotation['mood'],'tags':annotation['tags'],'favorite':annotation['favorite'],
    'spans':annotation['spans'],
  };
  static Future<String> _digest(Map<String,dynamic> content)async{
    final bytes=Uint8List.fromList(utf8.encode(jsonEncode(content)));
    try{return await cloudCipherDigest(bytes);}finally{bytes.fillRange(0,bytes.length,0);}
  }
  Database _open(bool readOnly){
    final db=MetadataMigration._open(path,key,readOnly:readOnly);
    try{db.execute('PRAGMA temp_store = MEMORY');return db;}
    catch(_){db.close();rethrow;}
  }
  void _verify(Database db)=>CloudVaultPreparation._verify(db,namespace.vaultId,namespace.epoch);
  CloudInboundCheckpoint _checkpoint(Database db){
    final row=db.select('SELECT cursor,head FROM cloud_checkpoint').single;
    final cursor=row['cursor'] as int,head=row['head'] as int;
    CloudApplyReceipt? last;
    if(cursor>0){
      final r=db.select('SELECT * FROM cloud_inbox_receipt WHERE sequence=?',[cursor]).single;
      last=CloudApplyReceipt(sequence:cursor,head:r['head'] as int,
        operationId:r['operation_id'] as String,digest:r['digest'] as String,
        targetId:r['target_id'] as String,revision:r['revision'] as int,kind:CloudApplyKind.values.byName(r['kind'] as String));
    }
    final result=CloudInboundCheckpoint(namespace:namespace,cursor:cursor,highWater:head,last:last);
    if(!result.validFor(namespace))throw const CloudInboundRejected();
    return result;
  }
  bool _same(CloudInboundCheckpoint a,CloudInboundCheckpoint b){
    if(!a.validFor(namespace)||a.cursor!=b.cursor||a.highWater!=b.highWater)return false;
    final x=a.last,y=b.last;
    if(x==null||y==null)return x==null&&y==null;
    return x.operationId==y.operationId&&x.digest==y.digest&&x.targetId==y.targetId&&
      x.revision==y.revision&&x.kind==y.kind;
  }
  @override Future<CloudInboundCheckpoint> readCheckpoint()async{
    final db=_open(true);
    try{
      db.execute('BEGIN');_verify(db);
      final checkpoint=_checkpoint(db);
      final receipt=checkpoint.last;
      if(receipt!=null){
        final row=db.select('SELECT wire FROM cloud_inbox_receipt WHERE sequence=?',[checkpoint.cursor]).single;
        final op=await CloudOperationCodec().parse(jsonDecode(row['wire'] as String) as Map<String,dynamic>);
        if(op.header.namespace.vaultId!=namespace.vaultId||op.header.namespace.epoch!=namespace.epoch||
          !receipt.matches(CloudFeedRow(head:checkpoint.highWater,sequence:checkpoint.cursor,operation:op),op)){
          throw const CloudInboundRejected();
        }
      }
      db.execute('COMMIT');return checkpoint;
    }finally{db.close();}
  }

  /// Independently read the exact blocked ciphertext. Authenticate before
  /// exposing it to a trusted fixture caller; no cleartext is persisted.
  /// Unsupported typed operations can still be inspected as ciphertext.
  Future<SealedCloudOperation?> readBlocked(Uint8List recoverySecret)async{
    if(recoverySecret.length!=32)throw const CloudInboundRejected();
    final secret=Uint8List.fromList(recoverySecret);
    Database? handle;
    try{
      final db=_open(true);handle=db;
      db.execute('BEGIN');_verify(db);
      final rows=db.select('SELECT * FROM cloud_inbox_blocked');
      if(rows.isEmpty){db.execute('COMMIT');return null;}
      final row=rows.single;
      final op=await CloudOperationCodec().parse(jsonDecode(row['wire'] as String) as Map<String,dynamic>);
      if(op.digest!=row['digest']||op.header.operationId!=row['operation_id'])throw const CloudInboundRejected();
      final clear=await CloudOperationCodec().open(op,secret,namespace);
      clear.fillRange(0,clear.length,0);
      db.execute('COMMIT');return op;
    }finally{handle?.close();secret.fillRange(0,secret.length,0);}
  }

  /// Test-only base fingerprint; never transmit it outside encrypted payload.
  Future<String> baseDigest(String target)async{
    final db=_open(true);
    try{
      db.execute('BEGIN');_verify(db);
      final m=db.select('SELECT entry_id,local_version FROM cloud_entry_map WHERE target_id=?',[target]).single;
      final old=MetadataFixtureStore._entryRow(db,m['entry_id'] as String,m['local_version'] as int);
      final snapshot=MetadataFixtureStore._capture(db);
      final digest=await _digest(_content(old,MetadataFixtureStore._annotation(snapshot,old['id'] as String,old['version'] as int)));
      db.execute('COMMIT');return digest;
    }finally{db.close();}
  }
  Map<String,dynamic> _parse(Uint8List payload){
    final raw=utf8.decode(payload),value=jsonDecode(raw);
    const fields={'format','baseDigest','title','body','eventAtMs','mood','tags','favorite','spans'};
    if(value is! Map<String,dynamic>||value.length!=fields.length||!value.keys.toSet().containsAll(fields)||
      jsonEncode(value)!=raw||value['format']!='NJR-RICH-EDIT-1'||
      value['baseDigest'] is! String||!cloudDigestValid(value['baseDigest'] as String)||
      value['title'] is! String||value['body'] is! String||
      (value['eventAtMs']!=null&&value['eventAtMs'] is! int)||
      (value['mood']!=null&&value['mood'] is! String)||value['favorite'] is! bool||
      value['tags'] is! List||value['spans'] is! List||
      (value['tags'] as List).length>ProductSnapshotV4Codec.maxTags||
      (value['spans'] as List).length>ProductSnapshotV4Codec.maxSpans){
      throw const CloudInboundRejected();
    }
    JournalVault._checkText(value['title'] as String,value['body'] as String);
    return value;
  }
  void _unfreeze(Database db,String table,String op,bool cloud){
    db.execute('DROP TRIGGER '+(cloud?'cloud_freeze_':'prepared_freeze_')+table+'_'+op.toLowerCase());
  }
  void _refreeze(Database db,String table,String op,bool cloud){
    if(cloud){CloudVaultPreparation._freezeOne(db,table,op);return;}
    db.execute('CREATE TRIGGER prepared_freeze_'+table+'_'+op.toLowerCase()+
      ' BEFORE '+op+' ON '+table+" BEGIN SELECT RAISE(ABORT, 'Metadata vault is prepared only'); END");
  }

  @override Future<CloudApplyKind> applyNext({required CloudInboundCheckpoint expected,
    required CloudFeedRow row,required SealedCloudOperation operation,required Uint8List payload})async{
    // Trusted coordinator already authenticated exact payload. Not a
    // public mutation API. Never wire directly to HTTP or Flutter widgets.
    final h=operation.header;
    if(h.namespace.vaultId!=namespace.vaultId||h.namespace.epoch!=namespace.epoch||
      row.operation?.digest!=operation.digest||row.sequence!=expected.cursor+1||
      row.head<expected.highWater||row.head<row.sequence||row.head>4096){
      throw const CloudInboundRejected();
    }
    final wire=jsonEncode(operation.toMap()),wireLength=utf8.encode(wire).length;
    if(wireLength>CloudOperationCodec.maxWireBytes)throw const CloudInboundRejected();
    Map<String,dynamic>? change;
    if(h.objects.isEmpty){try{change=_parse(payload);}catch(_){/* retain unsupported ciphertext */}}
    final db=_open(false);
    try{
      db.execute('BEGIN IMMEDIATE');
      late CloudApplyKind kind;
      try{
        _verify(db);final current=_checkpoint(db);
        if(!_same(expected,current)||db.select('SELECT sequence FROM cloud_inbox_receipt WHERE operation_id=?',[h.operationId]).isNotEmpty||
          db.select('SELECT operation_id FROM cloud_retired_capture WHERE operation_id=?',[h.operationId]).isNotEmpty){
          throw const CloudInboundRejected();
        }
        final captures=db.select('SELECT * FROM cloud_local_capture WHERE target_id=? OR operation_id=?',
          [h.targetId,h.operationId]);
        final blocked=db.select('SELECT * FROM cloud_inbox_blocked');
        if(blocked.isNotEmpty){
          final previous=blocked.single;
          if(previous['sequence']!=row.sequence||previous['operation_id']!=h.operationId||
            previous['digest']!=operation.digest||previous['wire']!=wire||
            row.head<(previous['head'] as int))throw const CloudInboundRejected();
          _unfreeze(db,'cloud_inbox_blocked','UPDATE',true);
          db.execute('UPDATE cloud_inbox_blocked SET head=? WHERE singleton=1',[row.head]);
          _refreeze(db,'cloud_inbox_blocked','UPDATE',true);
          kind=CloudApplyKind.conflictBlocked;
        }else if(captures.isNotEmpty&&!captures.any((r)=>r['operation_id']==h.operationId)){
          // A different operation for a dirty target is durable conflict
          // evidence. Preserve both ciphertext and every local revision.
          if(captures.any((r)=>r['target_id']!=h.targetId))throw const CloudInboundRejected();
          _unfreeze(db,'cloud_inbox_blocked','INSERT',true);
          db.execute('INSERT INTO cloud_inbox_blocked VALUES(1,?,?,?,?,?)',
            [row.sequence,row.head,h.operationId,operation.digest,wire]);
          _refreeze(db,'cloud_inbox_blocked','INSERT',true);
          injectFailure?.call('after_conflict_latch');
          kind=CloudApplyKind.conflictBlocked;
        }else if(captures.isNotEmpty){
          // Only a previously independently confirmed, byte-exact local
          // operation at the matching global feed sequence may be retired.
          // Competing changes stay pending for explicit conflict handling.
          if(blocked.isNotEmpty||change==null||
            captures.any((r)=>r['target_id']!=h.targetId))throw const CloudInboundRejected();
          final ordered=captures.toList()..sort((a,b)=>(a['local_version'] as int).compareTo(b['local_version'] as int));
          final capture=ordered.first;
          if(capture['operation_id']!=h.operationId||capture['target_id']!=h.targetId||
            capture['digest']!=operation.digest||capture['wire']!=wire||
            capture['dispatch_state']!='confirmed'||capture['remote_sequence']!=row.sequence||
            capture['base_revision']!=h.expectedRevision)throw const CloudInboundRejected();
          final mapping=db.select('SELECT * FROM cloud_entry_map WHERE target_id=?',[h.targetId]).single;
          final id=mapping['entry_id'] as String,version=capture['local_version'] as int;
          final latest=mapping['local_version'] as int;
          final old=version==latest?MetadataFixtureStore._entryRow(db,id,version):
            db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,version]).single;
          final snapshot=MetadataFixtureStore._capture(db);
          await MetadataFixtureStore._validate(snapshot);
          final content=_content(old,MetadataFixtureStore._annotation(snapshot,id,version));
          final desired={for(final field in content.keys)field:change[field]};
          final prior=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,version-1]).single;
          if(await _digest(content)!=await _digest(desired)||
            await _digest(_content(prior,MetadataFixtureStore._annotation(snapshot,id,version-1)))!=change['baseDigest']){
            throw const CloudInboundRejected();
          }
          final history=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_inbox_receipt').single['bytes'] as int;
          if(history+wireLength>16*1024*1024)throw const CloudInboundRejected();
          const writes=[('cloud_entry_map','UPDATE'),('cloud_inbox_receipt','INSERT'),
            ('cloud_checkpoint','UPDATE'),('cloud_local_capture','DELETE')];
          for(final (table,op) in writes){_unfreeze(db,table,op,true);}
          db.execute('UPDATE cloud_entry_map SET remote_revision=? WHERE target_id=? AND remote_revision=? AND local_version=?',
            [h.expectedRevision+1,h.targetId,h.expectedRevision,latest]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          db.execute('INSERT INTO cloud_inbox_receipt VALUES(?,?,?,?,?,?,?,?)',
            [row.sequence,row.head,h.operationId,operation.digest,h.targetId,h.expectedRevision+1,wire,'ownEcho']);
          db.execute('UPDATE cloud_checkpoint SET cursor=?,head=? WHERE singleton=1 AND cursor=?',
            [row.sequence,row.head,current.cursor]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          db.execute('DELETE FROM cloud_local_capture WHERE operation_id=? AND digest=?',[h.operationId,operation.digest]);
          if(db.updatedRows!=1)throw const CloudInboundRejected();
          for(final (table,op) in writes){_refreeze(db,table,op,true);}
          if(_checkpoint(db).last?.matches(row,operation)!=true)throw const CloudInboundRejected();
          injectFailure?.call('after_echo_before_commit');
          kind=CloudApplyKind.ownEcho;
        }else{
          final before=MetadataFixtureStore._capture(db);
          await MetadataFixtureStore._validate(before);
          final mediaBefore=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
          final mappings=db.select('SELECT * FROM cloud_entry_map WHERE target_id=?',[h.targetId]);
          final mapping=mappings.isEmpty?null:mappings.single;
          Row? old;
          String? digest;
          if(mapping!=null){
            old=MetadataFixtureStore._entryRow(db,mapping['entry_id'] as String,mapping['local_version'] as int);
            digest=await _digest(_content(old,MetadataFixtureStore._annotation(before,old['id'] as String,old['version'] as int)));
          }
          final history=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM cloud_inbox_receipt').single['bytes'] as int;
          if(history+wireLength>16*1024*1024)throw const CloudInboundRejected();
          if(change==null||mapping==null||old==null||mapping['remote_revision']!=h.expectedRevision||
            change['baseDigest']!=digest||old['deleted_at_ms']!=null){
            _unfreeze(db,'cloud_inbox_blocked','INSERT',true);
            db.execute('INSERT INTO cloud_inbox_blocked VALUES(1,?,?,?,?,?)',[row.sequence,row.head,h.operationId,operation.digest,wire]);
            _refreeze(db,'cloud_inbox_blocked','INSERT',true);
            kind=CloudApplyKind.conflictBlocked;
          }else{
            MetadataFixtureStore._writable(db,old['journal_id'] as String);
            final id=old['id'] as String,version=old['version'] as int,next=version+1;
            const journalWrites=[('revisions','INSERT'),('entries','UPDATE'),('entry_annotations','INSERT')];
            const cloudWrites=[('cloud_entry_map','UPDATE'),('cloud_inbox_receipt','INSERT'),('cloud_checkpoint','UPDATE')];
            for(final (table,op) in journalWrites){_unfreeze(db,table,op,false);}
            for(final (table,op) in cloudWrites){_unfreeze(db,table,op,true);}
            db.execute('INSERT INTO revisions(entry_id,version,journal_id,title,body,event_at_ms,updated_at_ms) VALUES(?,?,?,?,?,?,?)',
              [id,version,old['journal_id'],old['title'],old['body'],old['event_at_ms'],old['updated_at_ms']]);
            db.execute('UPDATE entries SET title=?,body=?,event_at_ms=?,updated_at_ms=?,version=? WHERE id=? AND version=? AND deleted_at_ms IS NULL',
              [change['title'],change['body'],change['eventAtMs'],max(JournalVault._now(),old['updated_at_ms'] as int),next,id,version]);
            if(db.updatedRows!=1)throw const CloudInboundRejected();
            MetadataFixtureStore._putAnnotation(db,id,next,change);
            injectFailure?.call('after_rich_edit_before_receipt');
            db.execute('UPDATE cloud_entry_map SET local_version=?,remote_revision=? WHERE target_id=? AND local_version=? AND remote_revision=?',
              [next,h.expectedRevision+1,h.targetId,version,h.expectedRevision]);
            if(db.updatedRows!=1)throw const CloudInboundRejected();
            db.execute('INSERT INTO cloud_inbox_receipt VALUES(?,?,?,?,?,?,?,?)',[row.sequence,row.head,h.operationId,operation.digest,h.targetId,h.expectedRevision+1,wire,'applied']);
            db.execute('UPDATE cloud_checkpoint SET cursor=?,head=? WHERE singleton=1 AND cursor=?',[row.sequence,row.head,current.cursor]);
            if(db.updatedRows!=1)throw const CloudInboundRejected();
            for(final (table,op) in journalWrites){_refreeze(db,table,op,false);}
            for(final (table,op) in cloudWrites){_refreeze(db,table,op,true);}
            await MetadataFixtureStore._validate(MetadataFixtureStore._capture(db));
            final mediaAfter=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
            if(jsonEncode(mediaBefore)!=jsonEncode(mediaAfter))throw const CloudInboundRejected();
            if(_checkpoint(db).last?.matches(row,operation)!=true)throw const CloudInboundRejected();
            kind=CloudApplyKind.applied;
          }
        }
        _verify(db);
        injectFailure?.call('before_rich_edit_commit');db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_rich_edit_commit');return kind;
    }finally{db.close();}
  }
}
