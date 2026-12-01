import 'package:flutter/foundation.dart';

/// A native/storage adapter must inspect authoritative durable state, not a
/// preference flag. A present but incomplete vault is never considered absent.
enum VaultPresence { absent, ready, locked, recoveryPending, inconsistent }
enum FirstRunStage { inspecting, welcome, tour, setup, creating, home, locked, recovery, blocked }
enum JournalAppearance { system, light, dark }
enum JournalCover { sage, clay, linen, slate }

@immutable
class FirstJournalRequest {
  const FirstJournalRequest({
    required this.journalName, this.displayName = '',
    this.appearance = JournalAppearance.system, this.cover = JournalCover.sage,
  });
  final String journalName, displayName;
  final JournalAppearance appearance;
  final JournalCover cover;

  bool get valid => journalName.trim().isNotEmpty &&
      journalName.trim().runes.length <= 48 && displayName.trim().runes.length <= 80 &&
      !displayName.trim().runes.any((r)=>r<32||r==127);
}

/// Implementation must recheck absence within an exclusive create operation,
/// never overwrite, persist profile/journal data only in the encrypted vault,
/// commit the starter journal and durable completion state, then independently
/// verify it can reopen. Errors may mean an ambiguous commit; never auto-retry.
/// No account, backup or lock setting is implied by a successful local create.
abstract interface class FirstRunPort {
  Future<VaultPresence> inspect();
  Future<void> createFirstJournal(FirstJournalRequest request);
}

class FirstRunController extends ChangeNotifier {
  FirstRunController(this._port);
  final FirstRunPort _port;
  FirstRunStage _stage = FirstRunStage.inspecting;
  FirstRunStage get stage => _stage;
  bool _busy = false, _disposed = false;
  bool get busy => _busy;
  bool _creationUncertain = false;
  bool get creationUncertain => _creationUncertain;

  void _set(FirstRunStage next) {
    if (_disposed) return;
    _stage = next;
    notifyListeners();
  }

  FirstRunStage _route(VaultPresence state) => switch (state) {
    VaultPresence.absent => FirstRunStage.welcome,
    VaultPresence.ready => FirstRunStage.home,
    VaultPresence.locked => FirstRunStage.locked,
    VaultPresence.recoveryPending => FirstRunStage.recovery,
    VaultPresence.inconsistent => FirstRunStage.blocked,
  };

  /// Reinspection is also the only permitted retry after an uncertain create.
  Future<void> inspect() async {
    if (_busy || _disposed) return;
    _busy = true;
    _set(FirstRunStage.inspecting);
    try {
      final result = await _port.inspect();
      if (_disposed) return;
      _creationUncertain = false;
      _busy = false;
      _set(_route(result));
    } catch (_) {
      if (_disposed) return;
      _busy = false;
      _set(FirstRunStage.blocked);
    }
  }

  void startTour() {
    if (!_busy && _stage == FirstRunStage.welcome) _set(FirstRunStage.tour);
  }
  void finishTour() {
    if (!_busy && _stage == FirstRunStage.tour) _set(FirstRunStage.setup);
  }
  void backToWelcome() {
    if (!_busy && (_stage == FirstRunStage.tour || _stage == FirstRunStage.setup)) {
      _set(FirstRunStage.welcome);
    }
  }

  Future<void> create(FirstJournalRequest request) async {
    if (_disposed || _busy || _stage != FirstRunStage.setup || !request.valid) return;
    _busy = true;
    _set(FirstRunStage.creating);
    try {
      // The adapter must additionally enforce the exclusive absence check.
      final before = await _port.inspect();
      if (_disposed) return;
      if (before != VaultPresence.absent) {
        _busy = false;
        _set(_route(before));
        return;
      }
      await _port.createFirstJournal(request);
      if (_disposed) return;
      final after = await _port.inspect();
      if (_disposed) return;
      _busy = false;
      if (after == VaultPresence.ready || after == VaultPresence.locked) {
        _creationUncertain = false;
        _set(_route(after));
      } else {
        _creationUncertain = true;
        _set(after == VaultPresence.recoveryPending
            ? FirstRunStage.recovery : FirstRunStage.blocked);
      }
    } catch (_) {
      if (_disposed) return;
      _busy = false;
      _creationUncertain = true;
      _set(FirstRunStage.blocked);
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
