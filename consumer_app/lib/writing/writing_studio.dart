import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import '../design/journal_theme.dart';
import 'conflict_review.dart';
import 'text_structure.dart';

/// User-entered non-sensitive QA text only until privacy/recovery clearance.
/// A single editor owns one session. All saves use its acknowledged controller.
class WritingStudio extends StatefulWidget {
  const WritingStudio({super.key, required this.controller, required this.status,
    required this.journalName, this.conflictReview});
  final DraftAutosaveController controller;
  final ValueNotifier<SaveIndicator> status;
  final String journalName;
  final ConflictReview? conflictReview;

  @override
  State<WritingStudio> createState() => _WritingStudioState();
}

class _WritingStudioState extends State<WritingStudio> with WidgetsBindingObserver {
  late final TextEditingController _title, _body;
  final _bodyFocus = FocusNode();
  final _bodyUndo = UndoHistoryController();
  bool _working = false, _canLeave = false;
  String? _message;
  Future<void>? _background;
  DraftAutosaveController get _draft => widget.controller;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: _draft.draft.title)..addListener(_changed);
    _body = TextEditingController(text: _draft.draft.body)..addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    widget.status.addListener(_statusChanged);
  }

  void _statusChanged() { if (mounted) setState(() {}); }

  void _changed() {
    if (_canLeave || (widget.conflictReview?.attempted ?? false)) return;
    bool composing(TextEditingController c) =>
      c.value.composing.isValid && !c.value.composing.isCollapsed;
    final active = composing(_title) || composing(_body);
    if (active && !_draft.isComposing) _draft.startComposition();
    _draft.update(title: _title.text, body: _body.text);
    if (!active && _draft.isComposing) _draft.endComposition();
    // Composition can change without a change in the actual text.
    if (mounted) setState(() {});
  }

  Future<void> _flushBackground() async {
    try { await _draft.flush(); } catch (_) { /* status remains authoritative */ }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_canLeave || _working || _background != null) return;
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused) {
      final work = _flushBackground();
      _background = work;
      unawaited(work.whenComplete(() {
        if (identical(_background, work)) _background = null;
      }));
    }
  }

  Future<void> _save({bool leave = false}) async {
    if (_working || _canLeave) return;
    if (widget.conflictReview?.attempted == true) { await _reviewConflict(); return; }
    if (_draft.isComposing) {
      setState(() => _message = 'Finish typing the current word before saving or closing.');
      return;
    }
    setState(() { _working = true; _message = null; });
    try {
      // Lock editing during the close attempt; don't discard live input.
      if (leave) {
        final safe = await _draft.closeSafely();
        if (!mounted) return;
        if (safe) {
          setState(() => _canLeave = true);
          // PopScope must rebuild with canPop=true before leaving.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).pop(true);
          });
          return;
        }
      } else {
        await _draft.flush();
      }
      if (!mounted) return;
      if (_draft.hasUnresolvedConflict) {
        setState(() => _message = 'A newer saved version exists. Your current text remains open. Do not close until the conflict is resolved.');
      } else if (_draft.isComposing || !_draft.indicator.mayLeaveSafely) {
        setState(() => _message = 'Your changes are not confirmed saved. Keep this page open and retry.');
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Could not confirm the save. Your text is still here.');
    } finally {
      if (mounted && !_canLeave) setState(() => _working = false);
    }
  }

  Future<void> _reviewConflict() async {
    final review = widget.conflictReview;
    if (_working || _canLeave || review == null ||
        !_draft.hasUnresolvedConflict || _draft.isComposing) return;
    setState(() { _working = true; _message = null; });
    try {
      final saved = await review.newest();
      if (!mounted) return;
      if (saved == null) {
        setState(() => _message = 'Newer saved page could not be verified. Your draft remains open.');
        return;
      }
      final resolved = await Navigator.push<bool>(context,
        MaterialPageRoute(builder: (_) => ConflictReviewScreen(review: review, saved: saved)));
      if (!mounted) return;
      if (resolved == true) {
        setState(() => _canLeave = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context, true);
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Review could not be opened. Your draft remains here.');
    } finally {
      if (mounted && !_canLeave) setState(() => _working = false);
    }
  }

  bool get _toolsEnabled => !_working && !_canLeave && !_draft.isComposing &&
    !(widget.conflictReview?.attempted ?? false);

  void _structure(TextStructure type) {
    if (!_toolsEnabled) return;
    final value = structureLines(_body.value, type);
    if (value == null) return;
    _bodyFocus.requestFocus();
    _body.value = value;
  }

  Widget _tools() => ValueListenableBuilder<UndoHistoryValue>(
    valueListenable: _bodyUndo,
    builder: (context, history, _) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(tooltip: 'Undo body edit', onPressed: _toolsEnabled && history.canUndo
          ? () { _bodyFocus.requestFocus(); _bodyUndo.undo(); } : null, icon: const Icon(Icons.undo)),
        IconButton(tooltip: 'Redo body edit', onPressed: _toolsEnabled && history.canRedo
          ? () { _bodyFocus.requestFocus(); _bodyUndo.redo(); } : null, icon: const Icon(Icons.redo)),
        IconButton(tooltip: 'Bullet list (plain text)', onPressed: _toolsEnabled && _body.selection.isValid
          ? () => _structure(TextStructure.bullet) : null, icon: const Icon(Icons.format_list_bulleted)),
        IconButton(tooltip: 'Numbered list (plain text)', onPressed: _toolsEnabled && _body.selection.isValid
          ? () => _structure(TextStructure.numbered) : null, icon: const Icon(Icons.format_list_numbered)),
        IconButton(tooltip: 'Quote (plain text)', onPressed: _toolsEnabled && _body.selection.isValid
          ? () => _structure(TextStructure.quote) : null, icon: const Icon(Icons.format_quote)),
      ]),
    ));

  String _label(SaveIndicator s) {
    if (_draft.isComposing) return 'Typing · composition in progress';
    return switch (s.phase) {
      SavePhase.pristine => 'New page',
      SavePhase.dirty => 'Unsaved changes',
      SavePhase.saving => 'Saving…',
      SavePhase.saved => 'Saved on this device',
      SavePhase.error => 'Save failed · retry',
      SavePhase.conflict => 'Another version exists',
    };
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.status.removeListener(_statusChanged);
    _title.removeListener(_changed);
    _body.removeListener(_changed);
    _title.dispose();
    _body.dispose();
    _bodyFocus.dispose();
    _bodyUndo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    final theme = Theme.of(context);
    return PopScope(canPop: _canLeave, onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_save(leave: true));
    }, child: Scaffold(
      backgroundColor: p.paper,
      appBar: AppBar(
        backgroundColor: p.paper,
        leading: IconButton(tooltip: 'Close and save', icon: const Icon(Icons.close),
          onPressed: _working ? null : () => unawaited(_save(leave: true))),
        title: Text(widget.journalName, overflow: TextOverflow.ellipsis),
        actions: [TextButton(onPressed: _working ? null : () => unawaited(_save()),
          child: const Text('Save'))],
      ),
      body: SafeArea(top: false, child: Column(children: [
        ValueListenableBuilder<SaveIndicator>(
          valueListenable: widget.status, builder: (context, s, _) {
            final issue = s.phase == SavePhase.error || s.phase == SavePhase.conflict;
            return Padding(padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Semantics(liveRegion: true, child: Text(_label(s),
                textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(
                  color: issue ? p.error : s.phase == SavePhase.saved && !_draft.isComposing
                    ? p.success : p.secondary))));
          }),
        if (_draft.hasUnresolvedConflict && widget.conflictReview != null)
          TextButton(onPressed: _working || _draft.isComposing ? null : _reviewConflict,
            child: const Text('Review conflicting changes')),
        if (_message != null) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Text(_message!, style: TextStyle(color: p.error))),
        Expanded(child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.manual,
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
          child: Center(child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: JournalTheme.pageWidth),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              TextField(key: const ValueKey('entry-title'), controller: _title,
                readOnly: _working || (widget.conflictReview?.attempted ?? false), textInputAction: TextInputAction.next,
                onSubmitted: (_) => _bodyFocus.requestFocus(),
                style: theme.textTheme.headlineLarge,
                decoration: const InputDecoration(hintText: 'Title (optional)',
                  filled: false, border: InputBorder.none, enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none, contentPadding: EdgeInsets.zero)),
              const SizedBox(height: 12),
              _tools(),
              TextField(key: const ValueKey('entry-body'), controller: _body, undoController: _bodyUndo,
                focusNode: _bodyFocus, readOnly: _working || (widget.conflictReview?.attempted ?? false), autofocus: _draft.draft.isBlank,
                keyboardType: TextInputType.multiline, textCapitalization: TextCapitalization.sentences,
                maxLines: null, minLines: 8, style: JournalTheme.reading(context),
                decoration: const InputDecoration(hintText: 'What is on your mind?',
                  filled: false, border: InputBorder.none, enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none, contentPadding: EdgeInsets.zero)),
            ]),
          )),
        )),
      ])),
    ));
  }
}
