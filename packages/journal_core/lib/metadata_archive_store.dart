part of 'journal_vault.dart';

/// Authenticated V4 fixture restore into an ABSENT directory. Not an active
/// consumer restore/merge. Caller provides an independently generated test DEK
/// and a trusted private parent. No plaintext file or fallback rename.
class MetadataArchiveRestorer {
  final void Function(String checkpoint)? injectFailure;
  MetadataArchiveRestorer({this.injectFailure});
  static const databaseName='journal.sqlite3';

  static bool _same(Object? a,Object? b){
    if(a is Map && b is Map){
      return a.length==b.length && a.keys.every((k)=>b.containsKey(k)&&_same(a[k],b[k]));
    }
    if(a is List && b is List){
      if(a.length!=b.length)return false;
      for(var i=0;i<a.length;i++){if(!_same(a[i],b[i]))return false;}
      return true;
    }
    return a==b;
  }

  /// Ignore export timestamp only; collection row ordering is not semantic
  /// except for ordered contents inside a record (tags/spans).
  static bool equivalent(Map<String,dynamic> a,Map<String,dynamic> b){
    if(a.keys.toSet().difference(b.keys.toSet()).isNotEmpty ||
      b.keys.toSet().difference(a.keys.toSet()).isNotEmpty)return false;
    const groups=['journals','entries','revisions','attachments','conflictCopyReceipts',
      'annotations','journalPresentation'];
    for(final field in a.keys){
      if(field=='exportedAtUtc')continue;
      if(groups.contains(field)){
        String id(dynamic row){
          if(field=='revisions'||field=='annotations'){
            return jsonEncode([row['entryId'],row['version']]);
          }
          if(field=='conflictCopyReceipts')return row['operationId'] as String;
          if(field=='journalPresentation')return row['journalId'] as String;
          return row['id'] as String;
        }
        final aa=List<dynamic>.of(a[field] as List)..sort((x,y)=>id(x).compareTo(id(y)));
        final bb=List<dynamic>.of(b[field] as List)..sort((x,y)=>id(x).compareTo(id(y)));
        if(!_same(aa,bb))return false;
      }else if(!_same(a[field],b[field]))return false;
    }
    return true;
  }

  static Map<String,dynamic> _base(Map<String,dynamic> source) =>
    Map<String,dynamic>.from(source)
      ..remove('annotations')..remove('journalPresentation')..remove('profile')
      ..remove('legacyConflictProvenance')..['format']=ProductSnapshotV3Codec.format;

  Future<void> _populate(MetadataFixtureStore store,Map<String,dynamic> source) async {
    await store._mutate((db,before){
      // This is a newly imported, prepared staging vault, never a user vault.
      if((before['annotations'] as List).isNotEmpty ||
         !_same(before['profile'],{'displayName':'','defaultJournalId':null}) ||
         !equivalent(_base(source),_base(before)))throw const JournalUnavailable();
      for(final row in source['annotations'] as List){
        // Preserve even explicit default annotation rows exactly.
        db.execute('''INSERT INTO entry_annotations(entry_id,version,mood,tags_json,favorite,spans_json)
          VALUES(?,?,?,?,?,?)''',[row['entryId'],row['version'],row['mood'],
          jsonEncode(row['tags']),row['favorite']==true?1:0,jsonEncode(row['spans'])]);
        injectFailure?.call('after_import_v4_annotation');
      }
      db.execute('DELETE FROM journal_presentation');
      for(final row in source['journalPresentation'] as List){
        db.execute('INSERT INTO journal_presentation(journal_id,cover,sort_order) VALUES(?,?,?)',
          [row['journalId'],row['cover'],row['order']]);
      }
      final profile=source['profile'] as Map;
      db.execute('UPDATE journal_profile SET display_name=?,default_journal_id=?,provenance_origin=? WHERE singleton=1',
        [profile['displayName'],profile['defaultJournalId'],source['legacyConflictProvenance']]);
      if(!equivalent(source,MetadataFixtureStore._capture(db)))throw const JournalUnavailable();
    });
  }

  Future<void> restoreNew({
    required Uint8List encryptedArchive,required RecoveryKey recoveryKey,
    required TestVaultKey destinationKey,required Directory destination,
  }) async {
    // Entire source authenticated/validated before creating staging files.
    final verified=await ProductArchiveV4Codec().verify(recoveryKey:recoveryKey,archive:encryptedArchive);
    final source=verified.snapshot;
    final parent=destination.parent.absolute;
    final target=destination.absolute;
    if(destination.path.trim().isEmpty ||
      await FileSystemEntity.type(parent.path,followLinks:false)!=FileSystemEntityType.directory ||
      await FileSystemEntity.type(target.path,followLinks:false)!=FileSystemEntityType.notFound){
      throw const ProductRestoreRejected();
    }
    Directory? stage;
    try{
      stage=await parent.createTemp(NativeRestorePublisher.stagePrefix);
      final dbPath=stage.path+Platform.pathSeparator+databaseName;
      injectFailure?.call('after_v4_stage_created');
      final writer=JournalVault.open(dbPath,key:destinationKey,create:true,injectFailure:injectFailure);
      try{await writer.importV3IntoEmpty(_base(source));}finally{writer.close();}
      injectFailure?.call('after_v4_base_import');
      await MetadataMigration.prepareFixture(path:dbPath,key:destinationKey,injectFailure:injectFailure);
      final store=MetadataFixtureStore(path:dbPath,key:destinationKey,injectFailure:injectFailure);
      await _populate(store,source);
      injectFailure?.call('after_v4_metadata_import');
      final readback=await MetadataMigration.inspectFixture(path:dbPath,key:destinationKey);
      if(!equivalent(source,readback))throw const ProductRestoreRejected();
      injectFailure?.call('after_v4_verify_before_publish');
      await NativeRestorePublisher().publish(staging:stage,destination:target,injectFailure:injectFailure);
      // Only report success after independent reopen at the published path.
      final published=await MetadataMigration.inspectFixture(
        path:target.path+Platform.pathSeparator+databaseName,key:destinationKey);
      if(!equivalent(source,published))throw const ProductRestoreRejected();
    }catch(_){
      throw const ProductRestoreRejected();
    }finally{
      // After rename a failed fsync/readback is ambiguous. Never delete the
      // destination; only remove our still-present, original staging path.
      if(stage!=null && await FileSystemEntity.type(stage.path,followLinks:false)==FileSystemEntityType.directory){
        await stage.delete(recursive:true);
      }
    }
  }
}
