import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_backup_schedule.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';

void main(){
  late Directory root;
  late BackupScheduleStore store;
  final scope=CloudNamespace('11111111111111111111111111111111',1);
  final key=Uint8List.fromList(List.filled(32,7));
  final at=DateTime.utc(2026,12,2,10);
  Future<BackupScheduleStore> open()=>BackupScheduleStore.open(root:root,scope:scope,deviceDek:key);
  setUp(()async{root=await Directory.systemTemp.createTemp('nj-schedule-');store=await open();});
  tearDown(()async{store.close();await root.delete(recursive:true);});
  BackupDue due(DateTime time,{bool auth=true,bool online=true,bool wifi=true})=>
    store.state.due(now:time,authorized:auth,online:online,wifi:wifi);
  test('off by default, durable daily preference and authorization/network gating',()async{
    expect(due(at),BackupDue.disabled);
    await store.configure(frequency:BackupFrequency.daily,wifiOnly:true,now:at);
    final tomorrow=at.add(const Duration(days:1));
    expect(due(at),BackupDue.notDue);
    expect(due(tomorrow,auth:false),BackupDue.blocked);
    expect(due(tomorrow,online:false),BackupDue.blocked);
    expect(due(tomorrow,wifi:false),BackupDue.blocked);
    expect(due(tomorrow),BackupDue.ready);
    store.close();store=await open();
    expect(store.state.nextDueAt,tomorrow);expect(store.state.lastVerifiedAt,isNull);
  });
  test('weekly interval, Wi-Fi change preserves anchor, backward clock fails closed',()async{
    await store.configure(frequency:BackupFrequency.weekly,wifiOnly:true,now:at);
    await store.configure(frequency:BackupFrequency.weekly,wifiOnly:false,now:at.add(const Duration(hours:1)));
    expect(due(at),BackupDue.clockUncertain);
    expect(due(at.add(const Duration(days:6))),BackupDue.notDue);
    expect(due(at.add(const Duration(days:7)),wifi:false),BackupDue.ready);
  });
  test('wrong epoch, tampered event and uncertain stage reject',()async{
    await store.configure(frequency:BackupFrequency.daily,wifiOnly:true,now:at);
    await expectLater(BackupScheduleStore.open(root:root,scope:CloudNamespace(scope.vaultId,2),deviceDek:key),
      throwsA(isA<BackupScheduleRejected>()));
    final file=File(root.path+'/schedule-00000001.enc');
    final bytes=await file.readAsBytes();bytes[15]^=1;
    await file.writeAsBytes(bytes,flush:true);
    await expectLater(open(),throwsA(isA<BackupScheduleRejected>()));
    bytes[15]^=1;await file.writeAsBytes(bytes,flush:true);
    await File(root.path+'/schedule-00000002.enc.stage').create();
    await expectLater(open(),throwsA(isA<BackupScheduleRejected>()));
  });
}
