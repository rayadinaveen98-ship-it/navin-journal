import 'package:flutter/material.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';

/// QA-only, one operation per existing worker session. A lost reply is
/// reconciled by reading the durable receipt; never blindly write again.
class ConflictReview {
  ConflictReview(this.session);
  final IsolateJournalEditorSession session;
  bool attempted = false;
  DraftContent? _snapshot;

  Future<Map<String, Object?>?> newest() async {
    final id = await session.persistedEntryId();
    if (id == null) return null;
    final row = await session.worker.readEntry(id);
    if (row == null || row['deletedAtMs'] != null ||
        (row['version'] as int) <= session.indicator.databaseVersion) return null;
    return row;
  }

  Future<bool> preserveOrCheck() async {
    final c = session.controller;
    if (!c.hasUnresolvedConflict || c.isComposing || c.draft.isBlank) return false;
    if (!attempted) {
      attempted = true;
      _snapshot = c.draft;
      try { await session.preserveConflictCopyAsNew(); } catch (_) {
        // May have committed. Continue with read-only reconciliation.
      }
    }
    final snapshot = _snapshot;
    if (snapshot == null || c.draft != snapshot || c.isComposing) return false;
    final source = await session.persistedEntryId();
    if (source == null) return false;
    final receipts = await session.worker.fictionalConflictCopiesForSource(source);
    final matches = receipts.where((r) => r['operationId'] == session.sessionId &&
      r['sourceEntryId'] == source &&
      r['expectedOriginalVersion'] == c.indicator.databaseVersion).toList();
    if (matches.length != 1) return false;
    final id = matches.single['copyEntryId'] as String;
    if (id == source) return false;
    final copy = await session.worker.readEntry(id);
    if (copy == null || copy['deletedAtMs'] != null ||
        copy['journalId'] != matches.single['journalId'] ||
        copy['title'] != snapshot.title || copy['body'] != snapshot.body) return false;
    // Not an acknowledgement of a write to the original entry.
    return c.closeAfterVerifiedSeparateCopy(snapshot);
  }
}

class ConflictReviewScreen extends StatefulWidget {
  const ConflictReviewScreen({super.key, required this.review, required this.saved});
  final ConflictReview review;
  final Map<String, Object?> saved;
  @override State<ConflictReviewScreen> createState() => _ConflictReviewScreenState();
}
class _ConflictReviewScreenState extends State<ConflictReviewScreen> {
  bool _busy = false;
  String? _error;
  Future<void> _preserve() async {
    if (_busy) return;
    setState(() { _busy = true; _error = null; });
    try {
      final verified = await widget.review.preserveOrCheck();
      if (!mounted) return;
      if (verified) {
        setState(() => _busy = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context, true);
        });
        return;
      }
      setState(() => _error = 'Separate page not confirmed. Keep this draft open; check the saved receipt again.');
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not check the receipt. Your draft remains open.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _panel(String heading, String title, String body) => JournalSurface(child: Column(
    crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(header: true, child: Text(heading, style: Theme.of(context).textTheme.titleLarge)),
      const SizedBox(height: 12),
      if (title.isNotEmpty) Text(title, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8),
      Text(body, style: JournalTheme.reading(context)),
    ]));

  @override Widget build(BuildContext context) {
    final draft = widget.review.session.controller.draft;
    final saved = _panel('Newest saved page', widget.saved['title'] as String, widget.saved['body'] as String);
    final local = _panel('Your unsaved draft', draft.title, draft.body);
    return PopScope(canPop: !_busy, child: Scaffold(
      appBar: AppBar(title: const Text('Review changes')),
      body: JournalPage(maxWidth: 1060, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Keep both versions', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 12),
        const Text('A newer version exists. Saving your draft as a separate page will not overwrite the original.'),
        const SizedBox(height: 20),
        LayoutBuilder(builder: (_, constraints) => constraints.maxWidth >= 720
          ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: saved), const SizedBox(width: 16), Expanded(child: local)])
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [saved, const SizedBox(height: 12), local])),
        const SizedBox(height: 24),
        JournalAction(label: widget.review.attempted ? 'Check saved copy' : 'Save as a new page and close',
          onPressed: _busy || draft.isBlank ? null : _preserve),
        if (_busy) const LinearProgressIndicator(),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_error!)),
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Return to draft')),
      ]))));
  }
}
