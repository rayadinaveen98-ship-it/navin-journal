import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';

class _TourPage {
  const _TourPage(this.icon, this.title, this.description);
  final IconData icon;
  final String title, description;
}
const _pages = [
  _TourPage(Icons.edit_note_outlined, 'A space for every thought',
    'Write about your day, capture an idea, or simply put your feelings into words. There is no right way to journal.'),
  _TourPage(Icons.auto_stories_outlined, 'Keep what matters',
    'Organize your stories into journals and return to the moments you want to remember.'),
  _TourPage(Icons.lock_outline, 'Your stories, your choice',
    'Start on this device without an account. A local save is not a separate backup. Keep a verified archive when recovery is available.'),
];

/// Reusable for first run or an in-app tour. Completion never creates a vault
/// and replay never alters setup state. The parent supplies the destination.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.onFinish, this.replay = false});
  final VoidCallback onFinish;
  final bool replay;
  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}
class _OnboardingScreenState extends State<OnboardingScreen> {
  int _index = 0;
  void _next() {
    if (_index == _pages.length - 1) {
      widget.onFinish();
    } else {
      setState(() => _index++);
    }
  }
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    final page = _pages[_index];
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: _index > 0 ? IconButton(tooltip: 'Previous',
          onPressed: () => setState(() => _index--),
          icon: const Icon(Icons.arrow_back)) : null,
        actions: [TextButton(onPressed: widget.onFinish,
          child: Text(widget.replay ? 'Close' : 'Skip'))],
      ),
      body: JournalPage(maxWidth: 480, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('${_index + 1} of ${_pages.length}',
            style: Theme.of(context).textTheme.labelLarge?.copyWith(color: p.secondary)),
          const SizedBox(height: 24),
          ClipRRect(borderRadius: BorderRadius.circular(24), child: ColoredBox(
            color: p.subtle, child: SizedBox(height: 174,
              child: Center(child: ExcludeSemantics(child: Icon(page.icon,
                size: 76, color: p.action)))))),
          const SizedBox(height: 28),
          AnimatedSwitcher(duration: JournalTheme.motion(context),
            child: Column(key: ValueKey(_index),
              crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Semantics(header: true, child: Text(page.title,
                  style: Theme.of(context).textTheme.headlineLarge)),
                const SizedBox(height: 16),
                Text(page.description, style: JournalTheme.reading(context)),
              ])),
          const SizedBox(height: 32),
          JournalAction(label: _index == _pages.length - 1
            ? (widget.replay ? 'Done' : 'Make it mine') : 'Continue', onPressed: _next),
        ],
      )),
    );
  }
}
