import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_theme.dart';
import '../design/journal_components.dart';
import '../design/journal_page_detail.dart';
import 'rich_body_controller.dart';
import 'text_structure.dart';
import 'metadata_conflict_review.dart';

/// Real session-backed route; only the future schema-3 shell should open it.
/// No mock data, no parallel plaintext draft store.
class MetadataEditorRoute extends StatefulWidget {
  const MetadataEditorRoute({super.key,required this.worker,required this.journalId,required this.journalName,this.entryId});
  final MetadataStorageWorker worker;
  final String journalId,journalName;
  final String? entryId;
  @override State<MetadataEditorRoute> createState()=>_MetadataEditorRouteState();
}
class _MetadataEditorRouteState extends State<MetadataEditorRoute>{
  MetadataEditorSession? _session;
  ValueNotifier<SaveIndicator>? _status;
  bool _loading=true;
  @override void initState(){super.initState();unawaited(_open());}
  Future<void> _open() async{
    try{
      final s=await MetadataEditorSession.open(worker:widget.worker,journalId:widget.journalId,
        existingEntryId:widget.entryId,onIndicator:(value){if(mounted)_status?.value=value;});
      if(!mounted){await s.closeSafely();return;}
      setState((){_session=s;_status=ValueNotifier(s.indicator);_loading=false;});
    }catch(_){if(mounted)setState(()=>_loading=false);}
  }
  @override void dispose(){_status?.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    if(_session!=null)return MetadataWritingStudio(session:_session!,status:_status!,journalName:widget.journalName);
    return Scaffold(appBar:AppBar(title:const Text('Writing Studio')),
      body:_loading?const Center(child:CircularProgressIndicator()):
      JournalPage(child:JournalMessage(icon:Icons.error_outline,title:'Page unavailable',
        description:'No saved entry has been replaced.',isError:true,actionLabel:'Try again',
        onAction:(){setState(()=>_loading=true);unawaited(_open());})));
  }
}

