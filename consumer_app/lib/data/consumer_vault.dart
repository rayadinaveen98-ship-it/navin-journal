import 'dart:io';
import 'dart:typed_data';
import 'package:navin_journal_core/native_restore_publisher.dart';
import 'package:navin_journal_editor/portable_recovery_worker.dart';
import 'package:navin_journal_recovery_archive_spike/product_archive_v3.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'package:flutter/services.dart';
import 'package:navin_journal_bridge_probe/android_key_bridge.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_key_lifecycle_spike/key_envelope_coordinator.dart';
import '../first_run/first_run_controller.dart';

/// QA-only integration of the existing experimental ciphered engine.
/// No diagnostic directories, software key fallback or reset path.
class ConsumerVault implements FirstRunPort {
  ConsumerVault({required Future<Directory> Function() privateRoot,
    required DeviceKeyProtector protector})
      : _privateRoot = privateRoot, _protector = protector;

  factory ConsumerVault.android() => ConsumerVault(
    privateRoot: () async {
      const channel = MethodChannel('navin_journal/consumer_storage_v1');
      final path = await channel.invokeMethod<String>('getPrivateRoot');
      if (path == null || path.isEmpty) throw StateError('Private storage unavailable');
      return Directory(path);
    },
    protector: FlutterAndroidKeyProtector(),
  );

  final Future<Directory> Function() _privateRoot;
  final DeviceKeyProtector _protector;
  JournalEditorWorker? _worker;
  bool _busy = false, _closed = false;

  JournalEditorWorker get worker => _worker ?? (throw StateError('Journal not open'));

  Future<T> _exclusive<T>(Future<T> Function(Directory) operation) async {
    if (_busy || _closed) throw StateError('Journal storage busy or closed');
    _busy = true;
    RandomAccessFile? lease;
    try {
      final root = await _privateRoot();
      if (!await root.exists()) throw StateError('Private root missing');
      final lockPath = '${root.path}/consumer-creation.lock';
      if (await FileSystemEntity.type(lockPath, followLinks: false) == FileSystemEntityType.link) {
        throw StateError('Unsafe lock');
      }
      lease = await File(lockPath).open(mode: FileMode.append);
      await lease.lock(FileLock.exclusive);
      return await operation(Directory('${root.path}/consumer-vault-v1'));
    } finally {
      try {
        if (lease != null) await lease.close();
      } finally {
        _busy = false;
      }
    }
  }

  File _db(Directory dir, {bool restored = false}) =>
    File('${dir.path}/${restored ? 'vault/' : ''}journal.sqlite3');
  Directory _candidate(Directory dir) => Directory('${dir.parent.path}/consumer-restore-candidate-v1');
  File _reservation(Directory dir) => File('${dir.parent.path}/consumer-restore-reservation-v1');
  Future<bool> _absent(FileSystemEntity entity) async =>
    await FileSystemEntity.type(entity.path, followLinks: false) == FileSystemEntityType.notFound;
  Future<bool> _pending(Directory dir) async =>
    !await _absent(_candidate(dir)) || !await _absent(_reservation(dir));
  File _envelope(Directory dir) => File('${dir.path}/envelope.json');
  File _ready(Directory dir) => File('${dir.path}/ready-v1');
  KeyEnvelopeCoordinator _keys(Directory dir) => KeyEnvelopeCoordinator(
    envelopeFile: _envelope(dir), protector: _protector);

  Future<bool> _regular(File f) async =>
    await FileSystemEntity.type(f.path, followLinks: false) == FileSystemEntityType.file;

