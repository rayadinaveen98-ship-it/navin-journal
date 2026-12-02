part of 'journal_vault.dart';

/// A verified, separate encrypted candidate, never a live vault. Caller
/// owns its private parent, destination key/identity and subsequent durable
/// activation protocol. No readiness marker or auto-promotion here.
class MediaRestoreCandidate {
  const MediaRestoreCandidate._(this.directory,this.vaultId,this.recordCount);
  final Directory directory;
  final String vaultId;
  final int recordCount;
  String get databasePath=>directory.path+Platform.pathSeparator+'journal.sqlite3';
  Directory get mediaDirectory=>Directory(directory.path+Platform.pathSeparator+'media');
}

class MediaArchiveFixtureStore {
  static const candidatePrefix='.navin-v5-candidate-';
  static const maxSpoolBytes=StreamingMediaArchive.maxMediaTotal+32*1024*1024;

  /// Fixture-only encrypted file spool. Caller passes a trusted, unique,
  /// private path. Exclusive create prevents overwriting existing files.
  /// Success requires a full authenticated reread, not just file existence.
  /// Failed/uncertain spool is left for explicit reconciliation.
  static Future<Map<String,Object>> exportVerifiedSpool({
    required String path,required TestVaultKey key,required EncryptedMediaStore media,
    required RecoveryKey recoveryKey,required File spool})async{
    final parent=spool.parent;
    if(await FileSystemEntity.type(parent.path,followLinks:false)!=FileSystemEntityType.directory||
      await FileSystemEntity.type(spool.path,followLinks:false)!=FileSystemEntityType.notFound){
      throw const ArchiveRejected();
    }
    await spool.create(exclusive:true);
    final output=await spool.open(mode:FileMode.writeOnly);
    var length=0;
    try{
      await export(path:path,key:key,media:media,recoveryKey:recoveryKey,write:(bytes)async{
        if(bytes.length>ChunkedMediaCodec.chunkBytes||length+bytes.length>maxSpoolBytes){
          throw const ArchiveRejected();
        }
        await output.writeFrom(bytes);length+=bytes.length;
      });
      await output.flush();
    }finally{await output.close();}
    final input=await spool.open(mode:FileMode.read);
    final digest=Sha256().newHashSink();
    var consumed=0;
    try{
      if(await input.length()!=length)throw const ArchiveRejected();
      await StreamingMediaArchive().verify(recoveryKey:recoveryKey,read:(maximum)async{
        final bytes=await input.read(maximum);
        consumed+=bytes.length;digest.add(bytes);return bytes;
      });
      if(consumed!=length)throw const ArchiveRejected();
    }finally{digest.close();await input.close();}
    final hex=(await digest.hash()).bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
    return {'length':length,'sha256':hex};
  }
  static ArchiveMediaRecord _row(Map<String,Object?> m)=>ArchiveMediaRecord(
    identity:MediaBlobIdentity(entryId:m['entryId'] as String,
      attachmentId:m['attachmentId'] as String,plaintextLength:m['length'] as int),
    name:m['name'] as String,mime:m['mime'] as String,retired:m['retired']==true);
  static Map<String,Object?> _liveMap(Map<String,Object?> m)=>
    Map<String,Object?>.of(m)..remove('retired');

