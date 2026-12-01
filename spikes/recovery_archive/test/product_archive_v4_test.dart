import 'dart:convert';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:cryptography/cryptography.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v4.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v3.dart';
import 'package:navin_journal_recovery_archive_spike/product_encrypted_archive.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'product_snapshot_v4_test.dart' show fixture, annotation;

Uint8List bytes(Object value) => Uint8List.fromList(utf8.encode(jsonEncode(value)));
Map<String,dynamic> wrapper(Uint8List value) =>
    jsonDecode(utf8.decode(value)) as Map<String,dynamic>;

void main() {
  final codec = ProductArchiveV4Codec();
  late RecoveryKey key;
  setUp(() => key = RecoveryKey.random());
  tearDown(() => key.destroy());

  Future<Map<String,dynamic>> metadata() async {
    final legacy = ProductArchiveV3Codec();
    final archive = await legacy.export(recoveryKey:key,snapshot:fixture());
    final result = await codec.verify(recoveryKey:key,archive:archive);
    return result.snapshot
      ..['annotations']=[annotation()]
      ..['profile']={'displayName':'Fictional identity','defaultJournalId':'j'}
      ..['journalPresentation']=[{'journalId':'j','cover':'clay','order':0}];
  }

  test('V4 exact metadata roundtrip; no private payload in wrapper',() async {
    final input=await metadata();
    final archive=await codec.export(recoveryKey:key,snapshot:input);
    final opened=await codec.verify(recoveryKey:key,archive:archive);
    expect(opened.sourceFormat,ProductArchiveV4Codec.format);
    expect(opened.isLegacy,isFalse);
    expect(opened.snapshot,input);
    expect(opened.hasUnknownHistoricalProvenance,isFalse);
    final text=utf8.decode(archive);
    expect(text, isNot(contains('Fictional identity')));
    expect(text, isNot(contains('తెలుగు')));
    expect(text, isNot(contains('annotations')));
    expect(wrapper(archive).keys.toSet(),{'format','algorithm','nonce','ciphertext','tag'});
  });

  test('legacy V2 origin stays unknown across subsequent V4 export',() async {
    final old=fixture()..remove('conflictCopyReceipts')..['format']=ProductSnapshotCodec.format;
    final archive=await ProductEncryptedArchiveCodec().export(recoveryKey:key,snapshot:old);
    final legacy=await codec.verify(recoveryKey:key,archive:archive);
    expect(legacy.sourceFormat,ProductEncryptedArchiveCodec.format);
    expect(legacy.isLegacy,isTrue);
    expect(legacy.hasUnknownHistoricalProvenance,isTrue);
    final next=await codec.export(recoveryKey:key,snapshot:legacy.snapshot);
    expect((await codec.verify(recoveryKey:key,archive:next)).hasUnknownHistoricalProvenance,isTrue);
  });

  test('V3 receipts remain exact when upgrading to V4',() async {
    final input=fixture();
    input['entries'].add({
      'id':'copy','journalId':'j','title':'Separate page','body':'Fictional copy',
      'createdAtMs':1700000002000,'updatedAtMs':1700000002000,
      'eventAtMs':null,'version':1,'deletedAtMs':null,
    });
    input['conflictCopyReceipts'].add({
      'operationId':'edit-00112233445566778899aabbccddeeff',
      'sourceEntryId':'e','expectedOriginalVersion':1,'competingOriginalVersion':2,
      'copyEntryId':'copy','journalId':'j','createdAtMs':1700000002000,
    });
    final archive=await ProductArchiveV3Codec().export(recoveryKey:key,snapshot:input);
    final opened=await codec.verify(recoveryKey:key,archive:archive);
    expect(opened.sourceFormat,ProductArchiveV3Codec.format);
    expect(opened.snapshot['conflictCopyReceipts'],input['conflictCopyReceipts']);
    final v4=await codec.export(recoveryKey:key,snapshot:opened.snapshot);
    expect((await codec.verify(recoveryKey:key,archive:v4)).snapshot,opened.snapshot);
  });

  test('wrong key and each authenticated component tamper rejected',() async {
    final archive=await codec.export(recoveryKey:key,snapshot:await metadata());
    final wrong=RecoveryKey.random();
    try {
      await expectLater(codec.verify(recoveryKey:wrong,archive:archive),throwsA(isA<ArchiveRejected>()));
    } finally {wrong.destroy();}
    for(final field in ['nonce','ciphertext','tag']){
      final changed=wrapper(archive);
      final data=base64Decode(changed[field] as String);
      data[0]^=1;
      changed[field]=base64Encode(data);
      await expectLater(codec.verify(recoveryKey:key,archive:bytes(changed)),throwsA(isA<ArchiveRejected>()));
    }
  });

  test('version relabel and old readers cannot discard metadata',() async {
    final archive=await codec.export(recoveryKey:key,snapshot:await metadata());
    final v3=await ProductArchiveV3Codec().export(recoveryKey:key,snapshot:fixture());
    final legacy=fixture()..remove('conflictCopyReceipts')..['format']=ProductSnapshotCodec.format;
    final v2=await ProductEncryptedArchiveCodec().export(recoveryKey:key,snapshot:legacy);
    for(final original in [archive,v3,v2]){
      for(final format in [ProductArchiveV4Codec.format,ProductArchiveV3Codec.format,ProductEncryptedArchiveCodec.format]){
        final changed=wrapper(original);
        if(changed['format']==format) continue;
        changed['format']=format;
        await expectLater(codec.verify(recoveryKey:key,archive:bytes(changed)),throwsA(isA<ArchiveRejected>()));
      }
    }
    await expectLater(ProductArchiveV3Codec().verify(recoveryKey:key,archive:archive),throwsA(isA<ArchiveRejected>()));
    await expectLater(ProductEncryptedArchiveCodec().verify(recoveryKey:key,archive:archive),throwsA(isA<ArchiveRejected>()));
    await expectLater(codec.export(recoveryKey:key,snapshot:fixture()),throwsA(isA<ProductSnapshotRejected>()));
  });

  test('malformed outer fields, duplicate keys and oversized input rejected',() async {
    final archive=await codec.export(recoveryKey:key,snapshot:await metadata());
    final bad=wrapper(archive)..['unknown']=true;
    final duplicate=Uint8List.fromList(utf8.encode(
      '{"format":"NJR-RECOVERY-4",'+utf8.decode(archive).substring(1)));
    for(final candidate in [
      bytes(bad),duplicate,bytes(wrapper(archive)..['algorithm']='wrong'),
      bytes(wrapper(archive)..['nonce']='AA=='),
      Uint8List(0),Uint8List(ProductSnapshotCodec.maxPayloadBytes*2+1),
    ]){
      await expectLater(codec.verify(recoveryKey:key,archive:candidate),throwsA(isA<ArchiveRejected>()));
    }
  });

  test('authenticated but invalid inner snapshot still rejected',() async {
    final invalid=await metadata();
    invalid['annotations'][0]['version']=999;
    final raw=key.snapshot();
    try {
      final box=await AesGcm.with256bits().encrypt(bytes(invalid),
        secretKey:SecretKey(raw),aad:utf8.encode('navin-journal|product-recovery|version-4'));
      final forged=bytes({'format':ProductArchiveV4Codec.format,'algorithm':'AES-256-GCM',
        'nonce':base64Encode(box.nonce),'ciphertext':base64Encode(box.cipherText),'tag':base64Encode(box.mac.bytes)});
      await expectLater(codec.verify(recoveryKey:key,archive:forged),throwsA(isA<ArchiveRejected>()));
    } finally {raw.fillRange(0,raw.length,0);}
  });
}
