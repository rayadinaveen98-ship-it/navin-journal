import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/account_binding_store.dart';
void main(){
  test('binding persists, rejects switch, wrong key and tamper',()async{
    final root=await Directory.systemTemp.createTemp('nj-binding-');
    final key=Uint8List.fromList(List.filled(32,7));
    final a=VaultAccountBinding(project:'fixture-project',uid:'fictional-a',subject:'subject-a');
    final b=VaultAccountBinding(project:'fixture-project',uid:'fictional-b',subject:'subject-b');
    final store=AccountBindingStore(root,'11111111111111111111111111111111');
    try{
      expect(await store.read(key),isNull);
      await store.bind(key,a);await store.bind(key,a);
      expect((await store.read(key))!.matches(a),isTrue);
      await expectLater(store.bind(key,b),throwsStateError);
      await expectLater(store.read(Uint8List(32)),throwsA(isA<Exception>()));
      final file=File(root.path+'/'+AccountBindingStore.filename);
      final bytes=await file.readAsBytes();bytes[15]^=1;
      await file.writeAsBytes(bytes,flush:true);
      await expectLater(store.read(key),throwsA(isA<Exception>()));
    }finally{key.fillRange(0,key.length,0);await root.delete(recursive:true);}
  });
  test('uncertain stage blocks account linking rather than auto retry',()async{
    final root=await Directory.systemTemp.createTemp('nj-binding-');
    try{
      await File(root.path+'/'+AccountBindingStore.stageName).create();
      await expectLater(AccountBindingStore(root,'11111111111111111111111111111111').read(Uint8List(32)),throwsStateError);
    }finally{await root.delete(recursive:true);}
  });
}
