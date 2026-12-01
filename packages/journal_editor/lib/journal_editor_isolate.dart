/// APK 02 full-schema encrypted editor worker, FICTIONAL FIXTURES ONLY.
///
/// The Flutter UI isolate never touches SQLite or executes transactions.
/// One background isolate owns JournalVault, journal CRUD and journal-editor
/// commit ports. Existing validated debounce/IME/save-state behavior remains
/// in DraftAutosaveController on the Flutter side.
///
/// Android key initialization/unwrapping is OUTSIDE this module; callers must
/// supply an authenticated 32-byte TestVaultKey and independently protect it.
/// This experiment is not approved for real private diaries.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

import 'journal_core_draft_port.dart';

class JournalEditorWorkerUnavailable implements Exception {
  const JournalEditorWorkerUnavailable();
  @override
  String toString() => 'JournalEditorWorkerUnavailable';
}

/// A single-worker library read. Journals and selected pages are returned in
/// one isolate response instead of relying on two Flutter fake-async turns.
class EncryptedJournalShelf {
  final String journalId;
  final List<Map<String, Object?>> journals;
  final List<Map<String, Object?>> pages;
  /// Read-only tombstones for the selected journal. Never stored on disk
  /// outside the encrypted SQLite file; never included in normal searches.
  final List<Map<String, Object?>> trashedPages;
  const EncryptedJournalShelf(this.journalId, this.journals, this.pages,
      {this.trashedPages = const []});
}

/// The separately encrypted page created from a conflicted fictional draft.
/// This receipt is NOT an acknowledgement that the original page was saved.
/// A new edit after the snapshot can remain unsaved in the original editor.
class PreservedFictionalConflictCopy {
  final String entryId;
  final bool matchesCurrentDraft;
  const PreservedFictionalConflictCopy(this.entryId, this.matchesCurrentDraft);
}

class JournalEditorWorker implements DraftCommitPort {
  final Isolate _worker;
  final ReceivePort _responses;
  final SendPort _commands;
  final Map<int, Completer<Map<Object?, Object?>>> _pending = {};
  int _nextRequest = 0;
  bool _closed = false;

  JournalEditorWorker._(this._worker, this._responses, this._commands) {
    _responses.listen(_onMessage);
  }

