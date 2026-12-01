/// APK03 candidate authenticated metadata archive. QA fixtures only.
/// No disk access, active migration, device-key custody or UI integration.
library;

import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'product_archive_v3.dart';
import 'product_encrypted_archive.dart';
import 'product_snapshot.dart';
import 'product_snapshot_v4.dart';
import 'recovery_archive.dart';

/// The original authenticated outer format is distinct from the upgraded
/// in-memory schema. Legacy provenance uncertainty is not erased.
class VerifiedMetadataArchive {
  final String sourceFormat;
  final Map<String, dynamic> snapshot;
  const VerifiedMetadataArchive._(this.sourceFormat, this.snapshot);
  bool get isLegacy => sourceFormat != ProductArchiveV4Codec.format;
  bool get hasUnknownHistoricalProvenance =>
      snapshot['legacyConflictProvenance'] == 'legacyV2Unknown';
}

class ProductArchiveV4Codec {
  static const format = 'NJR-RECOVERY-4';
  static const _aad = 'navin-journal|product-recovery|version-4';
  static const _maxContainerBytes = ProductSnapshotCodec.maxPayloadBytes * 2;
  final ProductSnapshotV4Codec snapshotCodec = ProductSnapshotV4Codec();
  final _legacy = ProductArchiveV3Codec();
  final _cipher = AesGcm.with256bits();

  /// Write V4 only. A legacy payload is not accepted implicitly.
  Future<Uint8List> export({
    required RecoveryKey recoveryKey,
    required Map<String, dynamic> snapshot,
  }) async {
    final plaintext = await snapshotCodec.encode(snapshot);
    Uint8List? key;
    try {
      key = recoveryKey.snapshot();
      final box = await _cipher.encrypt(plaintext,
        secretKey: SecretKey(key), aad: utf8.encode(_aad));
      final output = Uint8List.fromList(utf8.encode(jsonEncode({
        'format': format,
        'algorithm': 'AES-256-GCM',
        'nonce': base64Encode(box.nonce),
        'ciphertext': base64Encode(box.cipherText),
        'tag': base64Encode(box.mac.bytes),
      })));
      if (output.length > _maxContainerBytes) {
        output.fillRange(0, output.length, 0);
        throw const ArchiveRejected();
      }
      return output;
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
      key?.fillRange(0, key.length, 0);
    }
  }

  /// Authenticate before conversion. The public format tag selects exactly
  /// one verifier; no fallback to a different AAD on authentication failure.
  Future<VerifiedMetadataArchive> verify({
    required RecoveryKey recoveryKey,
    required Uint8List archive,
  }) async {
    if (archive.isEmpty || archive.length > _maxContainerBytes) {
      throw const ArchiveRejected();
    }
    // Own a bounded copy so callers cannot change the input while awaiting
    // crypto or legacy conversion. Only ciphertext is copied here.
    final owned = Uint8List.fromList(archive);
    try {
      final raw = jsonDecode(utf8.decode(owned));
      if (raw is! Map<String, dynamic>) throw const ArchiveRejected();
      final source = raw['format'];
      if (source == ProductEncryptedArchiveCodec.format ||
          source == ProductArchiveV3Codec.format) {
        final verified = await _legacy.verify(recoveryKey: recoveryKey, archive: owned);
        final snapshot = await snapshotCodec.upgradeAuthenticatedLegacy(verified);
        return VerifiedMetadataArchive._(verified.archiveFormat, snapshot);
      }
      if (source != format || raw.length != 5 ||
          !raw.keys.toSet().containsAll({'format','algorithm','nonce','ciphertext','tag'}) ||
          raw['algorithm'] != 'AES-256-GCM') throw const ArchiveRejected();

      // Require canonical compact JSON for new archives. This also rejects
      // duplicate field names, alternate escapes and surrounding whitespace.
      // Legacy formats retain their existing reader behavior.
      if (utf8.decode(owned) != jsonEncode(raw)) throw const ArchiveRejected();

      Uint8List part(String name, {int? length}) {
        final encoded = raw[name];
        if (encoded is! String || encoded.length > _maxContainerBytes) {
          throw const ArchiveRejected();
        }
        final bytes = Uint8List.fromList(base64Decode(encoded));
        if ((length != null && bytes.length != length) ||
            base64Encode(bytes) != encoded) throw const ArchiveRejected();
        return bytes;
      }
      final nonce = part('nonce', length: 12);
      final tag = part('tag', length: 16);
      final ciphertext = part('ciphertext');
      if (ciphertext.isEmpty || ciphertext.length > ProductSnapshotCodec.maxPayloadBytes) {
        throw const ArchiveRejected();
      }

      final key = recoveryKey.snapshot();
      Uint8List? plaintext;
      try {
        final result = await _cipher.decrypt(
          SecretBox(ciphertext, nonce: nonce, mac: Mac(tag)),
          secretKey: SecretKey(key), aad: utf8.encode(_aad));
        plaintext = Uint8List.fromList(result);
        // Best effort wipe of mutable decryption output, including the copy.
        try {
          result.fillRange(0, result.length, 0);
        } on UnsupportedError {
          // The crypto implementation may return an immutable buffer.
        }
        final snapshot = await snapshotCodec.decode(plaintext);
        return VerifiedMetadataArchive._(format, snapshot);
      } finally {
        key.fillRange(0, key.length, 0);
        if (plaintext != null) plaintext.fillRange(0, plaintext.length, 0);
      }
    } catch (_) {
      // Do not disclose parsing, cryptographic or private payload details.
      throw const ArchiveRejected();
    } finally {
      owned.fillRange(0, owned.length, 0);
    }
  }
}
