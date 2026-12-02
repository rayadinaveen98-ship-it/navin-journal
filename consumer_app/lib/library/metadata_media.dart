import 'dart:typed_data';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import 'media_stream_port.dart';
import 'media_preview_fixture.dart';

class MetadataMediaPort {
  const MetadataMediaPort();
  static const channel=MethodChannel('navin_journal/consumer_media_v1');
  Future<Map<String,dynamic>?> choose(bool photo) async{
    final result=await channel.invokeMapMethod<String,dynamic>(photo?'photo':'audio');
    return result;
  }
  Future<void> play(Uint8List bytes)=>channel.invokeMethod<void>('play',bytes);
  Future<void> stop()=>channel.invokeMethod<void>('stop');
}

/// Open exactly one saved media item. No plaintext temp file, sharing,
/// download, background playback or broad permission.
class MetadataMediaView extends StatefulWidget{
  const MetadataMediaView({super.key,required this.worker,required this.entryId,required this.row});
  final MetadataStorageWorker worker;
  final String entryId;
  final Map row;
  @override State<MetadataMediaView> createState()=>_MetadataMediaViewState();
}
class _MetadataMediaViewState extends State<MetadataMediaView>{
  final _port=const MetadataMediaPort();
  Uint8List? _bytes;
  MemoryImage? _image;
  bool _loading=true,_busy=false;
  String? _notice;
  bool get _photo=>['image/jpeg','image/png'].contains(widget.row['mime']);
  bool get _audio=>['audio/mpeg','audio/mp4','audio/wav','audio/x-wav','audio/ogg','audio/aac'].contains(widget.row['mime']);
  @override void initState(){super.initState();_load();}
  Future<void> _load() async{
    if(!_photo&&!_audio){setState((){_loading=false;_notice='Preview unavailable for this file type.';});return;}
    try{
      final data=await widget.worker.readMedia(widget.entryId,widget.row['id'] as String);
      if(!mounted){data.fillRange(0,data.length,0);return;}
      setState((){_bytes=data;_image=_photo?MemoryImage(data):null;_loading=false;});
    }catch(_){if(mounted)setState((){_loading=false;_notice='Could not read saved attachment.';});}
  }
  Future<void> _play() async{
    if(_busy||_bytes==null)return;
    setState((){_busy=true;_notice=null;});
    try{await _port.play(_bytes!);if(mounted)setState(()=>_notice='Playback requested. If silent, this file may not be supported.');}
    catch(_){if(mounted)setState(()=>_notice='Audio could not be opened.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _stop() async{
    try{await _port.stop();if(mounted)setState(()=>_notice='Playback stopped.');}
    catch(_){if(mounted)setState(()=>_notice='Could not confirm playback state.');}
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:Text(widget.row['name'] as String)),
    body:JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      if(_loading)const Center(child:CircularProgressIndicator()),
      if(_image!=null)Image(image:ResizeImage(_image!,width:1080,allowUpscaling:false),fit:BoxFit.contain,
        errorBuilder:(_,__,___)=>const Text('Image preview unavailable.')),
      if(_audio&&_bytes!=null)...[
        const Icon(Icons.audio_file_outlined,size:64),
        JournalAction(label:'Play audio',onPressed:_busy?null:_play),
        JournalAction(label:'Stop',secondary:true,onPressed:_busy?null:_stop),
      ],
      if(_notice!=null)Padding(padding:const EdgeInsets.only(top:12),child:Text(_notice!)),
    ])));
  @override void dispose(){
    if(_audio)_port.stop().catchError((Object _){});
    final img=_image;if(img!=null)ResizeImage(img,width:1080,allowUpscaling:false).evict();
    // Flutter decoder may still retain an image; release references, do not
    // claim guaranteed memory erasure.
    _bytes=null;_image=null;super.dispose();
  }
}

Future<void> importSavedMedia(MetadataStorageWorker worker,String entryId,int version,bool photo) async{
  if(worker.mediaFixture){await importStreamedMediaFixture(worker,entryId,version,photo);return;}
  final item=await const MetadataMediaPort().choose(photo);
  if(item==null)return;
  final bytes=item['bytes'] as Uint8List;
  try{
    await worker.attachMedia(id:MetadataEditorSession.newEntryId(),entryId:entryId,expectedVersion:version,
      name:item['name'] as String,mime:item['mime'] as String,bytes:bytes);
  }finally{bytes.fillRange(0,bytes.length,0);}
}


