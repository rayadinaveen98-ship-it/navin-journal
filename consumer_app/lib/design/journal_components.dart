import 'package:flutter/material.dart';
import 'journal_theme.dart';

enum JournalLayout { compact, medium, expanded }

JournalLayout journalLayoutFor(double width) {
  if (width < JournalTheme.compactBreakpoint) return JournalLayout.compact;
  if (width < JournalTheme.expandedBreakpoint) return JournalLayout.medium;
  return JournalLayout.expanded;
}

/// A centered, scrollable reading/setup surface. The caller owns navigation
/// and focus. No hard-coded screen height or text-scale cap.
class JournalPage extends StatelessWidget {
  const JournalPage({super.key, required this.child, this.maxWidth = JournalTheme.pageWidth});
  final Widget child;
  final double maxWidth;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(builder: (context, constraints) {
      final inset = journalLayoutFor(constraints.maxWidth) == JournalLayout.compact
          ? 20.0 : 32.0;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(inset, 24, inset, 32),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: SizedBox(width: double.infinity, child: child),
          ),
        ),
      );
    }),
  );
}

class JournalSurface extends StatelessWidget {
  const JournalSurface({super.key, required this.child, this.padding = const EdgeInsets.all(20)});
  final Widget child;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: p.paper,
        border: Border.all(color: p.stroke), borderRadius: BorderRadius.circular(16)),
      // Give nested ListTiles and ink controls a Material above the paper
      // decoration without changing the approved surface color or spacing.
      child: Material(type: MaterialType.transparency,
        borderRadius: BorderRadius.circular(16),
        child: Padding(padding: padding, child: child)),
    );
  }
}

/// A missing callback intentionally disables the action, never fakes success.
class JournalAction extends StatelessWidget {
  const JournalAction({super.key, required this.label, required this.onPressed,
    this.secondary = false});
  final String label;
  final VoidCallback? onPressed;
  final bool secondary;
  @override
  Widget build(BuildContext context) => secondary
    ? OutlinedButton(onPressed: onPressed, child: Text(label, textAlign: TextAlign.center))
    : FilledButton(onPressed: onPressed, child: Text(label, textAlign: TextAlign.center));
}

/// Meaningful empty/error copy supplied by real screens, not sample data.
class JournalMessage extends StatelessWidget {
  const JournalMessage({super.key, required this.icon, required this.title,
    required this.description, this.actionLabel, this.onAction, this.isError = false});
  final IconData icon;
  final String title, description;
  final String? actionLabel;
  final VoidCallback? onAction;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return JournalSurface(child: Column(
      mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ExcludeSemantics(child: Icon(icon, size: 32, color: isError ? p.error : p.action)),
        const SizedBox(height: 16),
        Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
        const SizedBox(height: 8),
        Semantics(liveRegion: isError, child: Text(description,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: p.secondary))),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(height: 20),
          JournalAction(label: actionLabel!, onPressed: onAction),
        ],
      ],
    ));
  }
}
