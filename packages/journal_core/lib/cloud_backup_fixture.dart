part of 'journal_vault.dart';

/// R07-E2a: provisional paired recovery point. V5 journal content stays
/// compatible; an authenticated encrypted companion preserves the exact
/// cloud ledger. No remote publication, resume, or restore activation.
/// Caller exclusively owns source vault and private spool for whole export.
/// Never treat either file alone as a complete cloud recovery point.
class CloudBackupFixture {
  static const maxLedgerBytes=16*1024*1024;
  static const maxArchiveBytes=MediaArchiveFixtureStore.maxSpoolBytes;
  static const _tables=<String,String>{
    'cloud_identity':'singleton','cloud_checkpoint':'singleton',
    'cloud_entry_map':'target_id','cloud_inbox_receipt':'sequence',
    'cloud_inbox_blocked':'singleton','cloud_local_capture':'operation_id',
    'cloud_retired_capture':'operation_id'
  };
  static Future<Uint8List> _derive(Uint8List root,CloudNamespace scope,String purpose)async{
    if(root.length!=32)throw const ArchiveRejected();
    final derived=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
      secretKey:SecretKey(root),nonce:ascii.encode('navin-journal|cloud|v1|'+scope.vaultId),
      info:ascii.encode('epoch:'+scope.epoch.toString()+'|'+purpose));
    final raw=await derived.extractBytes();
    try{return Uint8List.fromList(raw);}finally{try{raw.fillRange(0,raw.length,0);}on UnsupportedError{/* best effort */}}
  }
  static Future<RecoveryKey> _archiveKey(Uint8List root,CloudNamespace scope)async{
    final raw=await _derive(root,scope,'backup-archive-v5');
    try{return RecoveryKey.fromBytes(raw);}finally{raw.fillRange(0,raw.length,0);}
  }
  static List<int> _aad(CloudNamespace scope,String pointId,int length,String digest)=>utf8.encode(jsonEncode({
    'format':'NJR-CLOUD-LEDGER-1',...scope.toMap(),'point':pointId,
    'archiveLength':length,'archiveDigest':digest
  }));
  static Future<void> _checkSpool(Directory spool)async{
    if(await FileSystemEntity.type(spool.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const ArchiveRejected();
    }
  }
  static Future<void> _verifyOperations(Map<String,dynamic> ledger,CloudNamespace scope,Uint8List root)async{
    if(ledger.keys.toSet().length!=_tables.length||!ledger.keys.toSet().containsAll(_tables.keys)){
      throw const ArchiveRejected();
    }
    final identity=ledger['cloud_identity'];
    if(identity is! List||identity.length!=1||identity.single['vault']!=scope.vaultId||
      identity.single['epoch']!=scope.epoch)throw const ArchiveRejected();
    final ids=<String>{};
    for(final table in _tables.keys){
      final rows=ledger[table];
      if(rows is! List||rows.length>4096)throw const ArchiveRejected();
      if(!{'cloud_inbox_receipt','cloud_inbox_blocked','cloud_local_capture','cloud_retired_capture'}.contains(table))continue;
      for(final row in rows){
        if(row is! Map||row['wire'] is! String||row['operation_id'] is! String||
          row['digest'] is! String||!ids.add(row['operation_id'] as String))throw const ArchiveRejected();
        final wire=row['wire'] as String;
        if(utf8.encode(wire).length>CloudOperationCodec.maxWireBytes)throw const ArchiveRejected();
        final op=await CloudOperationCodec().parse(jsonDecode(wire) as Map<String,dynamic>);
        if(op.header.operationId!=row['operation_id']||op.digest!=row['digest']||
          (table!='cloud_inbox_blocked'&&op.header.targetId!=row['target_id'])||
          (table=='cloud_inbox_receipt'&&op.header.expectedRevision+1!=row['revision'])||
          ((table=='cloud_local_capture'||table=='cloud_retired_capture')&&
            op.header.expectedRevision!=row['base_revision']))throw const ArchiveRejected();
        final clear=await CloudOperationCodec().open(op,root,scope);
        clear.fillRange(0,clear.length,0);
      }
    }
  }
  static Future<Map<String,Object>> _verifyArchive(File file,RecoveryKey key,
    {Map<String,dynamic>? expectedText,List<ArchiveMediaRecord>? expectedMedia})async{
    if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file){
      throw const ArchiveRejected();
    }
    final input=await file.open();
    final hash=Sha256().newHashSink();
    var length=0;
    try{
      final expected=await input.length();
      if(expected<1||expected>maxArchiveBytes)throw const ArchiveRejected();
      final verified=await StreamingMediaArchive().verify(recoveryKey:key,read:(maximum)async{
        final bytes=await input.read(maximum);
        length+=bytes.length;if(length>maxArchiveBytes)throw const ArchiveRejected();
        hash.add(bytes);return bytes;
      });
      if(length!=expected||await input.length()!=expected||
        (expectedText!=null&&!MetadataArchiveRestorer.equivalent(expectedText,verified.textMetadata))||
        (expectedMedia!=null&&!MetadataArchiveRestorer._same(expectedMedia.map((r)=>r.toMap()).toList(),
          verified.records.map((r)=>r.toMap()).toList())))throw const ArchiveRejected();
    }finally{hash.close();await input.close();}
    final digest=(await hash.hash()).bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
    return {'length':length,'sha256':digest};
  }
  /// Verify both files independently; returns authenticated ledger for a
  /// trusted fixture caller, NOT permission to resume synchronization.
  /// A standalone V5 content archive is not a complete cloud recovery point.
  static Future<Map<String,dynamic>> verifyPair({required Directory spool,
    required CloudNamespace scope,required String pointId,required Uint8List recoverySecret})async{
    if(!CloudVaultPreparation._id(pointId)||recoverySecret.length!=32)throw const ArchiveRejected();
    await _checkSpool(spool);
    final root=Uint8List.fromList(recoverySecret);
    RecoveryKey? key;
    Uint8List? wrapping,wire;
    List<int>? clear;
    try{
      key=await _archiveKey(root,scope);
      final archive=await _verifyArchive(File(spool.path+'/journal.njr'),key);
      final file=File(spool.path+'/cloud-ledger.enc');
      if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file)throw const ArchiveRejected();
      final size=await file.length();
      if(size<29||size>maxLedgerBytes+28)throw const ArchiveRejected();
      wire=await file.readAsBytes();
      if(wire.length!=size)throw const ArchiveRejected();
      wrapping=await _derive(root,scope,'backup-ledger-v1|'+pointId);
      clear=await AesGcm.with256bits().decrypt(SecretBox(wire.sublist(12,size-16),
        nonce:wire.sublist(0,12),mac:Mac(wire.sublist(size-16))),secretKey:SecretKey(wrapping),
        aad:_aad(scope,pointId,archive['length'] as int,archive['sha256'] as String));
      final raw=utf8.decode(clear),ledger=jsonDecode(raw);
      if(ledger is! Map<String,dynamic>||jsonEncode(ledger)!=raw)throw const ArchiveRejected();
      await _verifyOperations(ledger,scope,root);
      return {'point':pointId,'archive':archive,'ledger':ledger,
        'ledgerLength':size,'ledgerDigest':await cloudCipherDigest(wire)};
    }catch(_){throw const ArchiveRejected();}
    finally{
      key?.destroy();root.fillRange(0,root.length,0);wrapping?.fillRange(0,wrapping.length,0);
      wire?.fillRange(0,wire.length,0);if(clear!=null){try{clear.fillRange(0,clear.length,0);}on UnsupportedError{/* best effort */}}
    }
  }

  /// Export into an EMPTY caller-owned private spool directory. Never
  /// overwrite either file. A fault retains provisional encrypted data,
  /// but only independent verifyPair establishes completeness. Ledger
  /// memory bound is provisional; excess fails without dropping records.
  static Future<Map<String,dynamic>> exportPair({required String path,required TestVaultKey key,
    required EncryptedMediaStore media,required CloudNamespace scope,required String pointId,
    required Uint8List recoverySecret,required Directory spool,void Function(String)? injectFailure})async{
    if(!CloudVaultPreparation._id(pointId)||recoverySecret.length!=32)throw const ArchiveRejected();
    await _checkSpool(spool);
    if(!await spool.list(followLinks:false).isEmpty)throw const ArchiveRejected();
    final root=Uint8List.fromList(recoverySecret);
    RecoveryKey? archiveKey;
    Uint8List? wrapping,clear;
    Database? handle;
    try{
      archiveKey=await _archiveKey(root,scope);
      final db=MetadataMigration._open(path,key,readOnly:true);handle=db;
      db.execute('PRAGMA temp_store = MEMORY');db.execute('BEGIN');
      CloudVaultPreparation._verify(db,scope.vaultId,scope.epoch);
      final metadata=MediaCatalogMigration._metadata(db,DateTime.now().toUtc().toIso8601String());
      await MediaCatalogMigration._validateMetadata(metadata);
      final records=await MediaCatalogMigration._records(db,media,verifyFiles:true,includeRetired:true);
      final ledger=<String,dynamic>{};
      // Bound wire material before allocating the combined JSON.
      var wireBytes=0;
      for(final table in _tables.keys){
        if(table=='cloud_inbox_receipt'||table=='cloud_inbox_blocked'||
          table=='cloud_local_capture'||table=='cloud_retired_capture'){
          wireBytes+=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS n FROM '+table).single['n'] as int;
          if(wireBytes>maxLedgerBytes)throw const ArchiveRejected();
        }
      }
      for(final pair in _tables.entries){
        ledger[pair.key]=db.select('SELECT * FROM '+pair.key+' ORDER BY '+pair.value)
          .map((r)=>Map<String,Object?>.from(r)).toList();
      }
      clear=Uint8List.fromList(utf8.encode(jsonEncode(ledger)));
      if(clear.length>maxLedgerBytes)throw const ArchiveRejected();
      await _verifyOperations(ledger,scope,root);
      final archiveFile=File(spool.path+'/journal.njr');
      await archiveFile.create(exclusive:true);
      final output=await archiveFile.open(mode:FileMode.writeOnly);
      var length=0;
      try{
        await MediaArchiveFixtureStore._exportInspection(inspection:MediaCatalogInspection._(metadata,records),
          media:media,recoveryKey:archiveKey,write:(bytes)async{
            length+=bytes.length;if(length>maxArchiveBytes)throw const ArchiveRejected();
            await output.writeFrom(bytes);
          });
        await output.flush();
      }finally{await output.close();}
      final expectedMedia=records.map(MediaArchiveFixtureStore._row).toList()
        ..sort((a,b)=>a.identity.attachmentId.compareTo(b.identity.attachmentId));
      final archive=await _verifyArchive(archiveFile,archiveKey,expectedText:metadata,expectedMedia:expectedMedia);
      if(archive['length']!=length)throw const ArchiveRejected();
      injectFailure?.call('after_cloud_backup_archive_verified');
      wrapping=await _derive(root,scope,'backup-ledger-v1|'+pointId);
      final box=await AesGcm.with256bits().encrypt(clear,secretKey:SecretKey(wrapping),
        aad:_aad(scope,pointId,length,archive['sha256'] as String));
      final ledgerFile=File(spool.path+'/cloud-ledger.enc');
      await ledgerFile.create(exclusive:true);
      await ledgerFile.writeAsBytes([...box.nonce,...box.cipherText,...box.mac.bytes],flush:true);
      db.execute('COMMIT');db.close();handle=null;
      injectFailure?.call('after_cloud_backup_pair_written');
      final result=await verifyPair(spool:spool,scope:scope,pointId:pointId,recoverySecret:root);
      if(jsonEncode(result['ledger'])!=jsonEncode(ledger)||result['archive']['sha256']!=archive['sha256']){
        throw const ArchiveRejected();
      }
      // Only receipt metadata leaves export, not the ledger itself.
      return Map<String,dynamic>.of(result)..remove('ledger');
    }finally{
      handle?.close();archiveKey?.destroy();root.fillRange(0,root.length,0);
      wrapping?.fillRange(0,wrapping.length,0);clear?.fillRange(0,clear.length,0);
    }
  }
  /// Validate the archived routing ledger against the restored journal,
  /// inside a rollback-only schema-5 transaction. The candidate remains
  /// schema 4, with no installed cloud identity, cursor or dispatch queue.
  static Future<void> _validateRestoredLedger({required MediaRestoreCandidate candidate,
    required TestVaultKey key,required CloudNamespace scope,required Map<String,dynamic> ledger,
    required Uint8List root})async{
    final db=MetadataMigration._open(candidate.databasePath,key,readOnly:false);
    try{
      db.execute('PRAGMA temp_store = MEMORY');
      db.execute('BEGIN IMMEDIATE');
      try{
        MediaCatalogMigration._verifySchema(db);
        CloudVaultPreparation._create(db);
        // Names and columns come only from the frozen local schema.
        // Do not interpolate untrusted archive keys into SQL.
        for(final table in _tables.keys){
          db.execute('DROP TRIGGER cloud_freeze_'+table+'_insert');
          final columns=db.select('PRAGMA table_info('+table+')')
            .map((r)=>r['name'] as String).toList();
          final rows=ledger[table] as List;
          for(final value in rows){
            if(value is! Map||value.length!=columns.length||
              !columns.every(value.containsKey))throw const ArchiveRejected();
            db.execute('INSERT INTO '+table+'('+columns.join(',')+') VALUES('+
              List.filled(columns.length,'?').join(',')+')',
              [for(final name in columns)value[name]]);
          }
          CloudVaultPreparation._freezeOne(db,table,'INSERT');
        }
        db.userVersion=CloudVaultPreparation.version;
        CloudVaultPreparation._verify(db,scope.vaultId,scope.epoch);
        final snapshot=MetadataFixtureStore._capture(db);
        await MetadataFixtureStore._validate(snapshot);
        // Verify every pending/retired capture against the exact saved
        // local version AND its preceding revision, not just AEAD.
        for(final table in ['cloud_local_capture','cloud_retired_capture']){
          for(final row in db.select('SELECT * FROM '+table)){
            final map=db.select('SELECT entry_id,local_version FROM cloud_entry_map WHERE target_id=?',[row['target_id']]).single;
            final id=map['entry_id'] as String,v=row['local_version'] as int;
            final saved=v==map['local_version']?MetadataFixtureStore._entryRow(db,id,v):
              db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,v]).single;
            final prior=db.select('SELECT * FROM revisions WHERE entry_id=? AND version=?',[id,v-1]).single;
            final op=await CloudOperationCodec().parse(jsonDecode(row['wire'] as String) as Map<String,dynamic>);
            final clear=await CloudOperationCodec().open(op,root,scope);
            try{
              final value=jsonDecode(utf8.decode(clear));
              final content=CloudVaultInboundFixture._content(saved,MetadataFixtureStore._annotation(snapshot,id,v));
              if(value is! Map<String,dynamic>||value.length!=content.length+2||
                value['format']!='NJR-RICH-EDIT-1'||!content.keys.every(value.containsKey)||
                await CloudVaultInboundFixture._digest(content)!=await CloudVaultInboundFixture._digest(
                  {for(final k in content.keys)k:value[k]})||
                value['baseDigest']!=await CloudVaultInboundFixture._digest(
                  CloudVaultInboundFixture._content(prior,MetadataFixtureStore._annotation(snapshot,id,v-1)))){
                throw const ArchiveRejected();
              }
            }finally{clear.fillRange(0,clear.length,0);}
          }
        }
        // Each mapped target must have contiguous acknowledged revisions.
        var high=0;
        final seen=<String,int>{};
        for(final row in db.select('SELECT * FROM cloud_inbox_receipt ORDER BY sequence')){
          final target=row['target_id'] as String;
          final revision=(seen[target]??0)+1;
          if(row['revision']!=revision||(row['head'] as int)<high||
            db.select('SELECT target_id FROM cloud_entry_map WHERE target_id=?',[target]).length!=1){
            throw const ArchiveRejected();
          }
          seen[target]=revision;high=row['head'] as int;
        }
        // Compare normalized SQL readback to exact archived records.
        for(final pair in _tables.entries){
          final actual=db.select('SELECT * FROM '+pair.key+' ORDER BY '+pair.value)
            .map((r)=>Map<String,Object?>.from(r)).toList();
          final expected=ledger[pair.key] as List;
          if(actual.length!=expected.length)throw const ArchiveRejected();
          for(var i=0;i<actual.length;i++){
            final archived=expected[i] as Map;
            if(actual[i].entries.any((p)=>!archived.containsKey(p.key)||archived[p.key]!=p.value)){
              throw const ArchiveRejected();
            }
          }
        }
      }finally{db.execute('ROLLBACK');}
      MediaCatalogMigration._verifySchema(db);
    }finally{db.close();}
  }

  /// Restore into a new, unmarked private quarantine container.
  /// The caller holds exclusive source/destination leases. Cloud ledger
  /// remains encrypted and is never promoted to a live queue. No account
  /// binding, consent, recovery root, or device credentials are restored.
  /// A later explicit reconciliation/activation protocol is mandatory.
  static Future<CloudRestoreQuarantine> prepareRestore({required Directory spool,
    required Directory privateParent,required TestVaultKey destinationKey,
    required String destinationVaultId,required CloudNamespace scope,
    required String pointId,required Uint8List recoverySecret,
    void Function(String)? injectFailure})async{
    if(recoverySecret.length!=32||
      await FileSystemEntity.type(privateParent.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const ArchiveRejected();
    }
    final root=Uint8List.fromList(recoverySecret);
    RecoveryKey? archiveKey;
    Directory? quarantine;
    try{
      final verified=await verifyPair(spool:spool,scope:scope,pointId:pointId,recoverySecret:root);
      archiveKey=await _archiveKey(root,scope);
      quarantine=await privateParent.createTemp('.navin-cloud-quarantine-');
      final source=File(spool.path+'/journal.njr');
      final input=await source.open();
      final hash=Sha256().newHashSink();
      var consumed=0;
      late final MediaRestoreCandidate candidate;
      try{
        candidate=await MediaArchiveFixtureStore.prepareV5(privateParent:quarantine,
          destinationKey:destinationKey,destinationVaultId:destinationVaultId,
          recoveryKey:archiveKey,read:(maximum)async{
            final bytes=await input.read(maximum);
            consumed+=bytes.length;
            if(consumed>maxArchiveBytes)throw const ArchiveRejected();
            hash.add(bytes);return bytes;
          });
      }finally{hash.close();await input.close();}
      final digest=(await hash.hash()).bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
      if(consumed!=verified['archive']['length']||digest!=verified['archive']['sha256']){
        throw const ArchiveRejected();
      }
      injectFailure?.call('after_cloud_restore_content');
      await _validateRestoredLedger(candidate:candidate,key:destinationKey,scope:scope,
        ledger:verified['ledger'] as Map<String,dynamic>,root:root);
      // Independently verify complete restored metadata and every media byte
      // against the authenticated archive, rechecking the exact source hash.
      final compareInput=await source.open();
      final compareHash=Sha256().newHashSink();
      var compared=0;
      try{
        await MediaArchiveFixtureStore.compareV5(candidate:candidate.directory,
          key:destinationKey,vaultId:destinationVaultId,recoveryKey:archiveKey,
          read:(maximum)async{
            final bytes=await compareInput.read(maximum);
            compared+=bytes.length;
            if(compared>maxArchiveBytes)throw const ArchiveRejected();
            compareHash.add(bytes);return bytes;
          });
      }finally{compareHash.close();await compareInput.close();}
      final comparedDigest=(await compareHash.hash()).bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
      if(compared!=consumed||comparedDigest!=digest)throw const ArchiveRejected();
      // Retain exact authenticated ciphertext, outside the journal database.
      final ledgerSource=File(spool.path+'/cloud-ledger.enc');
      if(await FileSystemEntity.type(ledgerSource.path,followLinks:false)!=FileSystemEntityType.file||
        await ledgerSource.length()!=verified['ledgerLength'])throw const ArchiveRejected();
      final bytes=await ledgerSource.readAsBytes();
      try{
        if(bytes.length!=verified['ledgerLength']||await cloudCipherDigest(bytes)!=verified['ledgerDigest']){
          throw const ArchiveRejected();
        }
        final preserved=File(quarantine.path+'/cloud-ledger.enc');
        await preserved.create(exclusive:true);
        await preserved.writeAsBytes(bytes,flush:true);
        final reread=await preserved.readAsBytes();
        try{if(await cloudCipherDigest(reread)!=verified['ledgerDigest'])throw const ArchiveRejected();}
        finally{reread.fillRange(0,reread.length,0);}
      }finally{bytes.fillRange(0,bytes.length,0);}
      await MediaArchiveFixtureStore.checkpointCandidate(candidate.directory,destinationKey);
      injectFailure?.call('after_cloud_restore_ledger_verified');
      return CloudRestoreQuarantine._(quarantine,candidate,scope,pointId,
        consumed,digest,verified['ledgerDigest'] as String);
    }catch(_){
      // Only this invocation's unpublished quarantine can be cleaned up.
      if(quarantine!=null&&await FileSystemEntity.type(quarantine.path,followLinks:false)==FileSystemEntityType.directory){
        await quarantine.delete(recursive:true);
      }
      throw const ArchiveRejected();
    }finally{archiveKey?.destroy();root.fillRange(0,root.length,0);}
  }

}

 
/// Unpublished fixture result, NOT an activation or cloud authorization.
/// Archive digest/length are required for later companion authentication.
/// Reopening after process death requires fresh verification; this receipt
/// is intentionally not a persisted readiness marker.
class CloudRestoreQuarantine {
  const CloudRestoreQuarantine._(this.directory,this.candidate,this.scope,this.pointId,
    this.archiveLength,this.archiveDigest,this.ledgerDigest);
  final Directory directory;
  final MediaRestoreCandidate candidate;
  final CloudNamespace scope;
  final String pointId,archiveDigest,ledgerDigest;
  final int archiveLength;
  bool get cloudAuthorized=>false;
}