  Future<JournalEditorWorker> _open(Directory dir, {required bool create, bool restored = false}) async {
    final bytes = create
      ? await _keys(dir).initialize(databasePath: _db(dir, restored: restored).path)
      : await _keys(dir).unlock(databasePath: _db(dir, restored: restored).path);
    try {
      final key = TestVaultKey.fromBytes(bytes);
      try {
        return await JournalEditorWorker.open(_db(dir, restored: restored).path, key: key, create: create);
      } finally {
        key.destroy();
      }
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  Future<void> _verify(JournalEditorWorker worker) async {
    if (!await worker.integrityCheck()) throw StateError('Journal integrity check failed');
    final journals = await worker.listJournals();
    if (!journals.any((j) => j['deletedAtMs'] == null)) {
      throw StateError('Starter journal not confirmed');
    }
  }

  @override
  Future<VaultPresence> inspect() => _exclusive((dir) async {
    final type = await FileSystemEntity.type(dir.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      if (await _pending(dir)) return VaultPresence.recoveryPending;
      return _worker == null ? VaultPresence.absent : VaultPresence.inconsistent;
    }
    if (type != FileSystemEntityType.directory || !await _regular(_envelope(dir))) {
      return VaultPresence.inconsistent;
    }
    final restored = await NativeRestorePublisher.isFictionalActivationReady(dir);
    if (restored) {
      if (!await _absent(_db(dir)) || !await _absent(_ready(dir)) ||
          await FileSystemEntity.type('${dir.path}/vault', followLinks: false) != FileSystemEntityType.directory ||
          !await _regular(_db(dir, restored: true))) return VaultPresence.inconsistent;
    } else {
      if (!await _absent(Directory('${dir.path}/vault')) ||
          !await _regular(_db(dir)) || !await _regular(_ready(dir)) ||
          await _ready(dir).length() != 1 || await _ready(dir).readAsString() != '1') {
        return VaultPresence.inconsistent;
      }
    }
    if (_worker != null) {
      await _verify(worker);
      return VaultPresence.ready;
    }
    JournalEditorWorker? opened;
    try {
      opened = await _open(dir, create: false, restored: restored);
      await _verify(opened);
      _worker = opened;
      return VaultPresence.ready;
    } catch (_) {
      if (opened != null) await opened.close();
      // Wrong/missing key, invalid envelope, corruption and bridge failure
      // are intentionally not differentiated as a false biometric lock.
      return VaultPresence.inconsistent;
    }
  });

  @override
  Future<void> createFirstJournal(FirstJournalRequest request) => _exclusive((dir) async {
    if (!request.valid || request.displayName.isNotEmpty ||
        request.cover != JournalCover.sage || request.appearance != JournalAppearance.system) {
      throw ArgumentError('Unsupported setup values');
    }
    if (_worker != null || await _pending(dir) ||
        await FileSystemEntity.type(dir.path, followLinks: false) != FileSystemEntityType.notFound) {
      throw StateError('Existing journal: refusing creation');
    }
    // Reserve the destination before provisioning. Any interrupted creation
    // leaves a blocked state; never remove/recreate automatically.
    await dir.create();
    JournalEditorWorker? created;
    JournalEditorWorker? reopened;
    try {
      created = await _open(dir, create: true);
      final id = await created.createJournal(request.journalName.trim());
      await _verify(created);
      await created.close();
      created = null;
      reopened = await _open(dir, create: false);
      await _verify(reopened);
      final journals = await reopened.listJournals();
      if (!journals.any((j) => j['id'] == id && j['name'] == request.journalName.trim())) {
        throw StateError('Starter journal did not reopen');
      }
      // A nonsecret completion marker; vault contents are always rechecked.
      // Directory fsync / hardware power-loss proof remain release gates.
      final marker = _ready(dir);
      await marker.create(exclusive: true);
      await marker.writeAsString('1', flush: true);
      _worker = reopened;
      reopened = null;
    } finally {
      if (created != null) await created.close();
      if (reopened != null) await reopened.close();
    }
  });

  /// Fresh-install QA restore only. Source is authenticated before reserving
  /// disk state. No existing vault, candidate or reservation is ever replaced.
  Future<void> restoreFresh(Uint8List archive, String keyText) => _exclusive((dir) async {
    if (_worker != null || !await _absent(dir) || await _pending(dir)) {
      throw StateError('Existing journal or recovery state');
    }
    final recovery = RecoveryKey.parse(keyText.trim());
    TestVaultKey? destinationKey;
    JournalEditorWorker? check;
    try {
      final source = await ProductArchiveV3Codec().verify(recoveryKey: recovery, archive: archive);
      final journals = source.snapshot['journals'] as List;
      if (!journals.any((j) => j['deletedAtMs'] == null && j['archived'] == false)) {
        throw StateError('Archive has no writable journal');
      }
      // The fixed reservation is durable evidence of an interrupted attempt.
      // Never auto-delete it, including after ambiguous activation.
      final reservation = _reservation(dir);
      await reservation.create(exclusive: true);
      await reservation.writeAsString('fresh-restore-approved-v1', flush: true);
      final candidate = _candidate(dir);
      await candidate.create();
      final nested = Directory('${candidate.path}/vault');
      final raw = await _keys(candidate).initialize(databasePath: _db(candidate, restored: true).path);
      try {
        destinationKey = TestVaultKey.fromBytes(raw);
      } finally { raw.fillRange(0, raw.length, 0); }
      await PortableRecoveryWorker.restoreToNewVault(
        encryptedArchive: archive, recoveryKey: recovery,
        destinationKey: destinationKey, destination: nested,
        v3Only: source.hasAuthenticatedConflictProvenance);
      // Verify the actual wrapped-key reopen, independent of the raw restore key.
      check = await _open(candidate, create: false, restored: true);
      await _verify(check);
      final reopenedJournals = await check.listJournals(includeTrash: true);
      final reopenedEntries = await check.listEntries(includeTrash: true);
      if (reopenedJournals.length != journals.length ||
          reopenedEntries.length != (source.snapshot['entries'] as List).length) {
        throw StateError('Restored record count mismatch');
      }
      await check.close();
      check = null;
      // Existing QA-only publisher syncs envelope, vault and approval marker
      // together. Kernel no-replace rejects a racing destination.
      await NativeRestorePublisher().activateApprovedFictionalCandidate(
        candidate: candidate, activeDestination: dir,
        exclusiveActivationReservation: reservation);
      // No success until the published location reopens with the device key.
      check = await _open(dir, create: false, restored: true);
      await _verify(check);
      _worker = check;
      check = null;
      // Reservation intentionally retained as nonsecret audit state. Presence
      // of a verified active vault takes precedence on future inspection.
    } finally {
      try { if (check != null) await check.close(); }
      finally { destinationKey?.destroy(); recovery.destroy(); }
    }
  });

  Future<void> close() async {
    if (_busy) throw StateError('Journal storage busy');
    _closed = true;
    final current = _worker;
    _worker = null;
    if (current != null) await current.close();
  }
}
