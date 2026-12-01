import 'dart:io';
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

  File _db(Directory dir) => File('${dir.path}/journal.sqlite3');
  File _envelope(Directory dir) => File('${dir.path}/envelope.json');
  File _ready(Directory dir) => File('${dir.path}/ready-v1');
  KeyEnvelopeCoordinator _keys(Directory dir) => KeyEnvelopeCoordinator(
    envelopeFile: _envelope(dir), protector: _protector);

  Future<bool> _regular(File f) async =>
    await FileSystemEntity.type(f.path, followLinks: false) == FileSystemEntityType.file;

  Future<JournalEditorWorker> _open(Directory dir, {required bool create}) async {
    final bytes = create
      ? await _keys(dir).initialize(databasePath: _db(dir).path)
      : await _keys(dir).unlock(databasePath: _db(dir).path);
    try {
      final key = TestVaultKey.fromBytes(bytes);
      try {
        return await JournalEditorWorker.open(_db(dir).path, key: key, create: create);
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
      return _worker == null ? VaultPresence.absent : VaultPresence.inconsistent;
    }
    if (type != FileSystemEntityType.directory ||
        !await _regular(_db(dir)) || !await _regular(_envelope(dir)) ||
        !await _regular(_ready(dir))) {
      return VaultPresence.inconsistent;
    }
    if (await _ready(dir).length() != 1 || await _ready(dir).readAsString() != '1') {
      return VaultPresence.inconsistent;
    }
    if (_worker != null) {
      await _verify(worker);
      return VaultPresence.ready;
    }
    JournalEditorWorker? opened;
    try {
      opened = await _open(dir, create: false);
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
    if (_worker != null ||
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

  Future<void> close() async {
    if (_busy) throw StateError('Journal storage busy');
    _closed = true;
    final current = _worker;
    _worker = null;
    if (current != null) await current.close();
  }
}
