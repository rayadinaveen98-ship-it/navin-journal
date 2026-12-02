import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../design/journal_page_detail.dart';
import '../design/journal_editorial.dart';
import '../writing/metadata_writing_studio.dart';
import '../writing/rich_body_controller.dart';
import 'journal_library.dart' show confirmJournalAction;
import 'metadata_media.dart';
import '../settings/deletion_confirmation.dart';

class MetadataPageReader extends StatefulWidget{
  const MetadataPageReader({super.key,required this.worker,required this.entryId,
    required this.journalId,required this.journalName,required this.writable});
  final MetadataStorageWorker worker;
  final String entryId,journalId,journalName;
  final bool writable;
  @override State<MetadataPageReader> createState()=>_MetadataPageReaderState();
}
class _MetadataPageReaderState extends State<MetadataPageReader>{
  late Future<Map<String,dynamic>> _read;
  bool _busy=false;
  String? _notice;
  @override void initState(){super.initState();_read=widget.worker.entry(widget.entryId);}
  void _reload(){if(mounted)setState(()=>_read=widget.worker.entry(widget.entryId));}
  bool get _enabled=>!_busy&&!widget.worker.requiresReopen;
  Future<void> _edit() async{
    if(!_enabled)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataEditorRoute(worker:widget.worker,
      journalId:widget.journalId,journalName:widget.journalName,entryId:widget.entryId)));
    if(mounted)_reload();
  }
  Future<void> _history(Map<String,dynamic> state) async{
    final history=(state['revisions'] as List).reversed.toList();
    final selected=await Navigator.push<int>(context,MaterialPageRoute(builder:(routeContext)=>Scaffold(
      appBar:AppBar(title:const Text('Version history')),body:JournalPage(child:Column(
        crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          if(history.isEmpty)const Text('No previous versions yet.'),
          for(final row in history)Padding(padding:const EdgeInsets.only(bottom:12),child:BoundPaper(child:Column(
            crossAxisAlignment:CrossAxisAlignment.stretch,children:[
              PageImprint(label:'Version '+row['version'].toString()),const SizedBox(height:12),
              Text(row['title'] as String,style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif')),
              const SizedBox(height:12),
              MetadataReadBody(body:row['body'] as String,spans:_spans(state,row['version'] as int)),
              if(widget.writable)TextButton(onPressed:()=>Navigator.pop(routeContext,row['version'] as int),child:const Text('Restore this version')),
            ]))),
        ])))));
    if(selected==null||!mounted||!_enabled)return;
    if(!await confirmJournalAction(context,'Restore version?','The current version stays in history.'))return;
    if(!mounted||!_enabled)return;
    setState((){_busy=true;_notice=null;});
    try{await widget.worker.changeEntry({'entryId':widget.entryId,'expectedVersion':state['entry']['version'],
      'operation':'restore_revision','revision':selected});}
    catch(_){if(mounted)setState(()=>_notice='Restore not confirmed. Review the saved state before trying again.');}
    finally{if(mounted){setState(()=>_busy=false);if(!widget.worker.requiresReopen)_reload();}}
  }
  Future<void> _attach(Map entry,bool photo) async{
    if(!_enabled)return;
    setState((){_busy=true;_notice=null;});
    try{await importSavedMedia(widget.worker,widget.entryId,entry['version'] as int,photo);}
    catch(_){if(mounted)setState(()=>_notice=widget.worker.requiresReopen?
      'Attachment not confirmed. Reopen and check the page before trying again.':
      'Could not import this file. Check format, ${widget.worker.mediaFixture?50:2} MiB limit and available journal space.');}
    finally{if(mounted){setState(()=>_busy=false);if(!widget.worker.requiresReopen)_reload();}}
  }
  Future<void> _removeMedia(Map entry,Map row) async{
    if(!_enabled||!widget.writable)return;
    if(!await confirmPermanentDeletion(context,subject:'this attachment',
      detail:widget.worker.mediaFixture?'The attachment will disappear from the page. Encrypted bytes are retained pending verified cleanup. Written content and history stay intact.':'The saved attachment will be removed. Written content and revision history stay intact.'))return;
    if(!mounted||!_enabled)return;
    setState((){_busy=true;_notice=null;});
    try{
      await widget.worker.removeMedia(widget.entryId,entry['version'] as int,row['id'] as String,row['sha256'] as String);
      final verified=await widget.worker.entry(widget.entryId);
      if((verified['attachments'] as List).any((a)=>a['id']==row['id']))throw StateError('Removal not confirmed');
    }catch(_){if(mounted)setState(()=>_notice='Attachment removal not confirmed. Review the saved state.');}
    finally{if(mounted){setState(()=>_busy=false);if(!widget.worker.requiresReopen)_reload();}}
  }
  Future<void> _media(Map row) async{
    if(!_enabled)return;
    setState(()=>_busy=true);
    try{await Navigator.push(context,MaterialPageRoute(builder:(_)=>widget.worker.mediaFixture?MediaQaView(
      worker:widget.worker,entryId:widget.entryId,row:row):MetadataMediaView(
      worker:widget.worker,entryId:widget.entryId,row:row)));}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  static Map? _annotation(Map<String,dynamic> state,int version){
    for(final row in state['annotations'] as List){if(row['version']==version)return row as Map;}
    return null;
  }
  static List<Map<String,dynamic>> _spans(Map<String,dynamic> state,int version)=>[
    for(final item in _annotation(state,version)?['spans'] as List? ?? const [])
      Map<String,dynamic>.from(item as Map),
  ];
  @override Widget build(BuildContext context)=>FutureBuilder<Map<String,dynamic>>(future:_read,builder:(context,s){
    final state=s.data;
    final entry=state?['entry'] as Map?;
    final valid=s.connectionState==ConnectionState.done&&!s.hasError&&entry!=null&&
      entry['journalId']==widget.journalId&&entry['deletedAtMs']==null;
    return PopScope(canPop:!_busy,child:Scaffold(backgroundColor:JournalPalette.of(context).paper,appBar:AppBar(title:Text(widget.journalName),actions:[
      if(valid)IconButton(tooltip:'Version history',onPressed:_enabled?()=>_history(state!):null,icon:const Icon(Icons.history)),
      if(valid&&widget.writable)TextButton(onPressed:_enabled?_edit:null,child:const Text('Edit')),
    ]),body:s.connectionState!=ConnectionState.done?const Center(child:CircularProgressIndicator()):
      !valid?JournalPage(child:JournalMessage(icon:Icons.error_outline,title:'Page unavailable',description:'No data was replaced.',
        actionLabel:'Reload',onAction:_enabled?_reload:null)):
      JournalPage(child:_page(state!,entry))));
  });
  Widget _page(Map<String,dynamic> state,Map entry){
    final a=_annotation(state,entry['version'] as int);
    final theme=Theme.of(context),p=JournalPalette.of(context);
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(_notice!=null)Text(_notice!,style:TextStyle(color:JournalPalette.of(context).error)),
      PageImprint(label:MaterialLocalizations.of(context).formatFullDate(DateTime.fromMillisecondsSinceEpoch(
        (entry['eventAtMs']??entry['createdAtMs']) as int)),favorite:a?['favorite']==true),
      const SizedBox(height:24),if((entry['title'] as String).isNotEmpty)
        Semantics(header:true,child:Text(entry['title'] as String,style:theme.textTheme.headlineLarge)),
      const SizedBox(height:20),
      MetadataReadBody(body:entry['body'] as String,spans:_spans(state,entry['version'] as int)),
      const SizedBox(height:28),Divider(color:p.stroke),const SizedBox(height:12),
      Wrap(spacing:8,runSpacing:8,children:[
        if(a?['favorite']==true)const Chip(avatar:Icon(Icons.star_outline),label:Text('Favorite')),
        if(a?['mood']!=null)Chip(label:Text(a!['mood'] as String)),
        for(final tag in a?['tags'] as List? ?? const [])Chip(label:Text(tag as String)),
      ]),
      const SizedBox(height:28),Semantics(header:true,child:Text('Attachments',style:theme.textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
      const SizedBox(height:8),
      if(widget.writable)...[
        Text('Import JPEG, PNG or supported audio, up to ${widget.worker.mediaFixture?50:2} MiB each. Total journal backup capacity is limited.'),
        Wrap(spacing:8,children:[
          OutlinedButton.icon(onPressed:_enabled?()=>_attach(entry,true):null,icon:const Icon(Icons.photo_outlined),label:const Text('Add photo')),
          OutlinedButton.icon(onPressed:_enabled?()=>_attach(entry,false):null,icon:const Icon(Icons.audio_file_outlined),label:const Text('Add audio')),
        ]),
      ],
      if(_busy)const LinearProgressIndicator(),
      for(final row in state['attachments'] as List? ?? const [])ListTile(contentPadding:EdgeInsets.zero,
        leading:Icon((row['mime'] as String).startsWith('image/')?Icons.image_outlined:Icons.audio_file_outlined),
        title:Text(row['name'] as String),subtitle:Text(row['mime'] as String),
        trailing:widget.writable?IconButton(tooltip:'Remove attachment',icon:const Icon(Icons.delete_outline),
          onPressed:_enabled?()=>_removeMedia(entry,row as Map):null):const Icon(Icons.chevron_right),
        onTap:_enabled?()=>_media(row as Map):null),
    ]);
  }
}

/// Same rendering implementation as the editor, without an editable field.
class MetadataReadBody extends StatelessWidget{
  const MetadataReadBody({super.key,required this.body,required this.spans});
  final String body;
  final List<Map<String,dynamic>> spans;
  @override Widget build(BuildContext context){
    final controller=RichBodyController(body,spans);
    try{return SelectableText.rich(controller.buildTextSpan(context:context,
      style:JournalTheme.reading(context),withComposing:false));}
    finally{controller.dispose();}
  }
}
