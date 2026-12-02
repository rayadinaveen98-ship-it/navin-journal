import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/account_binding_store.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_recovery_store.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

void main(){
  late Directory root;
  late Uint8List dek;
  late RecoveryKey generated,reentered;
  late AccountBindingStore binding;
  late CloudRecoveryStore store;
  final account=VaultAccountBinding(project:'fixture-project',uid:'fictional-a',subject:'subject-a');
  final other=VaultAccountBinding(project:'fixture-project',uid:'fictional-b',subject:'subject-b');
  final ns=CloudNamespace('22222222222222222222222222222222',1);
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-recovery-');
    dek=Uint8List.fromList(List.filled(32,7));
    generated=RecoveryKey.random();reentered=RecoveryKey.parse(generated.exportForOfflineStorage());
    binding=AccountBindingStore(root,'11111111111111111111111111111111');
    await binding.bind(dek,account);store=CloudRecoveryStore(binding);
  });
  tearDown(()async{
    generated.destroy();reentered.destroy();dek.fillRange(0,dek.length,0);
    await root.delete(recursive:true);
  });
  Future<void> enroll({bool consent=true,RecoveryKey? confirmation,void Function(String)? fault})=>
    store.enroll(dek:dek,account:account,scope:ns,generated:generated,
      reentered:confirmation??reentered,explicitConsent:consent,injectFailure:fault);
  Future<CloudRecoveryMaterial?> read({CloudNamespace? scope,VaultAccountBinding? who,Uint8List? key})=>
    store.read(dek:key??dek,account:who??account,scope:scope??ns);
  test('explicit consent and exact portable key confirmation required',()async{
    final wrong=RecoveryKey.random();
    try{
      await expectLater(enroll(consent:false),throwsA(isA<CloudRecoveryRejected>()));
      await expectLater(enroll(confirmation:wrong),throwsA(isA<CloudRecoveryRejected>()));
      expect(await read(),isNull);
    }finally{wrong.destroy();}
  });
  test('reopen custody and derive distinct deterministic backup key',()async{
    await enroll();await enroll();
    final a=(await read())!,b=(await CloudRecoveryStore(binding).read(dek:dek,account:account,scope:ns))!;
    final ka=await a.backupKey(),kb=await b.backupKey();
    try{
      expect(a.snapshot(),generated.snapshot());
      expect(ka.snapshot(),kb.snapshot());expect(ka.snapshot(),isNot(equals(a.snapshot())));
      expect(await File(root.path+'/'+CloudRecoveryStore.filename).length(),60);
      a.destroy();expect(a.snapshot,throwsA(isA<CloudRecoveryRejected>()));
    }finally{a.destroy();b.destroy();ka.destroy();kb.destroy();}
  });
  test('wrong account, key, namespace, epoch and tampering rejected',()async{
    await enroll();
    await expectLater(read(who:other),throwsA(isA<CloudRecoveryRejected>()));
    await expectLater(read(key:Uint8List(32)),throwsA(isA<CloudRecoveryRejected>()));
    await expectLater(read(scope:CloudNamespace(ns.vaultId,2)),throwsA(isA<CloudRecoveryRejected>()));
    await expectLater(read(scope:CloudNamespace('33333333333333333333333333333333',1)),throwsA(isA<CloudRecoveryRejected>()));
    final file=File(root.path+'/'+CloudRecoveryStore.filename);
    final bytes=await file.readAsBytes();bytes[15]^=1;await file.writeAsBytes(bytes,flush:true);
    await expectLater(read(),throwsA(isA<CloudRecoveryRejected>()));
  });
  test('interrupted stage blocks authorization; no auto cleanup',()async{
    await expectLater(enroll(fault:(p){if(p=='after_recovery_stage')throw StateError('fixture');}),throwsA(isA<CloudRecoveryRejected>()));
    await expectLater(read(),throwsA(isA<CloudRecoveryRejected>()));
    await expectLater(enroll(),throwsA(isA<CloudRecoveryRejected>()));
    expect(await File(root.path+'/'+CloudRecoveryStore.stageName).exists(),true);
  });
  test('lost publication acknowledgement independently reopens exact record',()async{
    await expectLater(enroll(fault:(p){if(p=='after_recovery_publication')throw StateError('fixture');}),throwsA(isA<CloudRecoveryRejected>()));
    final material=(await read())!;
    try{expect(material.snapshot(),generated.snapshot());}finally{material.destroy();}
    await enroll();
  });
}
