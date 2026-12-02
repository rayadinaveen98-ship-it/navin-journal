import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/account_binding_store.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_lifecycle_store.dart';
void main(){
  test('account receipt requires exact purge first; local data remains',()async{
    final root=await Directory.systemTemp.createTemp('nj-lifecycle-');
    final dek=Uint8List.fromList(List.filled(32,7));
    final account=VaultAccountBinding(project:'fixture-project',uid:'fixture',subject:'fixture-google');
    final binding=AccountBindingStore(root,'1'.padLeft(32,'0'));
    final scope=CloudNamespace('2'.padLeft(32,'0'),1);
    try{
      await binding.bind(dek,account);
      final local=File(root.path+'/journal-fixture');await local.writeAsString('fictional');
      final store=CloudLifecycleStore(binding);
      final i=await store.begin(dek:dek,account:account,scope:scope,action:CloudLifecycleAction.account,
        explicitApproval:true,localHistoryPreserved:true);
      Map<String,dynamic> receipt(String status)=>{'status':status,'request':i.requestId,'vault':scope.vaultId,
        'retiredEpoch':1,'fencedEpoch':2,'intent':'account'};
      expect(await CloudLifecycleStore.blocksCloud(root),true);
      await expectLater(store.recordIdentityDeletion(dek:dek,account:account,scope:scope,
        verifiedReceipt:receipt('identity-deleted')),throwsA(isA<CloudLifecycleRejected>()));
      await store.recordPurge(dek:dek,account:account,scope:scope,verifiedReceipt:receipt('purged'));
      await store.recordIdentityDeletion(dek:dek,account:account,scope:scope,verifiedReceipt:receipt('identity-deleted'));
      expect(await CloudLifecycleStore(binding).status(dek:dek,account:account,scope:scope),CloudLifecycleStatus.identityDeleted);
      expect(await local.readAsString(),'fictional');
      expect((await binding.read(dek))!.matches(account),true);
    }finally{dek.fillRange(0,dek.length,0);await root.delete(recursive:true);}
  });
}
