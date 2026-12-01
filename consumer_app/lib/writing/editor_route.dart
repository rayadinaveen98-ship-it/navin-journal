import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'package:navin_journal_editor/journal_editor_isolate.dart';
import '../design/journal_components.dart';
import 'writing_studio.dart';
import 'conflict_review.dart';

/// Opens exactly one worker session per route; no sample text, no local
/// alternate draft store. The same worker owns the confirmed entry.
class EditorRoute extends StatefulWidget {
  const EditorRoute({super.key, required this.worker, required this.journalId,
    required this.journalName, this.entryId});
  final JournalEditorWorker worker;
  final String journalId, journalName;
  final String? entryId;
  @override
  State<EditorRoute> createState() => _EditorRouteState();
}

class _EditorRouteState extends State<EditorRoute> {
  IsolateJournalEditorSession? _session;
  ValueNotifier<SaveIndicator>? _status;
  ConflictReview? _review;
  bool _loading = true;
  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    if (_session != null) return;
    try {
      final session = await widget.worker.startSession(journalId: widget.journalId,
        existingEntryId: widget.entryId,
        onIndicator: (value) { if (mounted) _status?.value = value; });
      if (!mounted) {
        await session.closeSafely();
        return;
      }
      setState(() {
        _session = session;
        _review = ConflictReview(session);
        _status = ValueNotifier(session.indicator);
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _status?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) return WritingStudio(controller: session.controller,
      status: _status!, journalName: widget.journalName, conflictReview: _review);
    return Scaffold(appBar: AppBar(title: const Text('Writing Studio')),
      body: _loading ? const Center(child: CircularProgressIndicator())
        : JournalPage(child: JournalMessage(icon: Icons.error_outline,
          title: 'Could not open this page', description: 'No entry has been replaced.',
          isError: true, actionLabel: 'Try again', onAction: () {
            setState(() => _loading = true);
            unawaited(_open());
          })));
  }
}