  static Uint8List _material(TestVaultKey key){
    final hex=key.hex;
    return Uint8List.fromList(List.generate(32,(i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
  }

  /// Compare all authenticated plaintext bytes and metadata independently
  /// against a quarantined destination. Caller owns exclusive lease.
  static Future<Map<String,Object>> compareV5({required Directory candidate,
    required TestVaultKey key,required String vaultId,required RecoveryKey recoveryKey,
    required MediaRead read})async{
    final material=_material(key);
    MediaVaultKeys? keys;
    VerifiedMediaReader? reader;
    try{
      final derived=await MediaVaultKeys.derive(material,vaultId);keys=derived;
      final media=EncryptedMediaStore(root:Directory(candidate.path+'/media'),keys:derived);
      final inspection=await MediaCatalogMigration.inspectFixture(
        path:candidate.path+'/journal.sqlite3',key:key,media:media,
        verifyFiles:false,includeRetired:true);
      final byId={for(final m in inspection.manifests)m['attachmentId'] as String:m};
      final verified=await StreamingMediaArchive().verify(recoveryKey:recoveryKey,
        read:read,sink:(r,offset,bytes)async{
          if(offset==0){
            if(reader!=null)throw const ArchiveRejected();
            final row=byId[r.identity.attachmentId];
            if(row==null||row['retired']==true)throw const ArchiveRejected();
            reader=await media.openVerifiedReader(_liveMap(row));
          }
          final current=reader;
          if(current==null||current.manifest.identity.attachmentId!=r.identity.attachmentId){
            throw const ArchiveRejected();
          }
          final copy=await current.readAt(offset,bytes.length);
          try{
            if(copy.length!=bytes.length)throw const ArchiveRejected();
            var diff=0;
            for(var i=0;i<copy.length;i++){diff|=copy[i]^bytes[i];}
            if(diff!=0)throw const ArchiveRejected();
          }finally{copy.fillRange(0,copy.length,0);}
          if(offset+bytes.length==r.identity.plaintextLength){await current.close();reader=null;}
        });
      if(reader!=null||!MetadataArchiveRestorer.equivalent(
        verified.textMetadata,inspection.textMetadata)||
        !MetadataArchiveRestorer._same(verified.records.map((r)=>r.toMap()).toList(),
          inspection.manifests.map((m)=>_row(m).toMap()).toList())){
        throw const ArchiveRejected();
      }
      final files=verified.records.where((r)=>!r.retired)
        .map((r)=>r.identity.attachmentId+'.njm').toSet();
      final actual=(await media.inventory()).toSet();
      if(files.length!=actual.length||!files.containsAll(actual))throw const ArchiveRejected();
      final s=verified.textMetadata;
      return {'journals':(s['journals'] as List).length,'entries':(s['entries'] as List).length,
        'revisions':(s['revisions'] as List).length,'attachments':files.length,
        'writable':(s['journals'] as List).any((j)=>j['archived']==false&&j['deletedAtMs']==null),
        'unknownProvenance':s['legacyConflictProvenance']=='legacyV2Unknown'};
    }finally{
      try{await reader?.close();}finally{keys?.destroy();material.fillRange(0,material.length,0);}
    }
  }

  /// Require successful checkpoint and closed DB; never manually unlink WAL.
  static Future<void> checkpointCandidate(Directory candidate,TestVaultKey key)async{
    final path=candidate.path+'/journal.sqlite3';
    final db=MetadataMigration._open(path,key,readOnly:false);
    try{
      MediaCatalogMigration._verifySchema(db);
      final rows=db.select('PRAGMA wal_checkpoint(TRUNCATE)');
      if(rows.length!=1||rows.single.columnAt(0)!=0)throw const ArchiveRejected();
      final mode=db.select('PRAGMA journal_mode=DELETE');
      if(mode.length!=1||mode.single.columnAt(0)!='delete')throw const ArchiveRejected();
    }finally{db.close();}
    for(final suffix in ['-wal','-shm','-journal']){
      if(await FileSystemEntity.type(path+suffix,followLinks:false)!=FileSystemEntityType.notFound){
        throw const ArchiveRejected();
      }
    }
  }

  /// Requires exclusive source lease for the ENTIRE export. Includes
  /// retired identities (not retired bytes), even for purged entries.
  /// Caller independently verifies the written archive before reporting it.
  static Future<void> export({required String path,required TestVaultKey key,
    required EncryptedMediaStore media,required RecoveryKey recoveryKey,
    required MediaWrite write})async{
    final inspection=await MediaCatalogMigration.inspectFixture(path:path,key:key,
      media:media,verifyFiles:false,includeRetired:true);
    await _exportInspection(inspection:inspection,media:media,recoveryKey:recoveryKey,write:write);
  }

  // Shared content-only export primitive. Schema-5 callers must also
  // retain the separately authenticated cloud ledger under the same lease.
  static Future<void> _exportInspection({required MediaCatalogInspection inspection,
    required EncryptedMediaStore media,required RecoveryKey recoveryKey,required MediaWrite write})async{
    final byId={for(final m in inspection.manifests)m['attachmentId'] as String:m};
    final records=inspection.manifests.map(_row).toList()
      ..sort((a,b)=>a.identity.attachmentId.compareTo(b.identity.attachmentId));
    VerifiedMediaReader? reader;
    try{
      await StreamingMediaArchive().export(recoveryKey:recoveryKey,
        textMetadata:inspection.textMetadata,records:records,write:write,
        source:(r,offset,maximum)async{
          if(offset==0){
            if(reader!=null)throw const ArchiveRejected();
            reader=await media.openVerifiedReader(_liveMap(byId[r.identity.attachmentId]!));
          }
          final current=reader;
          if(current==null||current.manifest.identity.attachmentId!=r.identity.attachmentId){
            throw const ArchiveRejected();
          }
          final bytes=await current.readAt(offset,maximum);
          if(bytes.isEmpty){await current.close();reader=null;}
          return bytes;
        });
    }finally{await reader?.close();}
  }

  /// Restore from V5 into a new uniquely named candidate under a trusted
  /// private parent. The archive footer + EOF must pass before any catalog
  /// commit. Files are re-encrypted with destination vault keys and verified
  /// against the streamed plaintext digest. No existing target is accepted.
  /// A process death can leave an unmarked candidate; it is NOT active.
  static Future<MediaRestoreCandidate> prepareV5({required Directory privateParent,
    required TestVaultKey destinationKey,required String destinationVaultId,
    required RecoveryKey recoveryKey,required MediaRead read,
    void Function(String checkpoint)? injectFailure})async{
    final parent=privateParent.absolute;
    if(await FileSystemEntity.type(parent.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const ProductRestoreRejected();
    }
    final material=_material(destinationKey);
    MediaVaultKeys? keys;
    Directory? candidate;
    MediaRestoreWriter? writer;
    try{
      final derived=await MediaVaultKeys.derive(material,destinationVaultId);keys=derived;
      candidate=await parent.createTemp(candidatePrefix);
      final dbPath=candidate.path+Platform.pathSeparator+'journal.sqlite3';
      final media=EncryptedMediaStore(root:await Directory(candidate.path+
        Platform.pathSeparator+'media').create(),keys:derived,injectFailure:injectFailure);
      final manifests=<String,MediaFileManifest>{};
      final verified=await StreamingMediaArchive().verify(recoveryKey:recoveryKey,
        read:read,sink:(r,offset,bytes)async{
          if(offset==0){
            if(writer!=null||manifests.containsKey(r.identity.attachmentId))throw const ArchiveRejected();
            writer=await media.beginRestoreFixture(identity:r.identity,name:r.name,mime:r.mime);
          }
          final current=writer;
          if(current==null||current.identity.attachmentId!=r.identity.attachmentId){
            throw const ArchiveRejected();
          }
          await current.append(offset,bytes);
          if(offset+bytes.length==r.identity.plaintextLength){
            manifests[r.identity.attachmentId]=await current.finish();
            writer=null;
          }
        });
      if(writer!=null)throw const ProductRestoreRejected();
      injectFailure?.call('after_v5_footer_verified');
      final text=verified.textMetadata;
      final vault=JournalVault.open(dbPath,key:destinationKey,create:true);
      try{await vault.importV3IntoEmpty(MetadataArchiveRestorer._base(text));}
      finally{vault.close();}
      await MetadataMigration.prepareFixture(path:dbPath,key:destinationKey);
      final store=MetadataFixtureStore(path:dbPath,key:destinationKey);
      await MetadataArchiveRestorer()._populate(store,text);
      // Build schema4 catalog in one transaction; no temporary legacy media.
      final db=MetadataMigration._open(dbPath,destinationKey,readOnly:false);
      try{
        db.execute('BEGIN IMMEDIATE');
        try{
          MetadataMigration._verify(db,MetadataMigration.preparedVersion);
          MediaCatalogMigration._create(db);
          for(final row in verified.records){
            final id=row.identity.attachmentId;
            if(row.retired){
              final retired=await MediaFileManifest.restoredRetiredFixture(derived,
                row.identity,row.name,row.mime);
              db.execute('INSERT INTO '+MediaCatalogMigration._table+
                '(attachment_id,entry_id,live_entry_id,manifest_json,retired) VALUES(?,?,NULL,?,1)',
                [id,row.identity.entryId,jsonEncode(retired.toMap())]);
            }else{
              final live=manifests.remove(id);
              if(live==null||live.identity.entryId!=row.identity.entryId||
                live.identity.plaintextLength!=row.identity.plaintextLength||
                live.name!=row.name||live.mime!=row.mime)throw const ProductRestoreRejected();
              await media.verify(live.toMap());
              MediaCatalogMigration._insert(db,live);
            }
          }
          if(manifests.isNotEmpty)throw const ProductRestoreRejected();
          MediaCatalogMigration._freeze(db);db.userVersion=MediaCatalogMigration.version;
          MediaCatalogMigration._verifySchema(db);
          await MediaCatalogMigration._records(db,media,verifyFiles:false);
          injectFailure?.call('before_v5_candidate_catalog_commit');
          db.execute('COMMIT');
        }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      }finally{db.close();}
      final independent=await MediaCatalogMigration.inspectFixture(path:dbPath,
        key:destinationKey,media:media,includeRetired:true);
      if(!MetadataArchiveRestorer.equivalent(text,independent.textMetadata)||
        !MetadataArchiveRestorer._same(
          verified.records.map((r)=>r.toMap()).toList(),
          independent.manifests.map((m)=>_row(m).toMap()).toList())){
        throw const ProductRestoreRejected();
      }
      final expectedFiles=verified.records.where((r)=>!r.retired)
        .map((r)=>r.identity.attachmentId+'.njm').toSet();
      final actualFiles=(await media.inventory()).toSet();
      if(expectedFiles.length!=actualFiles.length||!expectedFiles.containsAll(actualFiles)){
        throw const ProductRestoreRejected();
      }
      injectFailure?.call('after_v5_candidate_verified');
      return MediaRestoreCandidate._(candidate,destinationVaultId,verified.records.length);
    }catch(_){
      // This path has NEVER been activated or published. Only the uniquely
      // created candidate may be removed; no caller-supplied vault touched.
      try{await writer?.abort();}finally{
        if(candidate!=null&&await FileSystemEntity.type(candidate.path,followLinks:false)==FileSystemEntityType.directory){
          await candidate.delete(recursive:true);
        }
      }
      throw const ProductRestoreRejected();
    }finally{
      material.fillRange(0,material.length,0);keys?.destroy();
    }
  }

  /// V2/V3/V4 retain exact existing authenticated dispatch; no attempt to
  /// interpret a failed V5 archive as a legacy format. Migrate only a newly
  /// restored fixture under the caller's private parent.
  static Future<MediaRestoreCandidate> prepareLegacy({required Directory privateParent,
    required TestVaultKey destinationKey,required String destinationVaultId,
    required RecoveryKey recoveryKey,required Uint8List archive})async{
    final parent=privateParent.absolute;
    if(await FileSystemEntity.type(parent.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const ProductRestoreRejected();
    }
    final verified=await ProductArchiveV4Codec().verify(recoveryKey:recoveryKey,archive:archive);
    final material=_material(destinationKey);
    MediaVaultKeys? keys;
    Directory? container;
    try{
      final derived=await MediaVaultKeys.derive(material,destinationVaultId);keys=derived;
      container=await parent.createTemp(candidatePrefix);
      final candidate=Directory(container.path+Platform.pathSeparator+'legacy-vault');
      await MetadataArchiveRestorer().restoreNew(encryptedArchive:archive,
        recoveryKey:recoveryKey,destinationKey:destinationKey,destination:candidate);
      final dbPath=candidate.path+Platform.pathSeparator+'journal.sqlite3';
      final media=EncryptedMediaStore(root:await Directory(candidate.path+
        Platform.pathSeparator+'media').create(),keys:derived);
      await MediaCatalogMigration.prepareFixture(path:dbPath,key:destinationKey,media:media);
      final result=await MediaCatalogMigration.inspectFixture(path:dbPath,key:destinationKey,media:media);
      final expected=Map<String,dynamic>.of(verified.snapshot)..['attachments']=<dynamic>[];
      if(!MetadataArchiveRestorer.equivalent(expected,result.textMetadata)||
        result.manifests.length!=(verified.snapshot['attachments'] as List).length){
        throw const ProductRestoreRejected();
      }
      for(final old in verified.snapshot['attachments'] as List){
        final m=result.manifests.singleWhere((m)=>m['attachmentId']==old['id']);
        if(m['entryId']!=old['entryId']||m['name']!=old['name']||m['mime']!=old['mime']){
          throw const ProductRestoreRejected();
        }
        await media.verifyLegacyPlaintext(m,old['sha256'] as String);
      }
      // The old V4 marker is NOT authority for a schema4 candidate.
      await File(candidate.path+Platform.pathSeparator+NativeRestorePublisher.markerName).delete();
      return MediaRestoreCandidate._(candidate,destinationVaultId,result.manifests.length);
    }catch(_){
      if(container!=null&&await FileSystemEntity.type(container.path,followLinks:false)==FileSystemEntityType.directory){
        await container.delete(recursive:true);
      }
      throw const ProductRestoreRejected();
    }finally{material.fillRange(0,material.length,0);keys?.destroy();}
  }
}
