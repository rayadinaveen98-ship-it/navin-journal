import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/staged_product_restore.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v3.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

void main(){
  late Directory dir,destination;
  late TestVaultKey originalKey,newKey;
  late RecoveryKey recovery;
  late MetadataFixtureStore store;
  late Uint8List archive;
  late Map<String,dynamic> expected;
  setUp(() async{
    dir=Directory.systemTemp.createTempSync('nj-v4-restore-');
    destination=Directory(dir.path+'/restored');
    originalKey=TestVaultKey.random();newKey=TestVaultKey.random();recovery=RecoveryKey.random();
    final path=dir.path+'/original.db';
    final v=JournalVault.open(path,key:originalKey,create:true);
    late String journal,id;
    try{
      journal=v.createJournal('Fictional తెలుగు');
      id=v.createEntry(journalId:journal,title:'Earlier',body:'Earlier page');
      v.editEntry(id:id,expectedVersion:1,journalId:journal,title:'Saved',body:'Current page',eventAtMs:null);
      v.preserveConflictCopy(operationId:'edit-00112233445566778899aabbccddeeff',
        sourceEntryId:id,journalId:journal,expectedOriginalVersion:1,title:'Copy',body:'Separate draft');
      await v.attachMedia(entryId:id,filename:'sample.bin',mime:'application/octet-stream',
        bytes:Uint8List.fromList([1,2,3,4]));
    }finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:originalKey);
    store=MetadataFixtureStore(path:path,key:originalKey);
    await store.editEntry(entryId:id,expectedVersion:2,title:'Saved',body:'తెలుగు 🌿',
      eventAtMs:1600000000000,mood:'calm',tags:['Cinema','తెలుగు'],favorite:true,
      spans:[{'start':0,'end':2,'marks':['bold']}]);
    await store.updateProfile(expectedName:'',expectedDefault:null,name:'Fictional name',defaultJournalId:journal);
    await store.updateCover(journalId:journal,expectedCover:'sage',cover:'clay');
    expected=await store.read();
    archive=await store.exportV4(recovery);
  });
  tearDown((){archive.fillRange(0,archive.length,0);recovery.destroy();originalKey.destroy();newKey.destroy();dir.deleteSync(recursive:true);});
  Future<void> restore({MetadataArchiveRestorer? engine,RecoveryKey? key}) =>
    (engine??MetadataArchiveRestorer()).restoreNew(encryptedArchive:archive,recoveryKey:key??recovery,
      destinationKey:newKey,destination:destination);

  test('V4 independently encrypted restore preserves exact records and metadata',() async{
    await restore();
    expect(await NativeRestorePublisher.isReady(destination),isTrue);
    final path=destination.path+'/journal.sqlite3';
    final state=await MetadataMigration.inspectFixture(path:path,key:newKey);
    expect(MetadataArchiveRestorer.equivalent(expected,state),isTrue);
    expect(MetadataArchiveRestorer.equivalent(expected,await store.read()),isTrue);
    await expectLater(MetadataMigration.inspectFixture(path:path,key:originalKey),throwsA(isA<VaultUnlockFailed>()));
    expect(()=>JournalVault.open(path,key:newKey),throwsA(isA<JournalUnavailable>()));
    await expectLater(ProductArchiveV3Codec().verify(recoveryKey:recovery,archive:archive),throwsA(isA<ArchiveRejected>()));
  });
  test('wrong key rejected before any staging',() async{
    final wrong=RecoveryKey.random();
    final before=dir.listSync().map((f)=>f.path).toSet();
    try{await expectLater(restore(key:wrong),throwsA(isA<ArchiveRejected>()));}finally{wrong.destroy();}
    expect(dir.listSync().map((f)=>f.path).toSet(),before);
  });
  test('existing destination remains untouched',() async{
    destination.createSync();
    final sentinel=File(destination.path+'/sentinel')..writeAsStringSync('keep');
    await expectLater(restore(),throwsA(isA<ProductRestoreRejected>()));
    expect(sentinel.readAsStringSync(),'keep');
  });
  for(final checkpoint in ['after_v4_base_import','after_import_v4_annotation','after_v4_verify_before_publish']){
    test('prepublication failure '+checkpoint+' leaves no target',() async{
      await expectLater(restore(engine:MetadataArchiveRestorer(injectFailure:(point){
        if(point==checkpoint)throw StateError('Injected fault');
      })),throwsA(isA<ProductRestoreRejected>()));
      expect(destination.existsSync(),isFalse);
      expect(dir.listSync().where((f)=>f.path.split('/').last.startsWith(NativeRestorePublisher.stagePrefix)),isEmpty);
      expect(MetadataArchiveRestorer.equivalent(expected,await store.read()),isTrue);
    });
  }
  test('ambiguous acknowledgement after rename retains complete destination',() async{
    await expectLater(restore(engine:MetadataArchiveRestorer(injectFailure:(point){
      if(point=='after_atomic_noreplace_rename')throw StateError('Lost ACK');
    })),throwsA(isA<ProductRestoreRejected>()));
    expect(MetadataArchiveRestorer.equivalent(expected,await MetadataMigration.inspectFixture(
      path:destination.path+'/journal.sqlite3',key:newKey)),isTrue);
    await expectLater(restore(),throwsA(isA<ProductRestoreRejected>()));
  });
}
