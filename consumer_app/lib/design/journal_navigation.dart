import 'package:flutter/material.dart';
import 'journal_components.dart';
import 'journal_theme.dart';
import 'folded_page.dart';

enum JournalDestination {
  today('Today', Icons.home_outlined, Icons.home),
  journals('Journals', Icons.menu_book_outlined, Icons.menu_book),
  memories('Memories', Icons.calendar_today_outlined, Icons.calendar_today),
  discover('Discover', Icons.search_outlined, Icons.search);
  const JournalDestination(this.label, this.icon, this.selectedIcon);
  final String label;
  final IconData icon, selectedIcon;
}

/// Presentation only: parent owns routes and actual write capability.
/// Layout is shared across the app; editor can hide navigation entirely.
class JournalNavigation extends StatelessWidget {
  const JournalNavigation({super.key, required this.selected,
    required this.onSelected, required this.child, this.onWrite,
    this.hideNavigation = false, this.available = JournalDestination.values});
  final JournalDestination selected;
  final ValueChanged<JournalDestination> onSelected;
  final Widget child;
  final VoidCallback? onWrite;
  final bool hideNavigation;
  final List<JournalDestination> available;

  @override
  Widget build(BuildContext context) {
    if (hideNavigation) return child;
    return LayoutBuilder(builder: (context, constraints) {
      final layout = journalLayoutFor(constraints.maxWidth);
      if (layout == JournalLayout.compact) {
        return Column(children: [
          Expanded(child: child),
          SafeArea(top: false, child: _CompactNavigation(
            selected: selected, onSelected: onSelected, available: available)),
        ]);
      }
      return Row(children: [
        SafeArea(right: false, child: SizedBox(
          width: layout == JournalLayout.expanded ? 196 : 100,
          child: _SideNavigation(selected: selected, onSelected: onSelected,
            onWrite: onWrite, available: available, expanded: layout == JournalLayout.expanded),
        )),
        Expanded(child: child),
      ]);
    });
  }
}

class _CompactNavigation extends StatelessWidget {
  const _CompactNavigation({required this.selected, required this.onSelected, required this.available});
  final JournalDestination selected;
  final ValueChanged<JournalDestination> onSelected;
  final List<JournalDestination> available;
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    final large = MediaQuery.textScalerOf(context).scale(12) > 18;
    final narrow = MediaQuery.sizeOf(context).width < 340;
    return DecoratedBox(
      decoration: BoxDecoration(color: p.paper,
        border: Border(top: BorderSide(color: p.stroke))),
      child: Row(children: [
        for (final item in available)
          Expanded(child: _DestinationButton(item: item,
            selected: item == selected, onTap: () => onSelected(item),
            vertical: true, showLabel: !large && !narrow)),
      ]),
    );
  }
}

class _SideNavigation extends StatelessWidget {
  const _SideNavigation({required this.selected, required this.onSelected,
    required this.onWrite, required this.expanded, required this.available});
  final JournalDestination selected;
  final ValueChanged<JournalDestination> onSelected;
  final VoidCallback? onWrite;
  final bool expanded;
  final List<JournalDestination> available;
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(color: p.subtle,
        border: Border(right: BorderSide(color: p.stroke))),
      child: ListView(padding: const EdgeInsets.all(12), children: [
        const Center(child: FoldedPage(size: 42)),
        const SizedBox(height: 24),
        for (final item in available)
          Padding(padding: const EdgeInsets.only(bottom: 6),
            child: _DestinationButton(item: item, selected: item == selected,
              onTap: () => onSelected(item), vertical: !expanded)),
        if (onWrite != null) ...[
          const SizedBox(height: 16),
          if (expanded) JournalAction(label: 'Write', onPressed: onWrite)
          else IconButton.filled(onPressed: onWrite,
            tooltip: 'Write an entry', icon: const Icon(Icons.edit_outlined)),
        ],
      ]),
    );
  }
}

class _DestinationButton extends StatelessWidget {
  const _DestinationButton({required this.item, required this.selected,
    required this.onTap, required this.vertical, this.showLabel = true});
  final JournalDestination item;
  final bool selected, vertical, showLabel;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    final color = selected ? p.action : p.secondary;
    final icon = Icon(selected ? item.selectedIcon : item.icon, color: color, size: 23);
    final label = Text(item.label, textAlign: vertical ? TextAlign.center : TextAlign.start,
      maxLines: 2, overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        color: color));
    return Semantics(button: true, selected: selected, label: item.label,
      onTap: onTap, child: ExcludeSemantics(child: Tooltip(message: item.label,
        child: Material(color: selected ? p.paper : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(borderRadius: BorderRadius.circular(12), onTap: onTap,
            child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
              child: Padding(padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
                child: vertical ? Column(mainAxisSize: MainAxisSize.min, children: [
                  icon, if (showLabel) ...[const SizedBox(height: 4), label],
                ]) : Row(children: [const SizedBox(width: 8), icon,
                  const SizedBox(width: 10), Expanded(child: label)]),
              ),
            ),
          ),
        ),
      )),
    );
  }
}
