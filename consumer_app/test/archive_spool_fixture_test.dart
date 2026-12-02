import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/recovery/archive_spool_fixture.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory root;
  setUp(()async{root=await Directory.systemTemp.createTemp('nj-archive-spool-');});
  tearDown(()async{
    messenger.setMockMethodCallHandler(ArchiveSpoolFixture.channel,null);
    await root.delete(recursive:true);
  });
  final digest=List.filled(64,'a').join();
  test('strict receipt length and digest',(){
    final good=ArchiveSpoolReceipt.parse({'length':3,'sha256':digest});
    expect(good.matches(ArchiveSpoolReceipt.parse({'length':3,'sha256':digest})),isTrue);
    expect(()=>ArchiveSpoolReceipt.parse({'length':0,'sha256':digest}),throwsA(isA<ArchiveRejected>()));
    expect(()=>ArchiveSpoolReceipt.parse({'length':3,'sha256':'bad'}),throwsA(isA<ArchiveRejected>()));
  });
  test('cancelled picker has no confirmed import',()async{
    messenger.setMockMethodCallHandler(ArchiveSpoolFixture.channel,(_)async=>null);
    expect(await ArchiveSpoolFixture(privateRoot:()async=>root).import(),isNull);
    expect(await root.list().toList(),isEmpty);
  });
  test('import returns bounded private ciphertext spool, not a restored vault',()async{
    messenger.setMockMethodCallHandler(ArchiveSpoolFixture.channel,(call)async{
      expect(call.method,'import');
      final token=call.arguments['token'] as String;
      expect(token,hasLength(32));
      await File(root.path+'/nj-v5-'+token+'.njr').writeAsBytes([1,2,3],flush:true);
      return {'length':3,'sha256':digest};
    });
    final result=await ArchiveSpoolFixture(privateRoot:()async=>root).import();
    expect(result!.receipt.length,3);
    expect(await result.file.length(),3);
  });
  test('mismatched spool length is not confirmed',()async{
    messenger.setMockMethodCallHandler(ArchiveSpoolFixture.channel,(call)async{
      final token=call.arguments['token'] as String;
      await File(root.path+'/nj-v5-'+token+'.njr').writeAsBytes([1]);
      return {'length':3,'sha256':digest};
    });
    await expectLater(ArchiveSpoolFixture(privateRoot:()async=>root).import(),
      throwsA(isA<ArchiveRejected>()));
  });
}
