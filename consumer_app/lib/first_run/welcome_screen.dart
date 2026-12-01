import 'package:flutter/material.dart';
import '../design/folded_page.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';

/// First-run presentation. Render only after the application has confirmed
/// that no existing vault needs unlocking/recovery. Never creates a vault.
class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key, required this.onStartLocally,
    this.onRestore, this.onSignUp, this.onSignIn, this.animateMark = true});
  final VoidCallback onStartLocally;
  final VoidCallback? onRestore, onSignUp, onSignIn;
  final bool animateMark;

  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return Scaffold(body: JournalPage(maxWidth: 440, child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SizedBox(height: 36),
        Align(alignment: Alignment.centerLeft,
          child: FoldedPage(size: 76, animate: animateMark)),
        const SizedBox(height: 32),
        Text('Navin Journal', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: p.action)),
        const SizedBox(height: 12),
        Text('A life worth\nremembering.', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 16),
        Text('A quiet place for your thoughts, your memories and the moments that matter.',
          style: JournalTheme.reading(context)),
        const SizedBox(height: 40),
        JournalAction(label: 'Start my journal', onPressed: onStartLocally),
        const SizedBox(height: 12),
        Text('No account required.', textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: p.secondary)),
        if (onRestore != null) ...[
          const SizedBox(height: 24),
          JournalAction(label: 'Restore an existing journal', secondary: true, onPressed: onRestore),
        ],
        if (onSignUp != null) ...[
          const SizedBox(height: 12),
          JournalAction(label: 'Create an account', secondary: true, onPressed: onSignUp),
        ],
        if (onSignIn != null) TextButton(onPressed: onSignIn, child: const Text('Sign in')),
      ],
    )));
  }
}
