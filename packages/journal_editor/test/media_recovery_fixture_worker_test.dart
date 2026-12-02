import 'dart:io';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_editor/media_recovery_fixture_worker.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

const sourceId='11111111111111111111111111111111';
const destinationId='22222222222222222222222222222222';
const operation='33333333333333333333333333333333';
const attachment='44444444444444444444444444444444';
void main(){
  test('authenticate, reserve, publish and independently compare non-active V5 fixture',()async{
    final root=await Directory.systemTemp.createTemp('nj-v5-worker-');
    final sourceKey=TestVaultKey.random(),destinationKey=TestVaultKey.random();
    final recovery=RecoveryKey.random();
    MediaVaultKeys? keys;
    try{
      final path=root.path+'/source.db';
      final v=JournalVault.open(path,key:sourceKey,create:true);
      late String entry;
      try{final j=v.createJournal('Fictional journal');
        entry=v.createEntry(journalId:j,title:'Page',body:'తెలుగు fixture');
      }finally{v.close();}
      await MetadataMigration.prepareFixture(path:path,key:sourceKey);
      await MetadataFixtureStore(path:path,key:sourceKey).attachMedia(id:attachment,entryId:entry,
        expectedVersion:1,name:'Fixture.wav',mime:'audio/wav',bytes:Uint8List.fromList([1,2,3]));
      final hex=sourceKey.hex;
      final raw=Uint8List.fromList(List.generate(32,(i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
      final derived=await MediaVaultKeys.derive(raw,sourceId);keys=derived;
      raw.fillRange(0,raw.length,0);
      final media=EncryptedMediaStore(root:await Directory(root.path+'/media').create(),keys:derived);
      await MediaCatalogMigration.prepareFixture(path:path,key:sourceKey,media:media);
      final spool=File(root.path+'/nj-v5-'+operation+'.njr');
      final receipt=await MediaArchiveFixtureStore.exportVerifiedSpool(path:path,key:sourceKey,
        media:media,recoveryKey:recovery,spool:spool);
      final length=receipt['length'] as int,digest=receipt['sha256'] as String;
      final auth=await MediaRecoveryFixtureWorker.authenticateV5(spool:spool,length:length,
        sha256:digest,privateParent:root,recoveryKey:recovery);
      expect(auth['attachments'],1);
      await expectLater(MediaRecoveryFixtureWorker.authenticateV5(spool:spool,length:length,
        sha256:List.filled(64,'0').join(),privateParent:root,recoveryKey:recovery),
        throwsA(isA<ArchiveRejected>()));
      final reservation=File(root.path+'/.navin-v5-verified-'+operation+'.reservation');
      await reservation.create(exclusive:true);await reservation.writeAsString(operation,flush:true);
      final report=await MediaRecoveryFixtureWorker.prepareV5(spool:spool,length:length,
        sha256:digest,privateParent:root,operationId:operation,recoveryKey:recovery,
        destinationKey:destinationKey,vaultId:destinationId);
      expect(report['candidatePath'],root.path+'/.navin-v5-verified-'+operation);
      final checked=await MediaRecoveryFixtureWorker.compareV5(spool:spool,length:length,
        sha256:digest,privateParent:root,operationId:operation,recoveryKey:recovery,
        destinationKey:destinationKey,vaultId:destinationId);
      expect(checked,auth);
      expect(await Directory(root.path+'/consumer-vault-v1').exists(),isFalse);
    }finally{
      keys?.destroy();sourceKey.destroy();destinationKey.destroy();recovery.destroy();
      await root.delete(recursive:true);
    }
  },timeout:Timeout(Duration(minutes:5)));
}
