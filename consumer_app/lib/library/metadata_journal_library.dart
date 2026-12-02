import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../writing/metadata_writing_studio.dart';
import 'journal_library.dart' show askJournalName,confirmJournalAction;
import 'metadata_library_model.dart';
import 'metadata_page_reader.dart';
import '../settings/deletion_confirmation.dart';

/// The four approved cover options share the same editorial geometry.
/// No custom photos or remote images in this slice.
const journalCoverColors={'sage':Color(0xFF475A43),'clay':Color(0xFFA45E42),
  'linen':Color(0xFFEFE8DE),'slate':Color(0xFF46515C)};
String _coverName(String value)=>value[0].toUpperCase()+value.substring(1);

class JournalCoverTile extends StatelessWidget{
  const JournalCoverTile({super.key,required this.cover,required this.name});
  final String cover,name;
  @override Widget build(BuildContext context){
    final bg=journalCoverColors[cover]??journalCoverColors['sage']!;
    final ink=cover=='linen'?const Color(0xFF282923):const Color(0xFFFFFCF7);
    return Container(width:76,height:96,decoration:BoxDecoration(color:bg,
      borderRadius:BorderRadius.circular(8),border:Border.all(color:JournalPalette.of(context).stroke)),
      child:Row(children:[
        Container(width:7,decoration:BoxDecoration(color:ink.withValues(alpha:.12),
          borderRadius:const BorderRadius.horizontal(left:Radius.circular(7)))),
        Expanded(child:Padding(padding:const EdgeInsets.all(8),child:Column(
          crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[
            Icon(Icons.bookmark_outline,color:ink,size:18),const SizedBox(height:5),
            Text(name,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontFamily:'serif',fontSize:12)),
          ]))),
      ]));
  }
}
Future<String?> chooseJournalCover(BuildContext context,String current)=>showDialog<String>(
  context:context,builder:(ctx)=>AlertDialog(title:const Text('Journal cover'),
    content:SingleChildScrollView(child:Wrap(spacing:16,runSpacing:16,children:[
      for(final cover in journalCoverColors.keys)
        InkWell(onTap:()=>Navigator.pop(ctx,cover),child:Column(mainAxisSize:MainAxisSize.min,children:[
          JournalCoverTile(cover:cover,name:'Journal'),
          Row(mainAxisSize:MainAxisSize.min,children:[Text(_coverName(cover)),
            if(cover==current)const Icon(Icons.check,size:18)]),
        ])),
    ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel'))]));

/// Standalone route/shell destination. Main entrypoint activation remains
/// separate. All mutations use authoritative versions/state and re-read.
class MetadataJournalLibrary extends StatefulWidget{
  const MetadataJournalLibrary({super.key,required this.worker,this.embedded=false});
  final MetadataStorageWorker worker;
  final bool embedded;
  @override State<MetadataJournalLibrary> createState()=>_MetadataJournalLibraryState();
}
class _MetadataJournalLibraryState extends State<MetadataJournalLibrary>{
  late Future<MetadataLibraryModel> _data;
  bool _busy=false,_trash=false;
  String? _notice;
  @override void initState(){super.initState();_data=_load();}
  Future<MetadataLibraryModel> _load() async=>MetadataLibraryModel(await widget.worker.catalog());
  bool get _enabled=>!_busy&&!widget.worker.busy&&!widget.worker.requiresReopen;
  void _reload(){if(mounted)setState(()=>_data=_load());}
  Future<void> _run(Future<void> Function() action) async{
    if(!_enabled)return;
    setState((){_busy=true;_notice=null;});
    try{await action();}
    on MetadataWorkerConflict{if(mounted)setState(()=>_notice='The library changed or the record has linked history that must be preserved. Nothing was silently removed.');}
    catch(_){if(mounted)setState(()=>_notice=widget.worker.requiresReopen?
      'Change not confirmed. Reopen the vault before trying again.':'Change could not be confirmed.');}
    finally{if(mounted){setState(()=>_busy=false);if(!widget.worker.requiresReopen)_reload();}}
  }
  Future<void> _create() async{
    if(!_enabled)return;
    final name=await askJournalName(context);
    if(name==null||!mounted)return;
    final cover=await chooseJournalCover(context,'sage');
    if(cover==null||!mounted)return;
    final id=MetadataEditorSession.newEntryId();
    await _run(()=>widget.worker.createJournal({'journalId':id,'name':name,'cover':cover}));
  }
  Future<void> _default(MetadataLibraryModel m,Map<String,dynamic> j) async{
    await _run(()=>widget.worker.updateProfile(expectedName:m.profile['displayName'] as String,
      expectedDefault:m.profile['defaultJournalId'] as String?,name:m.profile['displayName'] as String,
      defaultJournalId:j['id'] as String));
  }
  Future<void> _change(MetadataLibraryModel m,Map<String,dynamic> j,String op) async{
    if(!_enabled)return;
    final id=j['id'] as String;
    if(op=='purge'){
      final rows=m.entries.where((e)=>e['journalId']==id).toList();
      final ok=await confirmPermanentDeletion(context,subject:'this journal',
        detail:'All '+rows.length.toString()+' pages, their versions, formatting and attachments will be removed. Journals linked to another page’s history or conflict receipt cannot be deleted yet.');
      if(!ok||!mounted||!_enabled)return;
      await _run(() async{
        await widget.worker.purgeJournal(id,j['deletedAtMs'] as int,
          {for(final e in rows)e['id'] as String:e['version'] as int});
        final verified=await _load();
        if(verified.journals.any((j)=>j['id']==id))throw StateError('Deletion not confirmed');
      });return;
    }
    if(op=='up'||op=='down'){
      final next=m.moveVisible(id,op=='up'?-1:1);
      if(next!=null)await _run(()=>widget.worker.reorder(expectedOrder:m.order,newOrder:next));
      return;
    }
    if(op=='default'){await _default(m,j);return;}
    if(op=='cover'){
      final old=m.appearance(id)['cover'] as String;
      final selected=await chooseJournalCover(context,old);
      if(selected!=null&&selected!=old&&mounted)await _run(()=>widget.worker.updateCover(journalId:id,expectedCover:old,cover:selected));
      return;
    }
    String? name;
    if(op=='rename'){
      name=await askJournalName(context,initial:j['name'] as String);
      if(name==null||!mounted)return;
    }else{
      final ok=await confirmJournalAction(context,
        op=='trash'?'Move journal to Trash?':op=='archive'?'Archive journal?':op=='restore'?'Restore journal?':'Unarchive journal?',
        'Your entries and cover remain saved. Archiving or trashing clears its default selection.');
      if(!ok||!mounted)return;
    }
    await _run(()=>widget.worker.changeJournal({'journalId':id,'expectedName':j['name'],
      'expectedArchived':j['archived'],'expectedDeletedAtMs':j['deletedAtMs'],
      'operation':op,'name':name}));
  }
  Future<void> _open(Map<String,dynamic> j) async{
    if(!_enabled||j['deletedAtMs']!=null)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataJournalDetail(worker:widget.worker,journalId:j['id'] as String)));
    if(mounted)_reload();
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:widget.embedded?null:AppBar(title:const Text('Journals')),
    body:FutureBuilder<MetadataLibraryModel>(future:_data,builder:(context,s){
      if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      if(!s.hasData||s.hasError)return JournalPage(child:JournalMessage(icon:Icons.error_outline,
        title:'Library unavailable',description:widget.worker.requiresReopen?'Reopen the vault before continuing.':'No data was reset.',
        isError:true,actionLabel:'Reload',onAction:_enabled?_reload:null));
      final m=s.data!,rows=m.shelf(trash:_trash);
      return JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Text('Your journals',style:Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height:8),const Text('A place for every part of your story.'),
        const SizedBox(height:20),JournalAction(label:'Create a journal',onPressed:_enabled?_create:null),
        Wrap(spacing:8,children:[
          ChoiceChip(label:const Text('Library'),selected:!_trash,onSelected:_enabled?(_)=>setState(()=>_trash=false):null),
          ChoiceChip(label:const Text('Trash'),selected:_trash,onSelected:_enabled?(_)=>setState(()=>_trash=true):null),
        ]),
        if(_notice!=null)Text(_notice!,style:TextStyle(color:JournalPalette.of(context).error)),
        if(rows.isEmpty)JournalMessage(icon:Icons.menu_book_outlined,title:_trash?'Nothing in Trash':'No journals',description:'Your journals appear here.'),
        for(final j in rows)Padding(padding:const EdgeInsets.only(top:12),child:JournalSurface(padding:const EdgeInsets.all(12),child:
          Row(children:[
            JournalCoverTile(cover:m.appearance(j['id'] as String)['cover'] as String,name:j['name'] as String),
            const SizedBox(width:12),Expanded(child:InkWell(onTap:_enabled&&!_trash?()=>_open(j):null,
              child:Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text(j['name'] as String,style:Theme.of(context).textTheme.titleLarge),
                Text(m.pages(j['id'] as String,trash:false).length.toString()+' entries'),
                if(j['archived']==true)const Text('Archived'),
                if(m.profile['defaultJournalId']==j['id'])const Text('Default journal'),
              ])))),
            PopupMenuButton<String>(enabled:_enabled,tooltip:'Journal options',onSelected:(op)=>_change(m,j,op),itemBuilder:(_)=>[
              if(_trash)...[const PopupMenuItem(value:'restore',child:Text('Restore journal')),
                const PopupMenuItem(value:'purge',child:Text('Delete permanently'))]
              else ...[
                const PopupMenuItem(value:'rename',child:Text('Rename')),
                if(MetadataLibraryModel.writable(j))...[
                  const PopupMenuItem(value:'cover',child:Text('Change cover')),
                  if(m.profile['defaultJournalId']!=j['id'])const PopupMenuItem(value:'default',child:Text('Set as default')),
                ],
                if(m.moveVisible(j['id'] as String,-1)!=null)const PopupMenuItem(value:'up',child:Text('Move up')),
                if(m.moveVisible(j['id'] as String,1)!=null)const PopupMenuItem(value:'down',child:Text('Move down')),
                PopupMenuItem(value:j['archived']==true?'unarchive':'archive',child:Text(j['archived']==true?'Unarchive':'Archive')),
                const PopupMenuItem(value:'trash',child:Text('Move to Trash')),
              ],
            ]),
          ]))),
      ]));
    }));
}

