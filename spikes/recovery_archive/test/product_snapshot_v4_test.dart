import 'dart:convert';
import 'package:test/test.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v3.dart';
import 'package:navin_journal_recovery_archive_spike/product_encrypted_archive.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

Map<String,dynamic> fixture() => {
  'format':ProductSnapshotV3Codec.format,
  'exportedAtUtc':DateTime.utc(2026,12,1).toIso8601String(),
  'journals':[{'id':'j','name':'Fictional journal','archived':false,'createdAtMs':1700000000000,'deletedAtMs':null}],
  'entries':[{'id':'e','journalId':'j','title':'Test','body':'తెలుగు 🌿 example',
    'createdAtMs':1700000000000,'updatedAtMs':1700000001000,'eventAtMs':null,'version':2,'deletedAtMs':null}],
  'revisions':[{'entryId':'e','version':1,'journalId':'j','title':'Test','body':'Earlier',
    'eventAtMs':null,'updatedAtMs':1700000000000}],
  'attachments':[],
  'conflictCopyReceipts':[],
};
Future<Map<String,dynamic>> upgraded() async {
  final key=RecoveryKey.random();
  try {
    final codec=ProductArchiveV3Codec();
    final archive=await codec.export(recoveryKey:key,snapshot:fixture());
    return await ProductSnapshotV4Codec().upgradeAuthenticatedLegacy(await codec.verify(recoveryKey:key,archive:archive));
  } finally {key.destroy();}
}
Map<String,dynamic> annotation()=>{'entryId':'e','version':2,'mood':'calm','tags':['Cinema','తెలుగు'],
  'favorite':true,'spans':[{'start':0,'end':3,'marks':['bold','italic']}]};
void main() {
  final codec=ProductSnapshotV4Codec();
  test('authenticated V3 conversion retains all original records',() async {
    final result=await upgraded();
    final base=fixture();
    for(final field in ['journals','entries','revisions','attachments','conflictCopyReceipts']){
      expect(result[field],base[field]);
    }
    expect(result['annotations'],isEmpty);
    expect(result['legacyConflictProvenance'],'ledgerPresent');
  });
  test('legacy V2 explicitly retains unknown provenance',() async {
    final key=RecoveryKey.random();
    try {
      final old=fixture()..remove('conflictCopyReceipts')..['format']=ProductSnapshotCodec.format;
      final archive=await ProductEncryptedArchiveCodec().export(recoveryKey:key,snapshot:old);
      final verified=await ProductArchiveV3Codec().verify(recoveryKey:key,archive:archive);
      final next=await codec.upgradeAuthenticatedLegacy(verified);
      expect(next['legacyConflictProvenance'],'legacyV2Unknown');
      expect(next['conflictCopyReceipts'],isEmpty);
      expect(old.containsKey('conflictCopyReceipts'),isFalse);
    } finally {key.destroy();}
  });
  test('roundtrip preserves Unicode, metadata and historical text',() async {
    final snapshot=await upgraded();
    snapshot['annotations']=[annotation()];
    snapshot['profile']={'displayName':'Sample','defaultJournalId':'j'};
    final result=await codec.decode(await codec.encode(snapshot));
    expect(result,snapshot);
    expect(result['entries'],fixture()['entries']);
  });
  test('reject stale references, duplicates, invalid marks and overlong ranges',() async {
    for(final patch in <Map<String,dynamic>>[
      {'entryId':'missing'}, {'version':3}, {'mood':'unknown'},
      {'tags':['Cinema','cinema']},
      {'spans':[{'start':0,'end':999,'marks':['bold']}]},
      {'spans':[{'start':0,'end':1,'marks':['unknown']}]},
      {'spans':[{'start':0,'end':2,'marks':['bold']},{'start':1,'end':3,'marks':['italic']}]},
    ]){
      final snapshot=await upgraded();
      snapshot['annotations']=[annotation()..addAll(patch)];
      await expectLater(codec.validate(snapshot),throwsA(isA<ProductSnapshotRejected>()));
    }
    final duplicate=await upgraded();
    duplicate['annotations']=[annotation(),annotation()];
    await expectLater(codec.validate(duplicate),throwsA(isA<ProductSnapshotRejected>()));
  });
  test('reject default to missing or archived journal and unknown fields',() async {
    final snapshot=await upgraded();
    snapshot['profile']={'displayName':'Sample','defaultJournalId':'missing'};
    await expectLater(codec.validate(snapshot),throwsA(isA<ProductSnapshotRejected>()));
    snapshot['profile']={'displayName':'Sample','defaultJournalId':'j'};
    snapshot['journals'][0]['archived']=true;
    await expectLater(codec.validate(snapshot),throwsA(isA<ProductSnapshotRejected>()));
    final unknown=await upgraded()..['unknown']=true;
    await expectLater(codec.validate(unknown),throwsA(isA<ProductSnapshotRejected>()));
  });
  test('legacy codec refuses proposed metadata rather than dropping it',() async {
    final snapshot=await upgraded();
    await expectLater(ProductSnapshotV3Codec().validate(snapshot),throwsA(isA<ProductSnapshotRejected>()));
    final before=jsonEncode(snapshot);
    await codec.encode(snapshot);
    expect(jsonEncode(snapshot),before);
  });
}
