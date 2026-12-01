/// Proposed APK03 metadata contract. Isolated validation only, QA data only.
/// No vault migration, archive encryption, filesystem or UI integration.
library;

import 'dart:convert';
import 'dart:typed_data';
import 'product_archive_v3.dart';
import 'product_snapshot.dart';

class ProductSnapshotV4Codec {
  static const format = 'NJR-PRODUCT-SNAPSHOT-3';
  static const maxTags = 20;
  static const maxTagLength = 48;
  static const maxSpans = 2048;
  static const moods = {'calm', 'happy', 'hopeful', 'sad', 'anxious', 'angry', 'tired', 'grateful', 'neutral'};
  static const covers = {'sage', 'clay', 'linen', 'slate'};
  static const marks = {'bold', 'italic', 'heading', 'quote'};
  final _v3 = ProductSnapshotV3Codec();

  static Never _reject() => throw const ProductSnapshotRejected();
  static Map<String, dynamic> _object(Object? value, Set<String> keys) {
    if (value is! Map<String, dynamic> || value.length != keys.length ||
        !value.keys.toSet().containsAll(keys)) _reject();
    return value;
  }
  static List<dynamic> _list(Object? value, int limit) {
    if (value is! List || value.length > limit) _reject();
    return value;
  }
  static String _string(Object? value, int limit, {bool empty = false}) {
    if (value is! String || value.runes.length > limit ||
        (!empty && value.isEmpty)) _reject();
    return value;
  }
  static int _integer(Object? value, int min, int max) {
    if (value is! int || value < min || value > max) _reject();
    return value;
  }

  /// Every legacy field and receipt is validated unchanged by V3. Extra rows
  /// are bound to an exact entry/version, never implicitly to latest text.
  /// Sparse annotation rows mean default/no formatting and no mood/tags/star.
  Future<void> validate(Map<String, dynamic> value) async {
    _object(value, {
      'format','exportedAtUtc','journals','entries','revisions','attachments',
      'conflictCopyReceipts','legacyConflictProvenance','annotations',
      'journalPresentation','profile',
    });
    if (value['format'] != format ||
        !{'legacyV2Unknown','ledgerPresent'}.contains(value['legacyConflictProvenance'])) _reject();
    final base = Map<String, dynamic>.from(value)
      ..remove('annotations')..remove('journalPresentation')..remove('profile')
      ..remove('legacyConflictProvenance')..['format'] = ProductSnapshotV3Codec.format;
    await _v3.validate(base);
    // The flag records an unknown historical origin, not a promise that
    // subsequent receipts cannot exist. Never fabricate missing V2 receipts.
    final bodies = <(String,int), String>{};
    for (final e in value['entries'] as List) {
      bodies[(e['id'] as String, e['version'] as int)] = e['body'] as String;
    }
    for (final r in value['revisions'] as List) {
      bodies[(r['entryId'] as String, r['version'] as int)] = r['body'] as String;
    }
    final seen = <(String,int)>{};
    for (final raw in _list(value['annotations'], ProductSnapshotCodec.maxEntries + ProductSnapshotCodec.maxRevisions)) {
      final row = _object(raw, {'entryId','version','mood','tags','favorite','spans'});
      final id = _string(row['entryId'],64);
      final v = _integer(row['version'],1,ProductSnapshotCodec.maxRevisions+1);
      final key = (id,v);
      final body = bodies[key];
      if (body == null || !seen.add(key) ||
          (row['mood'] != null && !moods.contains(row['mood'])) ||
          row['favorite'] is! bool) _reject();
      final tags = <String>{};
      for (final tag in _list(row['tags'],maxTags)) {
        final name = _string(tag,maxTagLength);
        if (name.trim() != name || !tags.add(name.toLowerCase()) ||
            name.runes.any((r) => r < 32 || r == 127)) _reject();
      }
      // Offsets in Unicode scalar values, not UTF-16 code units. Canonical
      // ordered non-overlapping ranges, each with a sorted unique mark set.
      // UI must also ensure grapheme boundaries before authoring spans.
      final length = body.runes.length;
      var previousEnd = 0;
      for (final rawSpan in _list(row['spans'],maxSpans)) {
        final span = _object(rawSpan,{'start','end','marks'});
        final start = _integer(span['start'],0,length);
        final end = _integer(span['end'],0,length);
        if (start < previousEnd || end <= start) _reject();
        previousEnd = end;
        final spanMarks = _list(span['marks'],marks.length);
        if (spanMarks.isEmpty) _reject();
        String? prior;
        for (final mark in spanMarks) {
          if (mark is! String || !marks.contains(mark) ||
              (prior != null && prior.compareTo(mark) >= 0)) _reject();
          prior = mark;
        }
      }
    }
    final journals = <String, Map<String,dynamic>>{
      for (final j in value['journals'] as List)
        j['id'] as String: j as Map<String,dynamic>,
    };
    final journalIds = <String>{};
    final orders = <int>{};
    for (final raw in _list(value['journalPresentation'], ProductSnapshotCodec.maxJournals)) {
      final row = _object(raw,{'journalId','cover','order'});
      final id = _string(row['journalId'],64);
      final order = _integer(row['order'],0,ProductSnapshotCodec.maxJournals-1);
      if (!journals.containsKey(id) || !journalIds.add(id) ||
          !orders.add(order) || !covers.contains(row['cover'])) _reject();
    }
    // A complete order avoids ambiguous partial rank merges.
    if (journalIds.length != journals.length) _reject();
    final profile = _object(value['profile'],{'displayName','defaultJournalId'});
    final name = _string(profile['displayName'],80,empty:true);
    if (name.trim() != name || name.runes.any((r) => r < 32 || r == 127)) _reject();
    final preferred = profile['defaultJournalId'];
    if (preferred != null) {
      final row = journals[preferred];
      if (row == null || row['archived'] != false || row['deletedAtMs'] != null) _reject();
    }
  }

