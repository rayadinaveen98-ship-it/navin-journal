import 'dart:io';
import 'dart:typed_data';
import 'package:navin_journal_consumer/account/google_account_controller.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/data/metadata_consumer_vault.dart';
import 'package:navin_journal_consumer/first_run/first_run_controller.dart';
import 'package:navin_journal_key_lifecycle_spike/key_envelope_coordinator.dart';

// Deliberately noncryptographic test double. No production key custody claim.
class _FixtureProtector implements DeviceKeyProtector {
  final aliases=<String>{};
  @override Future<void> provision(String alias) async {
    if(!aliases.add(alias))throw StateError('Duplicate alias');
  }
  @override Future<WrappedSecret> wrap(String alias,Uint8List dataKey,Uint8List aad) async{
    if(!aliases.contains(alias))throw StateError('Missing alias');
    return WrappedSecret(List.filled(12,0),List<int>.of(dataKey),List.filled(16,0));
  }
  @override Future<Uint8List> unwrap(String alias,WrappedSecret wrapped,Uint8List aad) async{
    if(!aliases.contains(alias))throw StateError('Missing alias');
    return Uint8List.fromList(wrapped.ciphertext);
  }
  @override Future<void> retire(String alias) async{aliases.remove(alias);}
}
class _AccountPort implements GoogleAccountPort{
  _AccountPort(this.current);
  GoogleAccount? current;
  @override Future<bool> available()async=>true;
  @override Future<GoogleAccount?> confirm()async=>current;
  @override Future<GoogleAccount?> signIn()async=>current;
  @override Future<bool> signOut()async{current=null;return true;}
}
void main(){
  late Directory root;
  late _FixtureProtector protector;
  MetadataConsumerVault? vault;
  MetadataConsumerVault make()=>MetadataConsumerVault(privateRoot:() async=>root,protector:protector);
  setUp((){root=Directory.systemTemp.createTempSync('nj-meta-consumer-');protector=_FixtureProtector();vault=make();});
  tearDown(() async{await vault?.close();root.deleteSync(recursive:true);});
  const request=FirstJournalRequest(journalName:'Fictional journal',displayName:'Sample',cover:JournalCover.clay);
  test('fresh setup creates persistent profile and cover, reopens with same alias',() async{
    expect(await vault!.inspect(),VaultPresence.absent);
    await vault!.createFirstJournal(request);
    expect(await vault!.inspect(),VaultPresence.ready);
    expect(protector.aliases,hasLength(1));
    await vault!.close();vault=make();
    expect(await vault!.inspect(),VaultPresence.ready);
    final state=await vault!.worker.catalog();
    expect(state['profile']['displayName'],'Sample');
    expect(state['journalPresentation'][0]['cover'],'clay');
    expect(state['profile']['defaultJournalId'],state['journals'][0]['id']);
  });
  test('local cloud readiness never grants activation for a linked legacy journal',()async{
    await vault!.createFirstJournal(request);
    const account=GoogleAccount(project:'fixture-project',uid:'fictional-a',subject:'subject-a',
      email:'fictional@example.test',name:'Sample',created:false);
    expect(await vault!.readLocalCloudReadiness(),LocalCloudReadiness.unlinked);
    await vault!.linkConfirmedAccount(account,_AccountPort(account));
    expect(await vault!.readLocalCloudReadiness(),LocalCloudReadiness.legacyJournal);
  });
  test('linked media QA journal still requires enrollment and service verification',()async{
    await vault!.close();
    vault=MetadataConsumerVault(privateRoot:()async=>root,protector:protector,mediaQa:true);
    await vault!.createFirstJournal(request);
    const account=GoogleAccount(project:'fixture-project',uid:'fictional-a',subject:'subject-a',
      email:'fictional@example.test',name:'Sample',created:false);
    await vault!.linkConfirmedAccount(account,_AccountPort(account));
    expect(await vault!.readLocalCloudReadiness(),LocalCloudReadiness.linkedNotActivated);
    await vault!.suspend();
    expect(await vault!.readLocalCloudReadiness(),LocalCloudReadiness.localRecoveryPending);
  });
  test('explicit binding survives reopen and signout without modifying journal',()async{
    await vault!.createFirstJournal(request);
    const account=GoogleAccount(project:'fixture-project',uid:'fictional-a',subject:'subject-a',
      email:'fictional@example.test',name:'Sample',created:false);
    const other=GoogleAccount(project:'fixture-project',uid:'fictional-b',subject:'subject-b',
      email:'other@example.test',name:'Other',created:false);
    final port=_AccountPort(account);
    final before=await vault!.worker.catalog();
    expect(await vault!.readAccountBinding(),isNull);
    await vault!.linkConfirmedAccount(account,port);
    await port.signOut();
    expect((await vault!.readAccountBinding())!.matches(account.binding),isTrue);
    await vault!.close();vault=make();
    expect(await vault!.inspect(),VaultPresence.ready);
    expect((await vault!.readAccountBinding())!.matches(account.binding),isTrue);
    port.current=other;
    await expectLater(vault!.linkConfirmedAccount(other,port),throwsStateError);
    await expectLater(vault!.linkConfirmedAccount(account,port),throwsStateError);
    expect(await vault!.worker.catalog(),before);
    expect(protector.aliases,hasLength(1));
  });
  test('existing old vault is not overwritten or treated as absent',() async{
    final old=Directory(root.path+'/consumer-vault-v1')..createSync();
    final sentinel=File(old.path+'/ready-v1')..writeAsStringSync('1');
    expect(await vault!.inspect(),VaultPresence.inconsistent);
    await expectLater(vault!.createFirstJournal(request),throwsStateError);
    expect(sentinel.readAsStringSync(),'1');
    expect(protector.aliases,isEmpty);
  });
  test('interrupted reservation blocks new creation',() async{
    File(root.path+'/consumer-metadata-creation-v3').writeAsStringSync('pending');
    expect(await vault!.inspect(),VaultPresence.recoveryPending);
    await expectLater(vault!.createFirstJournal(request),throwsStateError);
    expect(protector.aliases,isEmpty);
  });
  test('V5 recovery reservation blocks fresh journal and remains after reopen',()async{
    final marker=File(root.path+'/.navin-v5-verified-'+List.filled(32,'a').join()+'.reservation');
    await marker.writeAsString(List.filled(32,'a').join(),flush:true);
    expect(await vault!.inspect(),VaultPresence.recoveryPending);
    await expectLater(vault!.createFirstJournal(request),throwsStateError);
    expect(protector.aliases,isEmpty);
    await vault!.close();vault=make();
    expect(await vault!.inspect(),VaultPresence.recoveryPending);
    expect(await marker.exists(),isTrue);
    expect(await Directory(root.path+'/consumer-vault-v1').exists(),isFalse);
  });
  test('explicit media QA creates schema4 and reopens without new alias',()async{
    await vault!.close();
    vault=MetadataConsumerVault(privateRoot:()async=>root,protector:protector,mediaQa:true);
    expect(await vault!.inspect(),VaultPresence.absent);
    await vault!.createFirstJournal(request);
    expect(vault!.worker.mediaFixture,isTrue);
    expect(await File(root.path+'/consumer-vault-v1/ready-v4').readAsString(),'4');
    await vault!.close();
    vault=MetadataConsumerVault(privateRoot:()async=>root,protector:protector,mediaQa:true);
    expect(await vault!.inspect(),VaultPresence.ready);
    expect(vault!.worker.mediaFixture,isTrue);
    expect(protector.aliases,hasLength(1));
  });
  test('media QA opens existing schema3 without automatic migration',()async{
    await vault!.createFirstJournal(request);
    await vault!.close();
    vault=MetadataConsumerVault(privateRoot:()async=>root,protector:protector,mediaQa:true);
    expect(await vault!.inspect(),VaultPresence.ready);
    expect(vault!.worker.mediaFixture,isFalse);
    expect(await File(root.path+'/consumer-vault-v1/ready-v3').exists(),isTrue);
    expect(await Directory(root.path+'/consumer-vault-v1/media').exists(),isFalse);
  });
  test('activation cannot replace an existing active slot',()async{
    await vault!.createFirstJournal(request);
    const op='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
    final reservation=File(root.path+'/.navin-v5-verified-'+op+'.reservation');
    await reservation.writeAsString(op,flush:true);
    final envelope=await Directory(root.path+'/.navin-v5-envelope-'+op).create();
    await File(envelope.path+'/envelope.json').writeAsString('fixture',flush:true);
    final candidate=await Directory(root.path+'/.navin-v5-verified-'+op).create();
    final active=Directory(root.path+'/consumer-vault-v1');
    await expectLater(NativeRestorePublisher().activateMediaCandidate(candidate:candidate,
      envelope:envelope,activeDestination:active,reservation:reservation),
      throwsA(isA<NativeRestorePublicationUnavailable>()));
    expect(await File(active.path+'/ready-v3').readAsString(),'3');
    expect(await reservation.exists(),isTrue);
  });
  test('poisoned worker is replaced on explicit inspect, not reset',()async{
    await vault!.createFirstJournal(request);
    final old=vault!.worker;
    await expectLater(old.entry('missing'),throwsA(anything));
    expect(old.requiresReopen,true);
    expect(await vault!.inspect(),VaultPresence.ready);
    expect(identical(vault!.worker,old),false);
    expect(vault!.worker.requiresReopen,false);
    expect((await vault!.worker.catalog())['journals'][0]['name'],request.journalName);
    expect(protector.aliases,hasLength(1));
  });
  test('unconfirmed key retirement leaves erase marker and blocks new setup',()async{
    await vault!.createFirstJournal(request);
    await expectLater(vault!.eraseLocalVault((aliases)async=>false),throwsStateError);
    final marker=File(root.path+'/consumer-metadata-erase-v3');
    expect(await marker.readAsString(),'approved-local-erase-v3');
    expect(await vault!.inspect(),VaultPresence.recoveryPending);
    await expectLater(vault!.createFirstJournal(request),throwsStateError);
    expect(protector.aliases,hasLength(1));
    expect(await Directory(root.path+'/consumer-vault-v1').exists(),true);
  });
  test('second adapter cannot acquire same root',() async{
    expect(await vault!.inspect(),VaultPresence.absent);
    final second=make();
    try{await expectLater(second.inspect(),throwsStateError);}finally{await second.close();}
  });
}
