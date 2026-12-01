import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:navin_journal_editor/fictional_archive_exporter.dart';
import 'package:navin_journal_editor/fictional_v3_external_transfer.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v3.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

class ArchiveCheck {
  const ArchiveCheck({required this.journals, required this.entries,
    required this.revisions, required this.attachments, required this.restorationTested,
    this.authenticatedFormat = 'V2', this.unknownProvenance = true});
  final int journals, entries, revisions, attachments;
  final bool restorationTested, unknownProvenance;
  final String authenticatedFormat;
}

abstract interface class BackupDocuments {
  Future<bool> write(Uint8List bytes);
  Future<Uint8List?> read();
  Future<Directory> privateRoot();
}

class AndroidBackupDocuments implements BackupDocuments {
  static const _channel = MethodChannel('navin_journal/consumer_backup_v1');
  @override Future<bool> write(Uint8List bytes) async {
    final ok = await _channel.invokeMethod<bool>('write', bytes);
    if (ok == null) throw StateError('No provider acknowledgement');
    return ok;
  }
  @override Future<Uint8List?> read() => _channel.invokeMethod<Uint8List>('read');
  @override Future<Directory> privateRoot() async {
    const storage = MethodChannel('navin_journal/consumer_storage_v1');
    final path = await storage.invokeMethod<String>('getPrivateRoot');
    if (path == null || path.isEmpty) throw StateError('Private root unavailable');
    return Directory(path);
  }
}

/// QA-only: no activation, no merging, no private-data clearance.
abstract interface class JournalBackupService {
  Future<FictionalArchiveExportReceipt?> export();
  Future<ArchiveCheck?> verify(String keyText);
}

class BackupService implements JournalBackupService {
  BackupService(this.worker, this.documents);
  final JournalEditorWorker worker;
  final BackupDocuments documents;
  Future<FictionalArchiveExportReceipt?> export() =>
    FictionalV3ExternalTransfer.export(source: worker, writeEncryptedArchive: documents.write);

  Future<ArchiveCheck?> verify(String keyText) async {
    final key = RecoveryKey.parse(keyText.trim());
    Uint8List? bytes;
    try {
      bytes = await documents.read();
      if (bytes == null) return null;
      final verified = await ProductArchiveV3Codec().verify(recoveryKey: key, archive: bytes);
      if (!verified.hasAuthenticatedConflictProvenance) {
        // Legacy V2 authentication only: never treat it as a V3 restore proof.
        final s = verified.snapshot;
        return ArchiveCheck(journals: (s['journals'] as List).length,
          entries: (s['entries'] as List).length, revisions: (s['revisions'] as List).length,
          attachments: (s['attachments'] as List).length, restorationTested: false);
      }
      final report = await FictionalV3ExternalTransfer.inspect(
        encryptedArchive: bytes, manuallyEnteredRecoveryKey: keyText.trim(),
        trustedPrivateRoot: await documents.privateRoot());
      return ArchiveCheck(journals: report.journals, entries: report.entries,
        revisions: report.revisions, attachments: report.attachments, restorationTested: true);
    } finally {
      key.destroy();
      if (bytes != null) bytes.fillRange(0, bytes.length, 0);
    }
  }
}