class MetadataJournalDetail extends StatefulWidget{
  const MetadataJournalDetail({super.key,required this.worker,required this.journalId});
  final MetadataStorageWorker worker;
  final String journalId;
  @override State<MetadataJournalDetail> createState()=>_MetadataJournalDetailState();
}
class _MetadataJournalDetailState extends State<MetadataJournalDetail>{
  late Future<MetadataLibraryModel> _data;
  bool _busy=false,_trash=false;
  String? _notice;
  bool get _enabled=>!_busy&&!widget.worker.busy&&!widget.worker.requiresReopen;
  Future<MetadataLibraryModel> _load() async=>MetadataLibraryModel(await widget.worker.catalog());
  @override void initState(){super.initState();_data=_load();}
  void _reload(){if(mounted)setState(()=>_data=_load());}
  Future<void> _write(Map<String,dynamic> j) async{
    if(!_enabled)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataEditorRoute(worker:widget.worker,
      journalId:widget.journalId,journalName:j['name'] as String)));
    if(mounted)_reload();
  }
  Future<void> _read(Map<String,dynamic> j,Map<String,dynamic> e) async{
    if(!_enabled)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataPageReader(worker:widget.worker,
      entryId:e['id'] as String,journalId:widget.journalId,journalName:j['name'] as String,
      writable:MetadataLibraryModel.writable(j))));
    if(mounted)_reload();
  }
  Future<void> _change(MetadataLibraryModel m,Map<String,dynamic> e,String op) async{
    if(!_enabled)return;
    String? target;
    if(op=='purge'){
      final ok=await confirmPermanentDeletion(context,subject:'this page',
        detail:'Its written content, versions, formatting and attachments will be removed. Pages linked to conflict receipts cannot be permanently deleted yet.');
      if(!ok||!mounted||!_enabled)return;
      setState((){_busy=true;_notice=null;});
      try{
        await widget.worker.purgePage(e['id'] as String,e['version'] as int,e['deletedAtMs'] as int);
        final confirmed=await _load();
        if(confirmed.entries.any((row)=>row['id']==e['id']))throw StateError('Deletion not confirmed');
      }on MetadataWorkerConflict{
        if(mounted)setState(()=>_notice='Page changed or has a conflict receipt. Deletion refused.');
      }catch(_){
        if(mounted)setState(()=>_notice='Deletion not confirmed. Review the saved state before trying again.');
      }finally{if(mounted){setState(()=>_busy=false);if(!widget.worker.requiresReopen)_reload();}}
      return;
    }
    if(op=='move'||op=='restore'){
      final choices=m.journals.where(MetadataLibraryModel.writable)
        .where((j)=>op=='restore'||j['id']!=widget.journalId).toList();
      if(choices.isEmpty)return;
      target=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
        title:Text(op=='move'?'Move to journal':'Restore to journal'),
        children:[for(final j in choices)SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,j['id'] as String),child:Text(j['name'] as String))]));
      if(target==null||!mounted)return;
    }else if(!await confirmJournalAction(context,'Move page to Trash?','You can restore this page later.')){return;}
    if(!mounted||!_enabled)return;
    setState((){_busy=true;_notice=null;});
    try{await widget.worker.changeEntry({'entryId':e['id'],'expectedVersion':e['version'],
      'operation':op,'destinationJournalId':target});}
    catch(_){if(mounted)setState(()=>_notice=widget.worker.requiresReopen?'Change unconfirmed. Reopen the vault.':'Change not confirmed. Review the latest state.');}
    finally{if(mounted){setState(()=>_busy=false);if(!widget.worker.requiresReopen)_reload();}}
  }
  @override Widget build(BuildContext context)=>FutureBuilder<MetadataLibraryModel>(future:_data,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return Scaffold(appBar:AppBar(),body:const Center(child:CircularProgressIndicator()));
    if(!s.hasData||s.hasError)return Scaffold(appBar:AppBar(),body:JournalPage(child:JournalMessage(icon:Icons.error_outline,
      title:'Journal unavailable',description:'No data was replaced.',isError:true,actionLabel:'Reload',onAction:_enabled?_reload:null)));
    final m=s.data!,j=m.journal(widget.journalId),writable=MetadataLibraryModel.writable(j);
    final rows=m.pages(widget.journalId,trash:_trash);
    return Scaffold(appBar:AppBar(title:Text(j['name'] as String)),body:JournalPage(child:Column(
      crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        Row(children:[JournalCoverTile(cover:m.appearance(widget.journalId)['cover'] as String,name:j['name'] as String),
          const SizedBox(width:16),Expanded(child:Text(j['name'] as String,style:Theme.of(context).textTheme.headlineLarge))]),
        const SizedBox(height:20),
        if(writable&&!_trash)JournalAction(label:'Write an entry',onPressed:_enabled?()=>_write(j):null),
        Wrap(spacing:8,children:[
          ChoiceChip(label:const Text('Pages'),selected:!_trash,onSelected:_enabled?(_)=>setState(()=>_trash=false):null),
          ChoiceChip(label:const Text('Trash'),selected:_trash,onSelected:_enabled?(_)=>setState(()=>_trash=true):null),
        ]),
        if(_notice!=null)Text(_notice!,style:TextStyle(color:JournalPalette.of(context).error)),
        if(rows.isEmpty)JournalMessage(icon:Icons.menu_book_outlined,title:_trash?'Nothing in Trash':'No pages yet',description:'Your saved pages appear here.'),
        for(final e in rows)Padding(padding:const EdgeInsets.only(top:12),child:JournalSurface(child:ListTile(
          contentPadding:EdgeInsets.zero,title:Text(MetadataLibraryModel.title(e)),
          subtitle:Text(MaterialLocalizations.of(context).formatMediumDate(DateTime.fromMillisecondsSinceEpoch(e['createdAtMs'] as int))),
          leading:m.annotation(e)?['favorite']==true?const Icon(Icons.star_outline):null,
          onTap:_enabled&&!_trash&&j['deletedAtMs']==null?()=>_read(j,e):null,
          trailing:(_trash||writable)?PopupMenuButton<String>(enabled:_enabled,tooltip:'Page options',
            onSelected:(op)=>_change(m,e,op),itemBuilder:(_)=>[
              if(_trash)...[const PopupMenuItem(value:'restore',child:Text('Restore page')),
                const PopupMenuItem(value:'purge',child:Text('Delete permanently'))]
              else ...[
                if(m.journals.any((x)=>MetadataLibraryModel.writable(x)&&x['id']!=widget.journalId))
                  const PopupMenuItem(value:'move',child:Text('Move to journal')),
                const PopupMenuItem(value:'trash',child:Text('Move to Trash')),
              ],
            ]):null,
        ))),
      ])));
  });
}
