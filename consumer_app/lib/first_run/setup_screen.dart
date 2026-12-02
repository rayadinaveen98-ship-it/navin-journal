import 'package:flutter/material.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../design/journal_cover.dart';
import '../design/journal_editorial.dart';
import 'first_run_controller.dart';

class FirstJournalSetup extends StatefulWidget {
  const FirstJournalSetup({super.key, required this.onCreate, required this.onBack, this.allowPersonalization = true, this.allowAppearance = true});
  final ValueChanged<FirstJournalRequest> onCreate;
  final VoidCallback onBack;
  final bool allowPersonalization, allowAppearance;
  @override
  State<FirstJournalSetup> createState() => _FirstJournalSetupState();
}
class _FirstJournalSetupState extends State<FirstJournalSetup> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(text: 'My Journal');
  final _display = TextEditingController();
  JournalAppearance _appearance = JournalAppearance.system;
  JournalCover _cover = JournalCover.sage;
  bool _submitting = false;
  void _submit() {
    if (_submitting || !_form.currentState!.validate()) return;
    setState(() => _submitting = true);
    widget.onCreate(FirstJournalRequest(journalName: _name.text.trim(),
      displayName: _display.text.trim(), appearance: _appearance, cover: _cover));
  }
  @override
  void dispose() {
    _name.dispose();
    _display.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) {
    final p = JournalPalette.of(context);
    return Scaffold(appBar: AppBar(leading: IconButton(
      tooltip: 'Back', onPressed: _submitting ? null : widget.onBack,
      icon: const Icon(Icons.arrow_back))),
      body: JournalPage(maxWidth: 520, child: Form(key: _form, child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const EditorialHeading(kicker:'THE FIRST VOLUME',title:'Make it yours',
            description:'A little personalization, or start with the defaults.'),
          const SizedBox(height: 28),
          if (widget.allowPersonalization) ...[
          TextFormField(controller: _display, maxLength: 80,
            decoration: const InputDecoration(labelText: 'Your name (optional)'),
            textInputAction: TextInputAction.next,
            validator: (v) => (v??'').trim().runes.length>80 || (v??'').trim().runes.any((r)=>r<32||r==127)
              ? 'Use up to 80 characters without control characters.' : null),
          const SizedBox(height: 12),
          ],
          TextFormField(controller: _name, maxLength: 48,
            decoration: const InputDecoration(labelText: 'First journal name'),
            validator: (v) => v == null || v.trim().isEmpty ? 'Give your journal a name.' : (v.trim().runes.length > 48 ? 'Use 48 characters or fewer.' : null)),
          const SizedBox(height: 24),
          if (widget.allowPersonalization) ...[
          Semantics(header:true,child:Text('Journal cover', style: Theme.of(context).textTheme.titleLarge)),
          const SizedBox(height: 10),
          ValueListenableBuilder<TextEditingValue>(valueListenable:_name,
            builder:(context,value,_)=>Wrap(spacing:8,runSpacing:8,children:[
              for(final c in JournalCover.values)
                JournalCoverOption(cover:c.name,selected:_cover==c,
                  previewName:value.text.trim().isEmpty?'Journal':value.text.trim(),
                  onTap:()=>setState(()=>_cover=c)),
            ])),
          const SizedBox(height: 24),
          if (widget.allowAppearance) ...[
          Text('Appearance', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 10),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final a in JournalAppearance.values)
              ChoiceChip(label: Text(switch (a) {
                JournalAppearance.system => 'System', JournalAppearance.light => 'Light',
                JournalAppearance.dark => 'Dark',
              }), selected: _appearance == a,
                onSelected: (_) => setState(() => _appearance = a)),
          ]),
          const SizedBox(height: 24),
          ],
          ],
          Text('Your journal starts on this device. Keep a separate backup before relying on it for important memories.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: p.secondary)),
          const SizedBox(height: 24),
          JournalAction(label: 'Create my journal', onPressed: _submitting ? null : _submit),
        ],
      ))),
    );
  }
}