  /// Converts only already-authenticated legacy snapshots. Revalidates their
  /// exact source schema and creates a deep copy. Never touches the source.
  /// V2 origin remains explicitly unknown even after later V4 saves.
  Future<Map<String,dynamic>> upgradeAuthenticatedLegacy(VerifiedProductArchive source) async {
    final input = source.snapshot;
    final isV3 = source.archiveFormat == ProductArchiveV3Codec.format &&
      source.hasAuthenticatedConflictProvenance && input['format'] == ProductSnapshotV3Codec.format;
    final isV2 = source.archiveFormat == 'NJR-RECOVERY-2' &&
      !source.hasAuthenticatedConflictProvenance && input['format'] == ProductSnapshotCodec.format;
    if (!isV3 && !isV2) _reject();
    if (isV3) {
      await _v3.validate(input);
    } else {
      await ProductSnapshotCodec().validate(input);
    }
    final copy = jsonDecode(jsonEncode(input)) as Map<String,dynamic>;
    copy['format'] = format;
    if (isV2) copy['conflictCopyReceipts'] = <dynamic>[];
    copy['legacyConflictProvenance'] = isV3 ? 'ledgerPresent' : 'legacyV2Unknown';
    copy['annotations'] = <dynamic>[];
    final journals = List<dynamic>.from(copy['journals'] as List);
    journals.sort((a,b) {
      final date = (b['createdAtMs'] as int).compareTo(a['createdAtMs'] as int);
      return date != 0 ? date : (a['id'] as String).compareTo(b['id'] as String);
    });
    copy['journalPresentation'] = [
      for (var i=0;i<journals.length;i++)
        {'journalId':journals[i]['id'],'cover':'sage','order':i},
    ];
    copy['profile'] = {'displayName':'','defaultJournalId':null};
    await validate(copy);
    return copy;
  }

  /// In-memory only. Retain existing QA payload limit until streaming design.
  Future<Uint8List> encode(Map<String,dynamic> source) async {
    await validate(source);
    final bytes = Uint8List.fromList(utf8.encode(jsonEncode(source)));
    if (bytes.length > ProductSnapshotCodec.maxPayloadBytes) {
      bytes.fillRange(0,bytes.length,0);
      _reject();
    }
    return bytes;
  }
  Future<Map<String,dynamic>> decode(Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > ProductSnapshotCodec.maxPayloadBytes) _reject();
    try {
      final raw = jsonDecode(utf8.decode(bytes));
      if (raw is! Map<String,dynamic>) _reject();
      await validate(raw);
      return raw;
    } catch (_) {
      _reject();
    }
  }
}