class MetadataWritingStudio extends StatefulWidget {
  const MetadataWritingStudio({super.key,required this.session,required this.status,required this.journalName});
  final MetadataEditorSession session;
  final ValueNotifier<SaveIndicator> status;
  final String journalName;
  @override State<MetadataWritingStudio> createState()=>_MetadataWritingStudioState();
}
class _MetadataWritingStudioState extends State<MetadataWritingStudio> with WidgetsBindingObserver{
  late final TextEditingController _title;
  late final RichBodyController _body;
  final _focus=FocusNode();
  String? _mood,_error;
  late List<String> _tags;
  late bool _favorite;
  int? _date;
  bool _saving=false,_leave=false,_quiet=false,_invalid=false,_restoring=false;
  bool _ime=false,_reviewing=false;
  final _undo=<MetadataDraft>[],_redo=<MetadataDraft>[];
  late MetadataDraft _last;
  MetadataEditorSession get _session=>widget.session;
  bool get _hasText=>_title.text.trim().isNotEmpty||_body.text.trim().isNotEmpty;
  bool get _editable=>!_saving&&!_leave&&!_reviewing&&!_session.copyAttempted;
  bool get _tools=>_editable&&!_ime&&!_invalid;
  static const _moods=['calm','happy','hopeful','sad','anxious','angry','tired','grateful','neutral'];
  @override void initState(){
    super.initState();
    _last=_session.draft;
    final f=_last.fields;
    _title=TextEditingController(text:f['title'] as String);
    _body=RichBodyController(f['body'] as String,[for(final s in f['spans'] as List)Map<String,dynamic>.from(s as Map)]);
    _mood=f['mood'] as String?;_tags=List<String>.from(f['tags'] as List);
    _favorite=f['favorite'] as bool;_date=f['eventAtMs'] as int?;
    _title.addListener(_changed);_body.addListener(_changed);
    widget.status.addListener(_statusChanged);
    WidgetsBinding.instance.addObserver(this);
  }
  void _statusChanged(){if(mounted)setState((){});}
  MetadataDraft _capture()=>MetadataDraft(title:_title.text,body:_body.text,eventAtMs:_date,
    mood:_mood,tags:_tags,favorite:_favorite,spans:_body.spans);
  void _changed(){
    if(_restoring||_leave||_reviewing||_session.copyAttempted)return;
    _body.reconcile();
    bool composing(TextEditingController c)=>c.value.composing.isValid&&!c.value.composing.isCollapsed;
    _ime=composing(_title)||composing(_body);
    final next=_capture();
    _invalid=_title.text.runes.length>100000||_body.text.runes.length>100000||_body.spans.length>2048||
      (!_hasText&&(_session.indicator.databaseVersion>0||_mood!=null||_tags.isNotEmpty||_favorite||_date!=null));
    if((_ime||_invalid)&&!_session.isComposing)_session.startComposition();
    if(!_invalid){
      if(!_ime&&next.content!=_last.content){
        _undo.add(_last);if(_undo.length>50)_undo.removeAt(0);
        _redo.clear();_last=next;
      }
      try{_session.update(next);}catch(_){_invalid=true;}
    }
    if(_invalid&&!_session.isComposing)_session.startComposition();
    if(!_ime&&!_invalid&&_session.isComposing)_session.endComposition();
    if(mounted)setState((){});
  }
  void _history(bool redo){
    final from=redo?_redo:_undo,to=redo?_undo:_redo;
    if(!_tools||from.isEmpty)return;
    final target=from.removeLast();
    if(target.content.isBlank&&_session.indicator.databaseVersion>0){
      from.add(target);
      setState(()=>_error='Use Trash to remove a saved page.');return;
    }
    to.add(_capture());_restoring=true;
    try{
      final f=target.fields;
      _title.text=f['title'] as String;
      final body=f['body'] as String;
      _body.restore(body,[for(final s in f['spans'] as List)Map<String,dynamic>.from(s as Map)],
        TextSelection.collapsed(offset:body.length));
      _mood=f['mood'] as String?;_tags=List<String>.from(f['tags'] as List);
      _favorite=f['favorite'] as bool;_date=f['eventAtMs'] as int?;
      _last=target;_session.update(target);
    }finally{_restoring=false;}
    setState(()=>_error=null);
  }
  void _format(String mark){
    if(!_tools)return;
    if(!_body.toggle(mark))setState(()=>_error='Select complete text to apply formatting.');
    else setState(()=>_error=null);
  }
  void _list(TextStructure kind){
    if(!_tools)return;
    final next=structureLines(_body.value,kind);
    if(next!=null)_body.value=next;
  }
  Future<void> _addTag() async{
    if(!_tools||!_hasText||_tags.length>=20)return;
    var input='';
    final chosen=await showDialog<String>(context:context,builder:(ctx)=>AlertDialog(
      title:const Text('Add a tag'),
      content:TextField(autofocus:true,maxLength:48,onChanged:(v)=>input=v,
        decoration:const InputDecoration(hintText:'e.g. Filmmaking')),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),
        FilledButton(onPressed:()=>Navigator.pop(ctx,input.trim()),child:const Text('Add'))]));
    if(!mounted||chosen==null||chosen.isEmpty||!_tools)return;
    if(chosen.runes.length>48||chosen.runes.any((r)=>r<32||r==127)||_tags.any((t)=>t.toLowerCase()==chosen.toLowerCase())){
      setState(()=>_error='Choose a unique tag without control characters.');return;
    }
    _tags=[..._tags,chosen];_changed();
  }
  Future<void> _pickDate() async{
    if(!_tools||!_hasText)return;
    final now=DateTime.now(),current=_date==null?DateTime.now():DateTime.fromMillisecondsSinceEpoch(_date!);
    final selected=await showDatePicker(context:context,initialDate:current,
      firstDate:DateTime(current.year<1900?current.year:1900),
      lastDate:DateTime(current.year>now.year+10?current.year:now.year+10,12,31));
    if(!mounted||selected==null||!_tools)return;
    _date=DateTime(selected.year,selected.month,selected.day).millisecondsSinceEpoch;_changed();
  }
  Future<void> _reviewConflict() async{
    if(_saving||_reviewing||_leave||_ime||_invalid||!_session.hasConflict||
       _session.requiresReconciliation||_capture().content!=_session.draft.content)return;
    setState(()=>_reviewing=true);
    try{
      FocusScope.of(context).unfocus();
      final result=await Navigator.push<bool>(context,MaterialPageRoute(
        builder:(_)=>MetadataConflictReviewScreen(session:_session)));
      if(!mounted)return;
      if(result==true){
        setState(()=>_leave=true);
        WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)Navigator.pop(context,true);});
      }
    }finally{if(mounted&&!_leave)setState(()=>_reviewing=false);}
  }
  Future<void> _save({bool close=false}) async{
    if(!_editable)return;
    if(_ime||_invalid){setState(()=>_error='Finish typing, keep some text in the page, and stay within the writing limits.');return;}
    setState((){_saving=true;_error=null;});
    try{
      if(close){
        final ok=await _session.closeSafely();
        if(!mounted)return;
        if(ok){
          setState(()=>_leave=true);
          WidgetsBinding.instance.addPostFrameCallback((_){if(mounted)Navigator.pop(context,true);});
          return;
        }
      }else{await _session.flush();}
      if(mounted&&!_session.indicator.mayLeaveSafely)setState(()=>_error='Save not confirmed. Your draft remains open.');
    }catch(_){if(mounted)setState(()=>_error='Save not confirmed. Keep this page open.');}
    finally{if(mounted&&!_leave)setState(()=>_saving=false);}
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if((state==AppLifecycleState.paused||state==AppLifecycleState.inactive)&&!_invalid&&!_leave&&!_ime&&!_saving&&!_reviewing&&!_session.copyAttempted){
      unawaited(_session.flush().catchError((Object _){}));
    }
  }
  String _status(){
    if(_invalid)return 'Page is empty or exceeds a writing limit · not saved';
    if(_ime)return 'Typing…';
    if(_session.requiresReconciliation)return 'Save unconfirmed · recovery required';
    return _session.indicator.accessibleLabel;
  }
  Widget _toolbar()=>Semantics(container:true,label:'Writing tools',child:DecoratedBox(
    decoration:BoxDecoration(color:JournalPalette.of(context).subtle,borderRadius:BorderRadius.circular(12)),
    child:Padding(padding:const EdgeInsets.symmetric(horizontal:4,vertical:2),child:Wrap(spacing:0,runSpacing:0,children:[
    IconButton(tooltip:'Undo page edit',onPressed:_tools&&_undo.isNotEmpty?()=>_history(false):null,icon:const Icon(Icons.undo)),
    IconButton(tooltip:'Redo page edit',onPressed:_tools&&_redo.isNotEmpty?()=>_history(true):null,icon:const Icon(Icons.redo)),
    for(final item in [('bold',Icons.format_bold),('italic',Icons.format_italic),('heading',Icons.title),('quote',Icons.format_quote)])
      IconButton(tooltip:switch(item.$1){'bold'=>'Bold selected text','italic'=>'Italic selected text','heading'=>'Heading for selected line',_=>'Quote selected line'},onPressed:_tools?()=>_format(item.$1):null,icon:Icon(item.$2)),
    IconButton(tooltip:'Bullet list',onPressed:_tools?()=>_list(TextStructure.bullet):null,icon:const Icon(Icons.format_list_bulleted)),
    IconButton(tooltip:'Numbered list',onPressed:_tools?()=>_list(TextStructure.numbered):null,icon:const Icon(Icons.format_list_numbered)),
  ]))));
  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context),theme=Theme.of(context);
    final canAnnotate=_tools&&_hasText;
    final decoration=InputDecoration(filled:false,border:InputBorder.none,enabledBorder:InputBorder.none,
      focusedBorder:UnderlineInputBorder(borderSide:BorderSide(color:p.action,width:2)),contentPadding:EdgeInsets.zero);
    return PopScope(canPop:_leave,onPopInvokedWithResult:(didPop,_){if(!didPop)unawaited(_save(close:true));},
      child:Scaffold(backgroundColor:p.paper,
        appBar:AppBar(backgroundColor:p.paper,leading:IconButton(tooltip:'Close and save',icon:const Icon(Icons.close),
          onPressed:_editable?()=>unawaited(_save(close:true)):null),
          title:Text(widget.journalName,overflow:TextOverflow.ellipsis,
            style:theme.textTheme.titleLarge?.copyWith(fontFamily:'serif')),actions:[
            IconButton(tooltip:_quiet?'Show tools':'Focus mode',onPressed:_editable?()=>setState(()=>_quiet=!_quiet):null,
              icon:Icon(_quiet?Icons.fullscreen_exit:Icons.fullscreen)),
            TextButton(onPressed:_editable?()=>unawaited(_save()):null,child:const Text('Save')),
          ]),
        body:SafeArea(top:false,child:Column(children:[
          Expanded(child:SingleChildScrollView(padding:const EdgeInsets.fromLTRB(24,12,24,32),
            child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:JournalTheme.pageWidth),
              child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                PageImprint(label:_date==null?'YOUR PAGE':MaterialLocalizations.of(context).formatFullDate(
                  DateTime.fromMillisecondsSinceEpoch(_date!)),favorite:_favorite),
                const SizedBox(height:12),
                PageSaveSeal(indicator:_session.indicator,label:_status(),
                  blocked:_invalid||_session.requiresReconciliation||_session.hasConflict,composing:_ime),
          if(_session.hasConflict&&!_session.requiresReconciliation)
            Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:JournalAction(label:'Review conflicting changes',
              onPressed:_saving||_reviewing||_ime||_invalid?null:_reviewConflict)),
          if(_session.copyAttempted&&_session.requiresReconciliation)
            const Padding(padding:EdgeInsets.symmetric(horizontal:20),child:Text('Copy not confirmed. Keep this draft open; automatic retry is disabled.')),
          if(_error!=null)Padding(padding:const EdgeInsets.symmetric(horizontal:20),child:Text(_error!,style:TextStyle(color:p.error))),
                const SizedBox(height:22),
                TextField(key:const ValueKey('metadata-title'),controller:_title,readOnly:!_editable,
                  style:theme.textTheme.headlineLarge,textInputAction:TextInputAction.next,onSubmitted:(_)=>_focus.requestFocus(),
                  decoration:decoration.copyWith(hintText:'Title (optional)',labelText:'Page title (optional)',floatingLabelBehavior:FloatingLabelBehavior.always)),
                if(!_quiet)...[const SizedBox(height:16),_toolbar(),const SizedBox(height:20)]
                else const SizedBox(height:20),
                TextField(key:const ValueKey('metadata-body'),controller:_body,focusNode:_focus,
                  readOnly:!_editable,autofocus:!_hasText,maxLines:null,minLines:8,
                  keyboardType:TextInputType.multiline,style:JournalTheme.reading(context),
                  decoration:decoration.copyWith(hintText:'What is on your mind?',labelText:'Journal entry',floatingLabelBehavior:FloatingLabelBehavior.always)),
                const SizedBox(height:12),
                Align(alignment:Alignment.centerRight,child:Text('Words: '+_body.text.trim().split(RegExp(r'\s+')).where((w)=>w.isNotEmpty).length.toString(),
                  style:theme.textTheme.bodySmall?.copyWith(color:p.secondary))),
                if(!_quiet)...[
                  const SizedBox(height:32),const Divider(),const SizedBox(height:16),
                  const PageImprint(label:'MARGINAL NOTES'),const SizedBox(height:16),
                  Semantics(header:true,child:Text('How did you feel?',style:theme.textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
                  const SizedBox(height:8),
                  Wrap(spacing:8,runSpacing:6,children:[
                    for(final mood in _moods)ChoiceChip(label:Text(mood),selected:_mood==mood,
                      onSelected:canAnnotate?(selected){_mood=selected?mood:null;_changed();}:null),
                  ]),
                  const SizedBox(height:20),Semantics(header:true,child:Text('Tags',style:theme.textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
                  Wrap(spacing:8,runSpacing:6,children:[
                    for(final tag in _tags)InputChip(label:Text(tag),onDeleted:canAnnotate?(){_tags=_tags.where((t)=>t!=tag).toList();_changed();}:null),
                    ActionChip(label:const Text('Add tag'),avatar:const Icon(Icons.add),onPressed:canAnnotate&&_tags.length<20?_addTag:null),
                  ]),
                  const SizedBox(height:16),
                  SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Favorite'),value:_favorite,
                    onChanged:canAnnotate?(v){_favorite=v;_changed();}:null),
                  ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.event_outlined),
                    title:const Text('Memory date'),subtitle:Text(_date==null?'Use writing date':
                      MaterialLocalizations.of(context).formatFullDate(DateTime.fromMillisecondsSinceEpoch(_date!))),
                    onTap:canAnnotate?_pickDate:null,
                    trailing:_date==null?null:IconButton(tooltip:'Clear memory date',onPressed:canAnnotate?(){_date=null;_changed();}:null,icon:const Icon(Icons.close))),
                ],
              ]))))),
        ]))));
  }
  @override void dispose(){
    WidgetsBinding.instance.removeObserver(this);widget.status.removeListener(_statusChanged);
    _title.removeListener(_changed);_body.removeListener(_changed);_title.dispose();_body.dispose();_focus.dispose();super.dispose();
  }
}
