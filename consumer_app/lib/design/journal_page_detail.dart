import 'package:flutter/material.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'journal_theme.dart';

/// Small date / chapter marker shared by the writer and reader. Caller
/// supplies the true date or journal label, never a fabricated timestamp.
class PageImprint extends StatelessWidget {
  const PageImprint({super.key,required this.label,this.favorite=false});
  final String label;
  final bool favorite;
  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context);
    return Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Icon(favorite?Icons.bookmark:Icons.bookmark_border,
        color:p.clay,size:18,semanticLabel:favorite?'Favorite':null),
      const SizedBox(width:9),
      Expanded(child:Text(label,style:Theme.of(context).textTheme.labelMedium
        ?.copyWith(color:p.secondary,fontWeight:FontWeight.w600))),
    ]);
  }
}

/// One authoritative save label. No completion icon until storage has
/// acknowledged the current content; pristine is not a committed page.
class PageSaveSeal extends StatelessWidget {
  const PageSaveSeal({super.key,required this.indicator,required this.label,
    required this.blocked,required this.composing});
  final SaveIndicator indicator;
  final String label;
  final bool blocked,composing;
  bool get confirmed=>!blocked&&!composing&&indicator.phase==SavePhase.saved&&
    !indicator.hasUnsavedChanges&&indicator.databaseVersion>0;
  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context);
    final failed=blocked||indicator.phase==SavePhase.error||indicator.phase==SavePhase.conflict;
    final color=failed?p.error:confirmed?p.success:p.secondary;
    final glyph=failed?Icons.error_outline:confirmed?Icons.check_circle_outline:
      indicator.phase==SavePhase.saving&&!composing?Icons.hourglass_top:Icons.edit_outlined;
    return Semantics(liveRegion:true,container:true,label:label,
      child:ExcludeSemantics(child:Row(children:[
        Icon(glyph,size:17,color:color),
        const SizedBox(width:8),
        Expanded(child:Text(label,style:Theme.of(context).textTheme.labelMedium
          ?.copyWith(color:color))),
      ])));
  }
}
