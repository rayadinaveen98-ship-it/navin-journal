import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import '../design/journal_navigation.dart';
import '../design/journal_theme.dart';
import '../design/journal_editorial.dart';
import '../design/journal_index.dart';
import '../design/folded_page.dart';
import '../discovery/metadata_discovery_screen.dart';
import '../library/metadata_journal_library.dart';
import '../library/metadata_library_model.dart';
import '../library/metadata_page_reader.dart';
import '../settings/local_preferences.dart';
import '../settings/metadata_profile_screen.dart';
import '../writing/metadata_writing_studio.dart';
import '../writing/interrupted_save_screen.dart';
import 'metadata_today_model.dart';

/// Only one destination is mounted at once. Never retain hidden search
/// screens that can issue calls while an editor owns the worker.
/// Navigation is held during an active worker call; retry after it settles.
class MetadataConsumerHome extends StatefulWidget {
  const MetadataConsumerHome({super.key,required this.worker,required this.preferences,
    this.openBackup,this.openPrivacy,this.openAccount});
  final MetadataStorageWorker worker;
  final PreferencesController preferences;
  final Future<void> Function(BuildContext)? openBackup;
  final Future<void> Function(BuildContext)? openPrivacy,openAccount;
  @override State<MetadataConsumerHome> createState()=>_MetadataConsumerHomeState();
}
class _MetadataConsumerHomeState extends State<MetadataConsumerHome>{
  JournalDestination _destination=JournalDestination.today;
  bool _profile=false,_switching=false;
  String? _notice;
  Future<void> _select(JournalDestination next,{bool profile=false}) async{
    if(_switching||(!profile&&!_profile&&next==_destination)||profile&&_profile)return;
    if(widget.worker.busy){
      setState(()=>_notice='The journal is finishing a storage operation. Try again when it completes.');
      return;
    }
    // Remove current destination first (cancels pending search debounce).
    // A fresh child is mounted only after disposal; no hidden query owner.
    setState((){_switching=true;_notice=null;});
    await WidgetsBinding.instance.endOfFrame;
    if(!mounted)return;
    setState((){_destination=next;_profile=profile;_switching=false;});
  }
  Widget _body(){
    if(_switching)return const Center(child:CircularProgressIndicator());
    if(_profile)return MetadataProfileScreen(worker:widget.worker,preferences:widget.preferences,
      embedded:true,openBackup:widget.openBackup,openAccount:widget.openAccount);
    return switch(_destination){
      JournalDestination.today=>MetadataTodayScreen(worker:widget.worker,
        onJournals:()=>unawaited(_select(JournalDestination.journals))),
      JournalDestination.journals=>MetadataJournalLibrary(worker:widget.worker,embedded:true),
      JournalDestination.memories=>MetadataDiscoveryScreen(key:const ValueKey('memories'),worker:widget.worker,discover:false),
      JournalDestination.discover=>MetadataDiscoveryScreen(key:const ValueKey('discover'),worker:widget.worker,discover:true),
    };
  }
  @override Widget build(BuildContext context){
    if(widget.worker.recoveryPending)return InterruptedSaveScreen(worker:widget.worker,onRecovered:(){if(mounted)setState((){});});
    final p=JournalPalette.of(context);
    return Scaffold(appBar:AppBar(title:Row(children:[
      if(!_profile)...[const FoldedPage(size:28,decorative:true),const SizedBox(width:10)],
      Expanded(child:Text(_profile?'Your space':'Navin Journal',overflow:TextOverflow.ellipsis,
        style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
    ]),actions:[
      if(widget.openPrivacy!=null)IconButton(tooltip:'Privacy and local data',icon:const Icon(Icons.shield_outlined),
        onPressed:_switching||widget.worker.busy?null:()=>widget.openPrivacy!(context)),
      if(_profile)IconButton(tooltip:'Back to journal',onPressed:_switching?null:()=>unawaited(_select(_destination)),icon:const Icon(Icons.close))
      else IconButton(tooltip:'Profile and settings',onPressed:_switching?null:()=>unawaited(_select(_destination,profile:true)),
        icon:CircleAvatar(radius:18,backgroundColor:p.subtle,foregroundColor:p.action,child:const Icon(Icons.person_outline,size:21))),
    ]),body:JournalNavigation(selected:_destination,hideNavigation:_profile,
      onSelected:(next)=>unawaited(_select(next)),child:Column(children:[
        if(widget.worker.requiresReopen)const Padding(padding:EdgeInsets.all(12),
          child:Text('A storage operation is unconfirmed. Reopen the journal before making more changes.')),
        if(_notice!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:16),child:Row(children:[
          Expanded(child:Text(_notice!,style:TextStyle(color:p.secondary))),
          IconButton(tooltip:'Dismiss message',onPressed:()=>setState(()=>_notice=null),icon:const Icon(Icons.close)),
        ])),
        Expanded(child:_body()),
      ])));
  }
}

class MetadataTodayScreen extends StatefulWidget{
  const MetadataTodayScreen({super.key,required this.worker,required this.onJournals});
  final MetadataStorageWorker worker;
  final VoidCallback onJournals;
  @override State<MetadataTodayScreen> createState()=>_MetadataTodayScreenState();
}
class _MetadataTodayScreenState extends State<MetadataTodayScreen>{
  late Future<MetadataTodayModel> _data;
  bool _opening=false;
  @override void initState(){super.initState();_data=_load();}
  Future<MetadataTodayModel> _load() async=>MetadataTodayModel(MetadataLibraryModel(await widget.worker.catalog()));
  void _reload(){if(mounted&&!widget.worker.requiresReopen)setState(()=>_data=_load());}
  bool get _enabled=>!_opening&&!widget.worker.busy&&!widget.worker.requiresReopen;
  Future<void> _write(MetadataTodayModel model) async{
    if(!_enabled)return;
    if(model.writable.isEmpty){widget.onJournals();return;}
    setState(()=>_opening=true);
    try{
      Map<String,dynamic>? journal=model.preferred;
      if(journal==null){
        final id=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
          title:const Text('Write in a journal'),children:[
            for(final j in model.writable)SimpleDialogOption(
              onPressed:()=>Navigator.pop(ctx,j['id'] as String),child:Text(j['name'] as String)),
          ]));
        if(id==null||!mounted)return;
        journal=model.library.journal(id);
      }
      if(!mounted)return;
      final selected=journal;
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataEditorRoute(
        worker:widget.worker,journalId:selected['id'] as String,journalName:selected['name'] as String)));
    }finally{if(mounted){setState(()=>_opening=false);_reload();}}
  }
  Future<void> _read(MetadataTodayModel model,Map<String,dynamic> entry) async{
    if(!_enabled)return;
    setState(()=>_opening=true);
    final j=model.library.journal(entry['journalId'] as String);
    try{
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataPageReader(
        worker:widget.worker,entryId:entry['id'] as String,journalId:j['id'] as String,
        journalName:j['name'] as String,writable:MetadataLibraryModel.writable(j))));
    }finally{if(mounted){setState(()=>_opening=false);_reload();}}
  }
  @override Widget build(BuildContext context)=>FutureBuilder<MetadataTodayModel>(future:_data,builder:(context,s){
    if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
    if(s.hasError||!s.hasData)return JournalPage(child:JournalMessage(icon:Icons.error_outline,
      title:'Could not open Today',description:'Your saved journal has not been replaced.',isError:true,
      actionLabel:'Reload',onAction:_enabled?_reload:null));
    final model=s.data!,now=DateTime.now(),theme=Theme.of(context);
    final greeting=MetadataTodayModel.greeting(now);
    return JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      EditorialHeading(kicker:MaterialLocalizations.of(context).formatFullDate(now),
        title:model.displayName.isEmpty?greeting:greeting+', '+model.displayName,
        description:'A little room for your thoughts.'),
      const SizedBox(height:24),
      WritingDeskPage(journalName:model.preferred?['name'] as String?,
        writtenToday:model.writtenOn(now),onWrite:_enabled?()=>_write(model):null),
      const SizedBox(height:28),
      Row(children:[
        Expanded(child:Semantics(header:true,child:Text('Recent entries',style:theme.textTheme.titleLarge?.copyWith(fontFamily:'serif')))),
        TextButton(onPressed:_enabled?widget.onJournals:null,child:const Text('Journals')),
      ]),
      const SizedBox(height:8),
      if(model.recent.isEmpty)const JournalMessage(icon:Icons.book_outlined,title:'A new page awaits',
        description:'Your saved entries will appear here.'),
      for(final entry in model.recent)Padding(padding:const EdgeInsets.only(bottom:8),child:JournalIndexRow(
        title:MetadataLibraryModel.title(entry),
        date:DateTime.fromMillisecondsSinceEpoch(entry['createdAtMs'] as int),
        journalName:model.library.journal(entry['journalId'] as String)['name'] as String,
        favorite:model.library.annotation(entry)?['favorite']==true,
        onOpen:_enabled?()=>_read(model,entry):null)),
    ]));
  });
}
