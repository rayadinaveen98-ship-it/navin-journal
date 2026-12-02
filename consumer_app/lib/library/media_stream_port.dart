/// R05-D1 fixture transport. Not connected to the active attachment UI.
/// No persistent permission, URI/path exposure, or whole-file collection.
library;

import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';

class MediaStreamUnavailable implements Exception {
  const MediaStreamUnavailable();
  @override String toString()=> 'MediaStreamUnavailable';
}

class MediaStreamPort {
  const MediaStreamPort();
  static const channel=MethodChannel('navin_journal/consumer_media_v1');

  Future<MediaStreamSelection?> choose(bool photo)async{
    final row=await channel.invokeMapMethod<String,dynamic>(photo?'streamPhoto':'streamAudio');
    if(row==null)return null;
    final token=row['token'];
    try{
      final length=row['length'],name=row['name'],mime=row['mime'];
      if(row.length!=4||token is! String||token.length!=36||
        !RegExp(r'^[a-f0-9-]{36}$').hasMatch(token)||
        length is! int||length<1||length>ChunkedMediaCodec.maxPlaintextBytes||
        name is! String||mime is! String||photo!=mime.startsWith('image/')){
        throw const MediaStreamUnavailable();
      }
      MediaFileManifest.validateLabel(name,mime);
      return MediaStreamSelection._(token,length,name,mime);
    }catch(_){
      if(token is String){
        try{await channel.invokeMethod<void>('streamClose',{'token':token});}catch(_){}
      }
      throw const MediaStreamUnavailable();
    }
  }
}

/// Exactly one sequential pull outstanding. The consumer owns each returned
/// buffer and should wipe it after encryption. EOF is checked by both ends.
class MediaStreamSelection {
  MediaStreamSelection._(this._token,this.length,this.name,this.mime);
  final String _token;
  final int length;
  final String name,mime;
  int _received=0;
  bool _busy=false,_closed=false,_eof=false;
  Future<Uint8List> read(int maximum)async{
    if(_closed||_busy||_eof||maximum<1||maximum>ChunkedMediaCodec.chunkBytes){
      throw const MediaStreamUnavailable();
    }
    _busy=true;
    try{
      final data=await MediaStreamPort.channel.invokeMethod<Uint8List>('streamPull',
        {'token':_token,'maximum':maximum});
      if(_closed||data==null||data.length>maximum||_received+data.length>length||
        (data.isEmpty&&_received!=length)){
        if(data!=null)data.fillRange(0,data.length,0);
        throw const MediaStreamUnavailable();
      }
      _received+=data.length;
      _eof=data.isEmpty;
      return data;
    }catch(_){
      try{await close();}catch(_){}
      throw const MediaStreamUnavailable();
    }finally{_busy=false;}
  }
  Future<void> close()async{
    if(_closed)return;
    _closed=true;
    await MediaStreamPort.channel.invokeMethod<void>('streamClose',{'token':_token});
  }
}
