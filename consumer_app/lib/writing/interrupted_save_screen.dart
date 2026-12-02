import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import '../design/journal_editorial.dart';

/// Explicit recovery of one already encrypted pending save. No automatic
/// overwrites, discard action, or claim that unsent typing was retained.
class InterruptedSaveScreen extends StatefulWidget{
  const InterruptedSaveScreen({super.key,required this.worker,required this.onRecovered});
  final MetadataStorageWorker worker;
  final VoidCallback onRecovered;
  @override State<InterruptedSaveScreen> createState()=>_InterruptedSaveScreenState();
}
class _InterruptedSaveScreenState extends State<InterruptedSaveScreen>{
  Map<String,Object?>? _pending;
  bool _busy=true;
  String? _notice;
  @override void initState(){super.initState();unawaited(_read());}
  Future<void> _read()async{
    try{
      final pending=await widget.worker.pendingEditorSave();
      if(mounted)setState(()=>_pending=pending);
    }catch(_){if(mounted)setState(()=>_notice='The encrypted recovery record could not be confirmed. It has not been removed.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _recover()async{
    if(_busy||_pending==null||widget.worker.requiresReopen)return;
    setState((){_busy=true;_notice=null;});
    try{
      if(await widget.worker.recoverEditorSave()){
        if(mounted)widget.onRecovered();
      }else if(mounted)setState(()=>_notice='A competing page version exists. Both the saved page and encrypted recovery record are preserved.');
    }catch(_){if(mounted)setState(()=>_notice='Save not confirmed. Reopen the journal to check the same recovery record.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Writing recovery')),
    body:JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const EditorialHeading(kicker:'YOUR WRITING',title:'An interrupted save.',
        description:'Check the last encrypted save attempt before continuing. No existing page will be overwritten if its version has changed.'),
      const SizedBox(height:20),
      if(_busy)const LinearProgressIndicator(),
      if(_pending!=null)BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text((_pending!['title'] as String).isEmpty?'Untitled page':_pending!['title'] as String,
          style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:12),
        Text(_pending!['body'] as String,maxLines:12,overflow:TextOverflow.ellipsis),
      ])),
      if(_notice!=null)Padding(padding:const EdgeInsets.symmetric(vertical:16),child:Text(_notice!)),
      if(_pending!=null)JournalAction(label:'Verify and recover save',onPressed:_busy||widget.worker.requiresReopen?null:_recover),
      const SizedBox(height:12),
      const Text('Only a save that reached its encrypted checkpoint can be recovered here. Recent typing may not have been captured.'),
    ])));
}