/// Explicit media QA route; parent remains busy until this route closes.
/// No background playback. Closing an unresolved reader is not success.
class MediaQaView extends StatefulWidget{
  const MediaQaView({super.key,required this.worker,required this.entryId,required this.row});
  final MetadataStorageWorker worker;
  final String entryId;
  final Map row;
  @override State<MediaQaView> createState()=>_MediaQaViewState();
}
class _MediaQaViewState extends State<MediaQaView> with WidgetsBindingObserver{
  FixtureMediaPreview? _session;
  MemoryImage? _image;
  bool _busy=false,_closing=false;
  int? _duration;
  double _seek=0;
  String? _notice;
  bool get _photo=>['image/jpeg','image/png'].contains(widget.row['mime']);
  @override void initState(){
    super.initState();WidgetsBinding.instance.addObserver(this);
    if(_photo)WidgetsBinding.instance.addPostFrameCallback((_) {if(mounted)unawaited(_start());});
  }
  Future<void> _start()async{
    if(_busy||_closing||_session!=null)return;
    setState((){_busy=true;_notice=null;});
    try{
      final session=await FixtureMediaPreview.open(widget.worker,widget.entryId,widget.row['id'] as String);
      if(!mounted||_closing){await session.close();return;}
      _session=session;
      if(_photo){
        final bytes=await session.image();
        _session=null;
        if(!mounted||_closing){bytes.fillRange(0,bytes.length,0);return;}
        setState(()=>_image=MemoryImage(bytes));
      }else{
        final duration=await session.play();
        if(!mounted||_closing){await session.close();return;}
        setState((){_duration=duration;_seek=0;});
        unawaited(session.ended.then((reason)async{
          try{await session.close();}catch(_){}
          if(mounted&&identical(_session,session)){
            setState((){_session=null;_duration=null;_notice=reason=='complete'?'Playback complete.':'Playback ended.';});
          }
        }));
      }
    }catch(_){
      final current=_session;_session=null;
      try{await current?.close();}catch(_){}
      if(mounted)setState(()=>_notice='Media could not be opened. Check the saved journal before retrying.');
    }finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _stop()async{
    final session=_session;
    if(session==null||_busy)return;
    setState(()=>_busy=true);
    try{await session.close();if(mounted)setState((){_session=null;_duration=null;_notice='Playback stopped.';});}
    catch(_){if(mounted)setState(()=>_notice='Close not confirmed. Reopen the journal before retrying.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  Future<void> _seekTo(double value)async{
    final session=_session;
    if(session==null||_busy)return;
    setState(()=>_busy=true);
    try{await session.seek(value.round());if(mounted)setState(()=>_notice='Seek requested.');}
    catch(_){if(mounted)setState(()=>_notice='Seek not confirmed.');}
    finally{if(mounted)setState(()=>_busy=false);}
  }
  @override void didChangeAppLifecycleState(AppLifecycleState state){
    if(state==AppLifecycleState.paused||state==AppLifecycleState.detached){
      final session=_session;
      if(session!=null)unawaited(session.close().catchError((Object _){}));
    }
  }
  Future<void> _exit()async{
    if(_busy||_closing)return;
    setState(()=>_closing=true);
    try{await _session?.close();_session=null;}
    catch(_){if(mounted)setState(()=>_notice='Media session not confirmed closed. Reopen the journal.');}
    finally{if(mounted){setState(()=>_closing=false);Navigator.pop(context);}}
  }
  @override Widget build(BuildContext context)=>PopScope(canPop:false,
    onPopInvokedWithResult:(didPop,_) {if(!didPop)unawaited(_exit());},
    child:Scaffold(appBar:AppBar(title:Text(widget.row['name'] as String),
      leading:IconButton(tooltip:'Close preview',onPressed:_busy||_closing?null:_exit,icon:const Icon(Icons.arrow_back))),
      body:JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        if(_busy||_closing)const LinearProgressIndicator(),
        if(_image!=null)Image(image:_image!,fit:BoxFit.contain,errorBuilder:(_,__,___)=>const Text('Preview unavailable.')),
        if(!_photo)...[
          const Icon(Icons.audio_file_outlined,size:64),
          JournalAction(label:'Play audio',onPressed:_busy||_closing||_session!=null?null:_start),
          JournalAction(label:'Stop',secondary:true,onPressed:_busy||_session==null?null:_stop),
          if((_duration??0)>0)...[
            const Text('Seek to position'),
            Slider(value:_seek.clamp(0,(_duration??1).toDouble()).toDouble(),max:_duration!.toDouble(),
              onChanged:_busy?null:(v)=>setState(()=>_seek=v),onChangeEnd:_busy?null:_seekTo),
          ],
        ],
        if(_notice!=null)Text(_notice!),
      ]))));
  @override void dispose(){
    WidgetsBinding.instance.removeObserver(this);
    final session=_session;if(session!=null)unawaited(session.close().catchError((Object _){}));
    _image?.evict();_image=null;super.dispose();
  }
}
