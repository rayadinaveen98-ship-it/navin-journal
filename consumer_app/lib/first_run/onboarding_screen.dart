import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../design/journal_editorial.dart';

class _TourPage {
  const _TourPage(this.chapter, this.title, this.description);
  final String chapter, title, description;
}
const _pages = [
  _TourPage('THE WRITING DESK', 'A space for every thought',
    'Write about your day, capture an idea, or simply put your feelings into words. There is no right way to journal.'),
  _TourPage('YOUR COLLECTION', 'Keep what matters',
    'Organize your stories into journals and return to the moments you want to remember.'),
  _TourPage('YOUR PRIVATE SPACE', 'Your stories, your choice',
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
          JournalTourArt(chapter:_index),
          const SizedBox(height: 28),
          AnimatedSwitcher(duration: JournalTheme.motion(context),
            child: EditorialHeading(key:ValueKey(_index),kicker:page.chapter,
              title:page.title,description:page.description)),
          const SizedBox(height: 32),
          JournalAction(label: _index == _pages.length - 1
            ? (widget.replay ? 'Done' : 'Make it mine') : 'Continue', onPressed: _next),
        ],
      )),
    );
  }
}
