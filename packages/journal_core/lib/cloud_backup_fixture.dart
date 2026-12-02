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
}