  /// Create only an absent encrypted database; reopen only an existing one.
  /// Never silently regenerate keys, vaults, journals, or entry IDs.
  static Future<JournalEditorWorker> open(
    String path, {
    required TestVaultKey key,
    bool create = false,
  }) async {
    if (path.trim().isEmpty) throw ArgumentError('Vault path required');
    final hex = key.hex; // Existing TestVaultKey contract; not logged.
    final raw = Uint8List.fromList(List<int>.generate(32,
        (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16)));
    final transferred = TransferableTypedData.fromList([raw]);
    raw.fillRange(0, raw.length, 0);
    final bootstrap = ReceivePort();
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(
        _editorStorageWorker,
        [bootstrap.sendPort, path, create, transferred],
        errorsAreFatal: true,
      );
      final ready = await bootstrap.first.timeout(const Duration(seconds: 20));
      if (ready is! SendPort) {
        throw const JournalEditorWorkerUnavailable();
      }
      final responses = ReceivePort();
      return JournalEditorWorker._(isolate, responses, ready);
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      throw const JournalEditorWorkerUnavailable();
    } finally {
      bootstrap.close();
    }
  }

  void _onMessage(dynamic raw) {
    if (raw is! Map || raw['id'] is! int) return;
    final id = raw['id'] as int;
    final waiting = _pending.remove(id);
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete(Map<Object?, Object?>.from(raw));
    }
  }

  Future<Map<Object?, Object?>> _send(
    String action,
    Map<String, Object?> payload,
  ) async {
    if (_closed) throw const JournalEditorWorkerUnavailable();
    final id = ++_nextRequest;
    final reply = Completer<Map<Object?, Object?>>();
    _pending[id] = reply;
    _commands.send({
      'id': id,
      'reply': _responses.sendPort,
      'action': action,
      ...payload,
    });
    late final Map<Object?, Object?> result;
    try {
      result = await reply.future.timeout(const Duration(seconds: 20));
    } finally {
      _pending.remove(id);
    }
    if (result['ok'] == true) return result;
    if (result['code'] == 'conflict') throw const DraftConflict();
    throw const JournalEditorWorkerUnavailable();
  }

  Future<String> createJournal(String name) async {
    final r = await _send('create_journal', {'name': name});
    return r['journalId'] as String;
  }

  Future<List<Map<String, Object?>>> listJournals({
    bool includeTrash = false,
  }) async {
    final r = await _send('list_journals', {'includeTrash': includeTrash});
    return [
      for (final value in r['journals'] as List)
        Map<String, Object?>.from(value as Map),
    ];
  }

  /// Load the journal list and exactly one journal's pages together. All
  /// decrypted metadata remains ephemeral on the caller's UI isolate.
  Future<EncryptedJournalShelf> loadJournalShelf(String journalId) async {
    final r = await _send('load_journal_shelf', {'journalId': journalId});
    return EncryptedJournalShelf(
      journalId,
      [
        for (final value in r['journals'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      [
        for (final value in r['entries'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      trashedPages: [
        for (final value in (r['trashedEntries'] as List? ?? const []))
          Map<String, Object?>.from(value as Map),
      ],
    );
  }

  /// QA-only: create a predefined fictional journal and acknowledge its
  /// encrypted catalog as one background worker reply. No user-generated
  /// names, plaintext selection storage or independent follow-up query.
  Future<EncryptedJournalShelf> createFictionalJournalShelf(String name) async {
    final r = await _send('create_journal_shelf', {'name': name});
    return EncryptedJournalShelf(
      r['journalId'] as String,
      [
        for (final value in r['journals'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      [
        for (final value in r['entries'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      trashedPages: [
        for (final value in (r['trashedEntries'] as List? ?? const []))
          Map<String, Object?>.from(value as Map),
      ],
    );
  }

  /// Fictional-only journal management. The worker returns the confirmed
  /// post-mutation catalog + selected pages in one response, never a
  /// plaintext cache. The worker enforces trash protection independently.
  Future<EncryptedJournalShelf> manageFictionalJournal({
    required String journalId,
    required String activeJournalId,
    required String operation,
    String? fictionalNewName,
  }) async {
    const operations = {'rename', 'archive', 'unarchive', 'trash', 'restore'};
    if (!operations.contains(operation)) {
      throw ArgumentError('Unsupported fictional journal operation');
    }
    final r = await _send('manage_fictional_journal', {
      'journalId': journalId,
      'activeJournalId': activeJournalId,
      'operation': operation,
      if (operation == 'rename') 'name': fictionalNewName,
    });
    return EncryptedJournalShelf(
      r['journalId'] as String,
      [
        for (final value in r['journals'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      [
        for (final value in r['entries'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      trashedPages: [
        for (final value in (r['trashedEntries'] as List? ?? const []))
          Map<String, Object?>.from(value as Map),
      ],
    );
  }

  /// Reversible fictional page Trash backed by the encrypted worker.
  /// Never relocate a page to a different journal, overwrite a stale
  /// version, or act on a trashed/archived notebook.
  Future<EncryptedJournalShelf> manageFictionalEntry({
    required String journalId,
    required String entryId,
    required int expectedVersion,
    required String operation,
  }) async {
    if (operation != 'trash' && operation != 'restore') {
      throw ArgumentError('Unknown fictional page operation');
    }
    final r = await _send('manage_fictional_entry', {
      'journalId': journalId,
      'entryId': entryId,
      'expectedVersion': expectedVersion,
      'operation': operation,
    });
    return EncryptedJournalShelf(
      journalId,
      [
        for (final value in r['journals'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      [
        for (final value in r['entries'] as List)
          Map<String, Object?>.from(value as Map),
      ],
      trashedPages: [
        for (final value in r['trashedEntries'] as List)
          Map<String, Object?>.from(value as Map),
      ],
    );
  }

  /// Consumer QA mutations. All preconditions are checked inside the
  /// serialized encrypted worker; no diagnostic fixture names are involved.
  Future<void> changeConsumerJournal({
    required String journalId, required String expectedName,
    required bool expectedArchived, required bool expectedTrashed,
    required String operation, String? newName,
  }) async {
    await _send('consumer_change_journal', {
      'journalId': journalId, 'expectedName': expectedName,
      'expectedArchived': expectedArchived, 'expectedTrashed': expectedTrashed,
      'operation': operation, 'newName': newName,
    });
  }

  Future<void> changeConsumerEntry({
    required String entryId, required String journalId,
    required int expectedVersion, required String operation,
    String? destinationJournalId, int? revision, int? eventAtMs,
  }) async {
    await _send('consumer_change_entry', {
      'entryId': entryId, 'journalId': journalId,
      'expectedVersion': expectedVersion, 'operation': operation,
      'destinationJournalId': destinationJournalId, 'revision': revision,
      'eventAtMs': eventAtMs,
    });
  }

  Future<List<Map<String, Object?>>> listEntries({
    String? journalId,
    bool includeTrash = false,
  }) async {
    final r = await _send('list_entries', {
      'journalId': journalId,
      'includeTrash': includeTrash,
    });
    return [
      for (final value in r['entries'] as List)
        Map<String, Object?>.from(value as Map),
    ];
  }

  Future<Map<String, Object?>?> readEntry(String id) async {
    final r = await _send('read_entry', {'entryId': id});
    if (r['present'] != true) return null;
    return Map<String, Object?>.from(r['entry'] as Map);
  }

  Future<int> historyCount(String id) async {
    final r = await _send('history_count', {'entryId': id});
    return r['count'] as int;
  }

  /// Historical versions are queried inside the same encrypted worker; this
  /// is for scripted verification only, not an unencrypted revision cache.
  Future<List<Map<String, Object?>>> readRevisions(String entryId) async {
    final r = await _send('read_revisions', {'entryId': entryId});
    return [
      for (final value in r['revisions'] as List)
        Map<String, Object?>.from(value as Map),
    ];
  }

  Future<bool> integrityCheck() async {
    final r = await _send('integrity', {});
    return r['healthy'] == true;
  }

  /// Generates a portable, authenticated v2 archive while the encrypted
  /// JournalVault is owned by its background worker. The recovery key is
  /// independent of the Android Keystore and never persisted by this worker.
  ///
  /// Fictional-fixture engineering API only. The recipient MUST safeguard
  /// the returned encrypted bytes and the recovery key separately.
  Future<Uint8List> exportRecoveryArchive(RecoveryKey recoveryKey) async {
    final raw = recoveryKey.snapshot();
    try {
      final r = await _send('export_recovery_archive', {
        'recoveryKey': TransferableTypedData.fromList([raw]),
      });
      final archive = r['archive'];
      if (archive is! TransferableTypedData) {
        throw const JournalEditorWorkerUnavailable();
      }
      return archive.materialize().asUint8List();
    } finally {
      raw.fillRange(0, raw.length, 0);
    }
  }

  /// Fictional-only V3 export, retaining encrypted conflict-copy receipt
  /// provenance. This does not write a document or activate any restore.
  Future<Uint8List> exportRecoveryArchiveV3(RecoveryKey recoveryKey) async {
    final raw = recoveryKey.snapshot();
    try {
      final r = await _send('export_recovery_archive_v3', {
        'recoveryKey': TransferableTypedData.fromList([raw]),
      });
      final archive = r['archive'];
      if (archive is! TransferableTypedData) {
        throw const JournalEditorWorkerUnavailable();
      }
      return archive.materialize().asUint8List();
    } finally {
      raw.fillRange(0, raw.length, 0);
    }
  }

  /// The return type keeps editor state independent of platform specifics.
  /// This works only after journalId is created/opened in the same vault.
  Future<IsolateJournalEditorSession> startSession({
    required String journalId,
    String? existingEntryId,
    Duration debounce = const Duration(milliseconds: 400),
    void Function(SaveIndicator)? onIndicator,
  }) async {
    final logical = newEditorSessionId();
    final r = await _send('start_session', {
      'sessionId': logical,
      'journalId': journalId,
      'existingEntryId': existingEntryId,
    });
    final present = r['present'] == true;
    final initial = present
        ? DraftContent(
            title: r['title'] as String,
            body: r['body'] as String,
          )
        : DraftContent.blank;
    final version = present ? r['version'] as int : 0;
    final controller = DraftAutosaveController(
      entryId: logical,
      storage: this,
      initial: initial,
      committedVersion: version,
      debounce: debounce,
      onIndicator: onIndicator,
    );
    return IsolateJournalEditorSession._(this, logical, controller);
  }

  @override
  Future<CommitReceipt> commit({
    required String entryId,
    required int expectedVersion,
    required DraftContent content,
  }) async {
    final r = await _send('commit', {
      'sessionId': entryId,
      'expectedVersion': expectedVersion,
      'title': content.title,
      'body': content.body,
    });
    return CommitReceipt(entryId, r['version'] as int);
  }

  /// Stage 5D.1 fictional integration only: preserve the current conflicted
  /// draft as a NEW encrypted page. The storage isolate proves a conflict,
  /// validates journal scope, retains the original and its history unchanged,
  /// and records one durable copy receipt per opaque operation ID. This
  /// remains a fictional-only API; not a consumer conflict-recovery control.
  Future<String> preserveFictionalConflictCopy({
    required String sessionId,
    required int expectedOriginalVersion,
    required DraftContent snapshot,
  }) async {
    if (sessionId.trim().isEmpty || expectedOriginalVersion < 1 ||
        snapshot.isBlank) {
      throw const DraftConflict();
    }
    final result = await _send('preserve_conflicted_fictional_copy', {
      'sessionId': sessionId,
      // The authenticated worker session is the sole operation ID; callers
      // cannot choose another token to duplicate a conflicted snapshot.
      'operationId': sessionId,
      'expectedOriginalVersion': expectedOriginalVersion,
      'title': snapshot.title,
      'body': snapshot.body,
    });
    return result['newEntryId'] as String;
  }

  /// Reconcile an unknown acknowledgment after closing/reopening the worker.
  /// Returns only encrypted-vault metadata; it never creates another page.
  Future<List<Map<String, Object?>>> fictionalConflictCopiesForSource(
      String sourceEntryId) async {
    final r = await _send('conflict_copies_for_source', {
      'sourceEntryId': sourceEntryId,
    });
    return [
      for (final value in r['receipts'] as List)
        Map<String, Object?>.from(value as Map),
    ];
  }

  Future<String?> persistedIdFor(String sessionId) async {
    final r = await _send('persisted_id', {'sessionId': sessionId});
    return r['persistedId'] as String?;
  }

  Future<void> close() async {
    if (_closed) return;
    try {
      await _send('close', {});
    } finally {
      _closed = true;
      _worker.kill(priority: Isolate.immediate);
      _responses.close();
      for (final pending in _pending.values) {
        if (!pending.isCompleted) {
          pending.completeError(const JournalEditorWorkerUnavailable());
        }
      }
      _pending.clear();
    }
  }
}

class IsolateJournalEditorSession {
  final JournalEditorWorker worker;
  final String sessionId;
  final DraftAutosaveController controller;

  IsolateJournalEditorSession._(this.worker, this.sessionId, this.controller);

  SaveIndicator get indicator => controller.indicator;
  DraftContent get draft => controller.draft;
  Future<void> save() => controller.flush();
  Future<bool> closeSafely() => controller.closeSafely();

  /// A conflict remains latched. A successful result is a verified distinct
  /// encrypted page, never a saved-state acknowledgment for the original.
  /// Only scripted fictional content is permitted at this stage.
  Future<PreservedFictionalConflictCopy> preserveConflictCopyAsNew() async {
    if (!controller.hasUnresolvedConflict || controller.isComposing ||
        controller.draft.isBlank || controller.indicator.databaseVersion < 1) {
      throw const DraftConflict();
    }
    final snapshot = controller.draft;
    final copyId = await worker.preserveFictionalConflictCopy(
      sessionId: sessionId,
      expectedOriginalVersion: controller.indicator.databaseVersion,
      snapshot: snapshot,
    );
    return PreservedFictionalConflictCopy(
      copyId, controller.draft == snapshot && !controller.isComposing);
  }

  /// Returned only after a committed real entry exists in encrypted storage.
  Future<String?> persistedEntryId() => worker.persistedIdFor(sessionId);
}

Future<void> _editorStorageWorker(List<Object> args) async {
  final ready = args[0] as SendPort;
  final path = args[1] as String;
  final create = args[2] as bool;
  final transfer = args[3] as TransferableTypedData;
  final raw = transfer.materialize().asUint8List();
  final key = TestVaultKey.fromBytes(raw);
  raw.fillRange(0, raw.length, 0);
  final incoming = ReceivePort();
  late final JournalVault vault;

  try {
    vault = JournalVault.open(path, key: key, create: create);
    key.destroy();
  } catch (_) {
    key.destroy();
    incoming.close();
    ready.send('OPEN_REFUSED');
    return;
  }

  final ports = <String, JournalCoreDraftPort>{};
  // Each session must first observe a real stored conflict. Durable copy
  // receipts live inside the encrypted vault, never in this ephemeral map.
  final conflictedSessions = <String>{};
  ready.send(incoming.sendPort);
  await for (final dynamic message in incoming) {
    if (message is! Map ||
        message['reply'] is! SendPort ||
        message['id'] is! int) {
      continue;
    }
    final reply = message['reply'] as SendPort;
    final id = message['id'] as int;
    try {
      switch (message['action']) {
        case 'create_journal':
          final journal = vault.createJournal(message['name'] as String);
          reply.send({'id': id, 'ok': true, 'journalId': journal});
        case 'list_journals':
          final journals = vault.listJournals(
            includeTrash: message['includeTrash'] == true,
          );
          reply.send({'id': id, 'ok': true, 'journals': journals});
        case 'create_journal_shelf':
          // Fictional test command only; the consumer UI must never expose
          // this path as an unrestricted real diary creation interface.
          final newId = vault.createJournal(message['name'] as String);
          final catalog = vault.listJournals(includeTrash: true);
          final newPages = vault.listEntries(journalId: newId);
          reply.send({
            'id': id, 'ok': true, 'journalId': newId,
            'journals': catalog, 'entries': newPages,
          });
        case 'manage_fictional_journal':
          final targetId = message['journalId'] as String;
          final operation = message['operation'] as String;
          final before = vault.listJournals(includeTrash: true);
          final matched = before.where((j) => j['id'] == targetId).toList();
          if (matched.length != 1) throw const JournalUnavailable();
          final target = matched.single;
          final isTrashed = target['deletedAtMs'] != null;
          if (operation == 'restore') {
            if (!isTrashed) throw const JournalUnavailable();
            vault.restoreJournal(targetId);
          } else {
            if (isTrashed) throw const JournalUnavailable();
            switch (operation) {
              case 'rename':
                vault.renameJournal(targetId, message['name'] as String);
              case 'archive':
                if (target['archived'] == true) {
                  throw const JournalUnavailable();
                }
                vault.archiveJournal(targetId, archived: true);
              case 'unarchive':
                if (target['archived'] != true) {
                  throw const JournalUnavailable();
                }
                vault.archiveJournal(targetId, archived: false);
              case 'trash':
                if (before.where((j) =>
                    j['deletedAtMs'] == null).length < 2) {
                  // Never strand a fictional vault without an accessible
                  // journal. Even direct worker callers cannot bypass this.
                  throw const JournalUnavailable();
                }
                vault.trashJournal(targetId);
              default:
                throw ArgumentError('Unsupported journal operation');
            }
          }
          final all = vault.listJournals(includeTrash: true);
          final accessible = all.where((j) =>
              j['deletedAtMs'] == null).toList();
          if (accessible.isEmpty) throw const JournalUnavailable();
          final requested = message['activeJournalId'] as String;
          final exists = accessible.any((j) => j['id'] == requested);
          final activeId = exists ? requested :
              (accessible.where((j) => j['archived'] == false).isNotEmpty
                  ? accessible.firstWhere((j) => j['archived'] == false)['id']
                  : accessible.first['id']) as String;
          final pages = vault.listEntries(journalId: activeId);
          if (pages.any((e) => e['journalId'] != activeId ||
              e['deletedAtMs'] != null)) {
            throw const JournalUnavailable();
          }
          final allPages = vault.listEntries(
              journalId: activeId, includeTrash: true);
          reply.send({
            'id': id, 'ok': true, 'journalId': activeId,
            'journals': all, 'entries': pages,
            'trashedEntries': allPages.where((e) =>
                e['deletedAtMs'] != null).toList(),
          });
        case 'manage_fictional_entry':
          final journalId = message['journalId'] as String;
          final entryId = message['entryId'] as String;
          final expectedVersion = message['expectedVersion'] as int;
          final action = message['operation'] as String;
          final journalRows = vault.listJournals(includeTrash: true);
          final matches = journalRows.where((j) =>
              j['id'] == journalId &&
              j['deletedAtMs'] == null &&
              j['archived'] == false).toList();
          if (matches.length != 1) throw const JournalUnavailable();
          final old = vault.readEntry(entryId);
          if (old == null || old['journalId'] != journalId) {
            throw const JournalUnavailable();
          }
          if (old['version'] != expectedVersion) {
            throw const JournalConflict();
          }
          if (action == 'trash' && old['deletedAtMs'] == null) {
            vault.trashEntry(entryId, expectedVersion: expectedVersion);
          } else if (action == 'restore' && old['deletedAtMs'] != null) {
            // Restore only to its original, verified writable notebook.
            vault.restoreEntry(entryId);
          } else {
            throw const JournalUnavailable();
          }
          final everyPage = vault.listEntries(
              journalId: journalId, includeTrash: true);
          if (everyPage.any((e) => e['journalId'] != journalId)) {
            throw const JournalUnavailable();
          }
          reply.send({
            'id': id, 'ok': true, 'journals':
                vault.listJournals(includeTrash: true),
            'entries': everyPage.where((e) =>
                e['deletedAtMs'] == null).toList(),
            'trashedEntries': everyPage.where((e) =>
                e['deletedAtMs'] != null).toList(),
          });
        case 'consumer_change_journal':
          final targetId = message['journalId'] as String;
          final all = vault.listJournals(includeTrash: true);
          final target = all.singleWhere((j) => j['id'] == targetId,
            orElse: () => throw const JournalUnavailable());
          final trashed = target['deletedAtMs'] != null;
          final archived = target['archived'] == true;
          if (target['name'] != message['expectedName'] ||
              archived != message['expectedArchived'] ||
              trashed != message['expectedTrashed']) {
            throw const JournalConflict();
          }
          final op = message['operation'];
          if (op == 'restore' && trashed) {
            vault.restoreJournal(targetId);
          } else {
            if (trashed) throw const JournalUnavailable();
            if ((op == 'archive' || op == 'trash') && !archived &&
                all.where((j) => j['deletedAtMs'] == null && j['archived'] == false).length < 2) {
              throw const JournalUnavailable();
            }
            switch (op) {
              case 'rename':
                vault.renameJournal(targetId, message['newName'] as String);
              case 'archive':
                if (archived) throw const JournalUnavailable();
                vault.archiveJournal(targetId, archived: true);
              case 'unarchive':
                if (!archived) throw const JournalUnavailable();
                vault.archiveJournal(targetId, archived: false);
              case 'trash':
                vault.trashJournal(targetId);
              default:
                throw const JournalUnavailable();
            }
          }
          reply.send({'id': id, 'ok': true});
        case 'consumer_change_entry':
          final source = message['journalId'] as String;
          final entryId = message['entryId'] as String;
          final expected = message['expectedVersion'] as int;
          final old = vault.readEntry(entryId);
          if (old == null || old['journalId'] != source ||
              old['version'] != expected) throw const JournalConflict();
          final journals = vault.listJournals();
          bool writable(String journalId) => journals.any((j) =>
            j['id'] == journalId && j['archived'] == false);
          if (!writable(source)) throw const JournalUnavailable();
          final op = message['operation'];
          if (op == 'restore' && old['deletedAtMs'] != null) {
            vault.restoreEntry(entryId);
          } else {
            if (old['deletedAtMs'] != null) throw const JournalUnavailable();
            if (op == 'trash') {
              vault.trashEntry(entryId, expectedVersion: expected);
            } else if (op == 'move') {
              final destination = message['destinationJournalId'] as String;
              if (!writable(destination) || destination == source) throw const JournalUnavailable();
              vault.editEntry(id: entryId, expectedVersion: expected, journalId: destination,
                title: old['title'] as String, body: old['body'] as String,
                eventAtMs: old['eventAtMs'] as int?);
            } else if (op == 'event_date') {
              final event = message['eventAtMs'] as int?;
              if (event != null && (event < -62135596800000 || event > 253402300799999)) {
                throw const JournalUnavailable();
              }
              vault.editEntry(id: entryId, expectedVersion: expected, journalId: source,
                title: old['title'] as String, body: old['body'] as String,
                eventAtMs: event);
            } else if (op == 'restore_revision') {
              final revision = vault.listRevisions(entryId).singleWhere(
                (r) => r['version'] == message['revision'],
                orElse: () => throw const JournalUnavailable());
              // Restore content/date, not historical journal placement or media.
              vault.editEntry(id: entryId, expectedVersion: expected, journalId: source,
                title: revision['title'] as String, body: revision['body'] as String,
                eventAtMs: revision['eventAtMs'] as int?);
            } else {
              throw const JournalUnavailable();
            }
          }
          reply.send({'id': id, 'ok': true});
        case 'load_journal_shelf':
          final journalId = message['journalId'] as String;
          final journals = vault.listJournals(includeTrash: true);
          if (!journals.any((j) =>
              j['id'] == journalId && j['deletedAtMs'] == null)) {
            throw const JournalUnavailable();
          }
          final pages = vault.listEntries(journalId: journalId);
          if (pages.any((entry) =>
              entry['journalId'] != journalId ||
              entry['deletedAtMs'] != null)) {
            throw const JournalUnavailable();
          }
          final allEntries = vault.listEntries(
              journalId: journalId, includeTrash: true);
          reply.send({
            'id': id, 'ok': true, 'journals': journals, 'entries': pages,
            'trashedEntries': allEntries.where((e) =>
                e['deletedAtMs'] != null).toList(),
          });
        case 'list_entries':
          final entries = vault.listEntries(
            journalId: message['journalId'] as String?,
            includeTrash: message['includeTrash'] == true,
          );
          reply.send({'id': id, 'ok': true, 'entries': entries});
        case 'read_entry':
          final record = vault.readEntry(message['entryId'] as String);
          reply.send({
            'id': id, 'ok': true, 'present': record != null,
            if (record != null) 'entry': record,
          });
        case 'history_count':
          final records = vault.listRevisions(message['entryId'] as String);
          reply.send({'id': id, 'ok': true, 'count': records.length});
        case 'read_revisions':
          final records = vault.listRevisions(message['entryId'] as String);
          reply.send({'id': id, 'ok': true, 'revisions': records});
        case 'integrity':
          reply.send({'id': id, 'ok': true, 'healthy': vault.integrityCheck()});

        case 'export_recovery_archive':
          final transferred = message['recoveryKey'] as TransferableTypedData;
          final raw = transferred.materialize().asUint8List();
          RecoveryKey? recovery;
          try {
            // The raw recovery key travels only in the isolate message, not
            // through stdout, on-disk preferences or a plaintext export.
            recovery = RecoveryKey.parse(
              base64Url.encode(raw).replaceAll('=', ''),
            );
            final archive = await vault.exportEncrypted(recoveryKey: recovery);
            try {
              reply.send({
                'id': id, 'ok': true,
                'archive': TransferableTypedData.fromList([archive]),
              });
            } finally {
              archive.fillRange(0, archive.length, 0);
            }
          } finally {
            recovery?.destroy();
            raw.fillRange(0, raw.length, 0);
          }
        case 'export_recovery_archive_v3':
          final transferred = message['recoveryKey'] as TransferableTypedData;
          final raw = transferred.materialize().asUint8List();
          RecoveryKey? recovery;
          try {
            // The raw recovery key travels only in the isolate message, not
            // through stdout, on-disk preferences or a plaintext export.
            recovery = RecoveryKey.parse(
              base64Url.encode(raw).replaceAll('=', ''),
            );
            final archive = await vault.exportEncryptedV3(recoveryKey: recovery);
            try {
              reply.send({
                'id': id, 'ok': true,
                'archive': TransferableTypedData.fromList([archive]),
              });
            } finally {
              archive.fillRange(0, archive.length, 0);
            }
          } finally {
            recovery?.destroy();
            raw.fillRange(0, raw.length, 0);
          }
        case 'start_session':
          final logical = message['sessionId'] as String;
          if (ports.containsKey(logical)) {
            throw const DraftConflict();
          }
          final port = JournalCoreDraftPort(
            vault: vault,
            journalId: message['journalId'] as String,
            sessionId: logical,
            existingEntryId: message['existingEntryId'] as String?,
          );
          final initial = port.readInitial();
          ports[logical] = port;
          reply.send({
            'id': id, 'ok': true, 'present': initial != null,
            if (initial != null) ...{
              'title': initial.content.title,
              'body': initial.content.body,
              'version': initial.version,
            },
          });
        case 'commit':
          final session = message['sessionId'] as String;
          final port = ports[session];
          if (port == null) throw const DraftConflict();
          try {
            final receipt = await port.commit(
              entryId: session,
              expectedVersion: message['expectedVersion'] as int,
              content: DraftContent(
                title: message['title'] as String,
                body: message['body'] as String,
              ),
            );
            reply.send({'id': id, 'ok': true, 'version': receipt.version});
          } on DraftConflict {
            conflictedSessions.add(session);
            rethrow;
          }
        case 'preserve_conflicted_fictional_copy':
          final session = message['sessionId'] as String;
          final originalPort = ports[session];
          if (originalPort == null || !conflictedSessions.contains(session)) {
            throw const DraftConflict();
          }
          final originalId = originalPort.persistedEntryId;
          if (originalId == null) throw const DraftConflict();
          // Validation and operation-id deduplication take place in ONE
          // encrypted SQL transaction. A retry may read the committed receipt
          // after a lost reply without creating another page.
          try {
            final copyId = vault.preserveConflictCopy(
              operationId: message['operationId'] as String,
              sourceEntryId: originalId,
              journalId: originalPort.journalId,
              expectedOriginalVersion:
                  message['expectedOriginalVersion'] as int,
              title: message['title'] as String,
              body: message['body'] as String,
            );
            reply.send({'id': id, 'ok': true, 'newEntryId': copyId});
          } on JournalUnavailable {
            // Archived/deleted/not-writable source: treat as a blocked
            // conflict, not a transient storage failure. Never retry.
            throw const DraftConflict();
          }
        case 'conflict_copies_for_source':
          final receipts = vault.conflictCopiesForSource(
            message['sourceEntryId'] as String,
          );
          reply.send({'id': id, 'ok': true, 'receipts': receipts});
        case 'persisted_id':
          final session = message['sessionId'] as String;
          final port = ports[session];
          if (port == null) throw const DraftConflict();
          reply.send({
            'id': id, 'ok': true,
            'persistedId': port.persistedEntryId,
          });
        case 'close':
          vault.close();
          incoming.close();
          reply.send({'id': id, 'ok': true});
          return;
        default:
          reply.send({'id': id, 'ok': false, 'code': 'bad_request'});
      }
    } on DraftConflict {
      reply.send({'id': id, 'ok': false, 'code': 'conflict'});
    } on JournalConflict {
      reply.send({'id': id, 'ok': false, 'code': 'conflict'});
    } catch (_) {
      // Never send text, SQL errors, native paths or key data as error details.
      reply.send({'id': id, 'ok': false, 'code': 'storage'});
    }
  }
  vault.close();
}
