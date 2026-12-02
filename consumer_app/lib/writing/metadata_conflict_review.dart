import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../design/journal_editorial.dart';
import 'rich_body_controller.dart';

class MetadataConflictReviewScreen extends StatefulWidget {
  const MetadataConflictReviewScreen({super.key,required this.session});
  final MetadataEditorSession session;
  @override State<MetadataConflictReviewScreen> createState()=>_MetadataConflictReviewScreenState();
}
class _MetadataConflictReviewScreenState extends State<MetadataConflictReviewScreen>{
  late Future<MetadataConflictVersion> _saved;
  bool _busy=false,_done=false;
  String? _notice;
  @override void initState(){super.initState();_saved=widget.session.readConflict();}
  Future<void> _preserve(MetadataConflictVersion reviewed) async{
    if(_busy||_done)return;
    setState((){_busy=true;_notice=null;});
    try{
      final verified=await widget.session.preserveReviewedConflict(reviewed);
      if(!mounted)return;
      if(verified){
        setState((){_done=true;_busy=false;});
        WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)Navigator.pop(context,true);});
        return;
      }
      setState(()=>_notice='Separate page not confirmed. Keep your draft open.');
    }on MetadataWorkerConflict{
      if(mounted)setState((){_notice='The saved version changed. Review it again before saving a copy.';
        _saved=widget.session.readConflict();});
    }catch(_){
      if(mounted)setState(()=>_notice=widget.session.requiresReconciliation?
        'Save acknowledgement is unknown. The draft is still in memory; do not close the app.':
        'Could not confirm the separate page. Check again without creating another copy.');
    }finally{if(mounted&&!_done)setState(()=>_busy=false);}
  }
  Widget _panel(String label,MetadataDraft draft){
    final f=draft.fields;
    final rich=RichBodyController(draft.content.body,
      [for(final s in f['spans'] as List)Map<String,dynamic>.from(s as Map)]);
    late final TextSpan span;
    try{span=rich.buildTextSpan(context:context,style:JournalTheme.reading(context),withComposing:false);}
    finally{rich.dispose();}
    return BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Semantics(header:true,child:Text(label,style:Theme.of(context).textTheme.titleLarge)),
      const SizedBox(height:12),
      if(draft.content.title.isNotEmpty)Text(draft.content.title,style:Theme.of(context).textTheme.titleLarge),
      const SizedBox(height:8),SelectableText.rich(span),
      const SizedBox(height:12),
      Wrap(spacing:8,runSpacing:6,children:[
        if(f['favorite']==true)const Chip(avatar:Icon(Icons.star_outline),label:Text('Favorite')),
        if(f['mood']!=null)Chip(label:Text(f['mood'] as String)),
        for(final tag in f['tags'] as List)Chip(label:Text(tag as String)),
      ]),
      if(f['eventAtMs']!=null)Text('Memory date: '+MaterialLocalizations.of(context).formatFullDate(
        DateTime.fromMillisecondsSinceEpoch(f['eventAtMs'] as int))),
    ]));
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:!_busy,child:Scaffold(
    appBar:AppBar(title:const Text('Review changes')),
    body:JournalPage(maxWidth:1060,child:FutureBuilder<MetadataConflictVersion>(future:_saved,builder:(context,s){
      if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      if(!s.hasData||s.hasError)return JournalMessage(icon:Icons.error_outline,title:'Saved version unavailable',
        description:'Your draft remains open. No original page was overwritten.',
        actionLabel:'Check again',onAction:widget.session.requiresReconciliation?null:()=>setState(()=>_saved=widget.session.readConflict()));
      final saved=s.data!,local=widget.session.draft;
      return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const EditorialHeading(kicker:'REVIEW YOUR PAGE',title:'Keep both versions',
          description:'A newer saved page exists. Keep your draft as a separate page without replacing the original.'),
        const SizedBox(height:20),
        LayoutBuilder(builder:(_,constraints){
          final original=_panel('Saved page · version '+saved.version.toString(),saved.draft);
          final draft=_panel('Your unsaved draft',local);
          return constraints.maxWidth>=720?Row(crossAxisAlignment:CrossAxisAlignment.start,
            children:[Expanded(child:original),const SizedBox(width:16),Expanded(child:draft)]):
            Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[original,const SizedBox(height:12),draft]);
        }),
        const SizedBox(height:20),
        JournalAction(label:widget.session.copyAttempted?'Check saved copy':'Save as a separate page',
          onPressed:_busy||_done||widget.session.requiresReconciliation?null:()=>_preserve(saved)),
        if(_busy)const LinearProgressIndicator(),
        if(_notice!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_notice!,style:TextStyle(color:JournalPalette.of(context).error))),
        TextButton(onPressed:_busy||_done?null:()=>Navigator.pop(context,false),child:const Text('Return to draft')),
      ]);
    }))));
}
