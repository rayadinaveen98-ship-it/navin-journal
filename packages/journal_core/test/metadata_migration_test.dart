import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

void main(){
  late Directory dir;
  late String path;
  late TestVaultKey key;
  late Map<String,dynamic> before;
  setUp(() async {
    dir=Directory.systemTemp.createTempSync('nj-metadata-fixture-');
    path=dir.path+'/journal.sqlite3';
    key=TestVaultKey.random();
    final vault=JournalVault.open(path,key:key,create:true);
    try{
      final a=vault.createJournal('Fictional తెలుగు');
      final b=vault.createJournal('Archive');
      final id=vault.createEntry(journalId:a,title:'Earlier',body:'Fictional text');
      vault.editEntry(id:id,expectedVersion:1,journalId:a,title:'Current',body:'తెలుగు 🌿',eventAtMs:1700000000000);
      vault.preserveConflictCopy(operationId:'edit-00112233445566778899aabbccddeeff',
        sourceEntryId:id,journalId:a,expectedOriginalVersion:1,title:'Separate',body:'Copy');
      await vault.attachMedia(entryId:id,filename:'fixture.bin',mime:'application/octet-stream',bytes:Uint8List.fromList([1,2,3]));
      vault.archiveJournal(b,archived:true);
      vault.trashJournal(b);
      before=vault.snapshotV3();
    }finally{vault.close();}
  });
  tearDown((){key.destroy();dir.deleteSync(recursive:true);});
  void sameBase(Map<String,dynamic> actual){
    for(final field in ['journals','entries','revisions','attachments','conflictCopyReceipts']){
      expect(actual[field],before[field]);
    }
  }
  test('prepare preserves records, read-only reopen, legacy refusal',() async{
    await MetadataMigration.prepareFixture(path:path,key:key);
    final state=await MetadataMigration.inspectFixture(path:path,key:key);
    sameBase(state);
    expect(state['annotations'],isEmpty);
    expect(state['legacyConflictProvenance'],'legacyV2Unknown');
    expect(state['journalPresentation'],hasLength(2));
    expect(state['profile'],{'displayName':'','defaultJournalId':null});
    expect(()=>JournalVault.open(path,key:key),throwsA(isA<JournalUnavailable>()));
    await expectLater(MetadataMigration.prepareFixture(path:path,key:key),throwsA(isA<JournalUnavailable>()));
    expect(String.fromCharCodes(File(path).readAsBytesSync()),isNot(contains('Fictional')));
  });
  for(final checkpoint in ['after_metadata_tables','after_metadata_defaults','before_metadata_commit']){
    test('transaction rollback at '+checkpoint,() async{
      await expectLater(MetadataMigration.prepareFixture(path:path,key:key,injectFailure:(point){
        if(point==checkpoint)throw StateError('Injected fault');
      }),throwsStateError);
      final vault=JournalVault.open(path,key:key);
      try{sameBase(vault.snapshotV3());}finally{vault.close();}
      await expectLater(MetadataMigration.inspectFixture(path:path,key:key),throwsA(isA<JournalUnavailable>()));
    });
  }
  test('lost acknowledgement requires inspection',() async{
    await expectLater(MetadataMigration.prepareFixture(path:path,key:key,injectFailure:(point){
      if(point=='after_metadata_commit')throw StateError('Lost ACK');
    }),throwsStateError);
    sameBase(await MetadataMigration.inspectFixture(path:path,key:key));
    await expectLater(MetadataMigration.prepareFixture(path:path,key:key),throwsA(isA<JournalUnavailable>()));
  });
  test('wrong key preserves original vault',() async{
    final wrong=TestVaultKey.random();
    try{await expectLater(MetadataMigration.prepareFixture(path:path,key:wrong),throwsA(isA<VaultUnlockFailed>()));}
    finally{wrong.destroy();}
    final vault=JournalVault.open(path,key:key);
    try{sameBase(vault.snapshotV3());}finally{vault.close();}
  });
  test('prepared schema refuses raw legacy writes',() async{
    await MetadataMigration.prepareFixture(path:path,key:key);
    final db=sqlite3.open(path);
    try{
      db.execute("PRAGMA cipher = 'chacha20'");
      db.execute("PRAGMA hexkey = '"+key.hex+"'");
      expect(()=>db.execute("UPDATE journals SET name='overwrite'"),throwsA(isA<SqliteException>()));
      expect(()=>db.execute("UPDATE journal_profile SET display_name='overwrite'"),throwsA(isA<SqliteException>()));
    }finally{db.close();}
    sameBase(await MetadataMigration.inspectFixture(path:path,key:key));
  });
}
