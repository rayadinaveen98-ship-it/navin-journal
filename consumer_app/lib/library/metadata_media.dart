import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';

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
  final item=await const MetadataMediaPort().choose(photo);
  if(item==null)return;
  final bytes=item['bytes'] as Uint8List;
  try{
    await worker.attachMedia(id:MetadataEditorSession.newEntryId(),entryId:entryId,expectedVersion:version,
      name:item['name'] as String,mime:item['mime'] as String,bytes:bytes);
  }finally{bytes.fillRange(0,bytes.length,0);}
}
