/// Fresh schema-3 QA bootstrap, off the UI isolate. Never migrate an existing
/// user vault; the host must reserve an absent private destination first.
library;
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'metadata_editor_session.dart';

class MetadataVaultBootstrap {
  static Future<String> createFresh({
    required String path, required TestVaultKey key,
    required String journalName, required String displayName, required String cover,
  }) async {
    if (const bool.fromEnvironment('dart.vm.product')) {
      throw StateError('Metadata QA bootstrap not cleared for release');
    }
    final hex=key.hex;
    final bytes=Uint8List.fromList(List.generate(32,
      (i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
    final material=TransferableTypedData.fromList([bytes]);
    bytes.fillRange(0,bytes.length,0);
    return Isolate.run(() async {
      final raw=material.materialize().asUint8List();
      final owned=TestVaultKey.fromBytes(raw);
      raw.fillRange(0,raw.length,0);
      try {
        if (FileSystemEntity.typeSync(path,followLinks:false)!=FileSystemEntityType.notFound) {
          throw const JournalUnavailable();
        }
        final base=JournalVault.open(path,key:owned,create:true);
        try {} finally {base.close();}
        await MetadataMigration.prepareFixture(path:path,key:owned);
        final store=MetadataFixtureStore(path:path,key:owned);
        final id=MetadataEditorSession.newEntryId();
        await store.createJournal(journalId:id,name:journalName,cover:cover);
        await store.updateProfile(expectedName:'',expectedDefault:null,
          name:displayName,defaultJournalId:id);
        final state=await store.read();
        final profile=state['profile'] as Map;
        final journals=state['journals'] as List;
        final presentation=state['journalPresentation'] as List;
        if(journals.length!=1 || journals.single['id']!=id ||
           journals.single['name']!=journalName ||
           presentation.length!=1 || presentation.single['cover']!=cover ||
           profile['displayName']!=displayName || profile['defaultJournalId']!=id ||
           (state['entries'] as List).isNotEmpty)throw const JournalUnavailable();
        return id;
      } finally {owned.destroy();}
    });
  }
}
