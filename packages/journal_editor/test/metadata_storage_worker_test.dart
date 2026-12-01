import 'dart:io';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

void main() {
  late Directory dir;
  late String path,journal;
  late TestVaultKey key;
  MetadataStorageWorker? worker;
  const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  setUp(() async {
    dir=Directory.systemTemp.createTempSync('nj-meta-worker-');
    path=dir.path+'/vault.db'; key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try { journal=v.createJournal('Fictional journal'); } finally { v.close(); }
    await MetadataMigration.prepareFixture(path:path,key:key);
    worker=await MetadataStorageWorker.open(path,key:key);
  });
  tearDown(() async {
    await worker?.close(); worker=null; key.destroy(); dir.deleteSync(recursive:true);
  });
  Map<String,Object?> fields()=>{'entryId':id,'journalId':journal,'title':'Test',
    'body':'తెలుగు example','eventAtMs':null,'mood':'calm','tags':['Cinema'],
    'favorite':true,'spans':[{'start':0,'end':2,'marks':['bold']}]};
  test('worker saves and reopens metadata; catalog omits bodies',() async {
    await worker!.createEntry(fields());
    final catalog=await worker!.catalog();
    expect(catalog['entries'][0].containsKey('body'),isFalse);
    expect(catalog['annotations'][0]['tags'],['Cinema']);
    expect(catalog['annotations'][0].containsKey('spans'),isFalse);
    expect(await worker!.edit({...fields(),'expectedVersion':1,'mood':'happy'}),2);
    await worker!.close();
    worker=await MetadataStorageWorker.open(path,key:key);
    final opened=await worker!.entry(id);
    expect(opened['entry']['body'],'తెలుగు example');
    expect(opened['annotations'][0]['mood'],'calm');
    expect(opened['annotations'][1]['mood'],'happy');
    await expectLater(worker!.edit({...fields(),'expectedVersion':1}),throwsA(isA<MetadataWorkerConflict>()));
  });
  test('profile changes and encrypted archive readback',() async {
    await worker!.createEntry(fields());
    await worker!.updateProfile(expectedName:'',expectedDefault:null,name:'Fictional',defaultJournalId:journal);
    final recovery=RecoveryKey.random();
    try {
      final archive=await worker!.exportV4(recovery);
      final result=await ProductArchiveV4Codec().verify(recoveryKey:recovery,archive:archive);
      expect(result.snapshot['profile']['displayName'],'Fictional');
      expect(result.snapshot['entries'][0]['id'],id);
    } finally { recovery.destroy(); }
  });
  test('overlapping commands reject rather than silently queue writes',() async {
    final pending=worker!.createEntry(fields());
    await expectLater(worker!.createEntry(fields()),throwsA(isA<MetadataWorkerUnavailable>()));
    await pending;
    expect((await worker!.catalog())['entries'],hasLength(1));
  });
  test('unknown storage failure requires close and authoritative reopen',() async {
    await worker!.createEntry(fields());
    await expectLater(worker!.edit({...fields(),'expectedVersion':1,'mood':'invalid'}),
      throwsA(isA<MetadataWorkerUnknownAcknowledgement>()));
    expect(worker!.requiresReopen,isTrue);
    await expectLater(worker!.catalog(),throwsA(isA<MetadataWorkerUnavailable>()));
    await worker!.close();
    worker=await MetadataStorageWorker.open(path,key:key);
    expect((await worker!.entry(id))['entry']['version'],1);
  });
  test('key constructor copies and checks raw bytes',() {
    final raw=List<int>.filled(32,7);
    final recovery=RecoveryKey.fromBytes(raw);
    raw[0]=0;
    expect(recovery.snapshot()[0],7);
    recovery.destroy();
    expect(()=>RecoveryKey.fromBytes([1]),throwsA(isA<ArchiveRejected>()));
  });
}
