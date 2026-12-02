import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_backup_publisher.dart';

String id(int i)=>i.toRadixString(16).padLeft(32,'0');
RetainedBackup row(int i,{bool pinned=false})=>RetainedBackup(id:id(i),sequence:i,pinned:pinned);
void main(){
  test('retention keeps two automatic points and pinned backup',(){
    expect(BackupRetention.candidates([row(1),row(2,pinned:true),row(3),row(4)],
      newlyVerifiedId:id(4)),[id(1)]);
  });
  test('no deletion candidate without newest verified point',(){
    expect(()=>BackupRetention.candidates([row(1),row(2)],newlyVerifiedId:id(3)),
      throwsA(isA<BackupPublicationRejected>()));
    expect(()=>BackupRetention.candidates([row(1),row(2)],newlyVerifiedId:id(1)),
      throwsA(isA<BackupPublicationRejected>()));
  });
  test('duplicate sequence or excessive pins rejected',(){
    expect(()=>BackupRetention.candidates([row(1),row(1)],newlyVerifiedId:id(1)),
      throwsA(isA<BackupPublicationRejected>()));
    expect(()=>BackupRetention.candidates([row(1,pinned:true),row(2,pinned:true)],newlyVerifiedId:id(2)),
      throwsA(isA<BackupPublicationRejected>()));
  });
}
