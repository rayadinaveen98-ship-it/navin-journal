/// R05-D2b isolated Android preview/playback adapter. Never called by the
/// active schema-3 UI. Caller owns the vault lease and must close on disposal,
/// lock, background or any failure; no sharing or plaintext file output.
library;

import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_editor/metadata_editor_session.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';

class FixturePreviewUnavailable implements Exception {
  const FixturePreviewUnavailable();
  @override String toString()=> 'FixturePreviewUnavailable';
}

class FixtureMediaPreview {
  FixtureMediaPreview._(this._worker,this._token,this.length,this.mime);
  static const channel=MethodChannel('navin_journal/consumer_media_preview_fixture_v1');
  static bool _occupied=false;
  final MetadataStorageWorker _worker;
  final String _token;
  final int length;
  final String mime;
  bool _closed=false,_used=false;
  Future<Uint8List>? _pendingRead;
  Future<void>? _closing;
  final _ended=Completer<String>();
  Future<String> get ended=>_ended.future;

  static Future<FixtureMediaPreview> open(MetadataStorageWorker worker,String entryId,String id)async{
    if(_occupied||!worker.mediaFixture||worker.busy||worker.requiresReopen){
      throw const FixturePreviewUnavailable();
    }
    _occupied=true;
    var opened=false;
    try{
      final info=await worker.openMediaReaderFixture(entryId,id);
      opened=true;
      final length=info['length'],mime=info['mime'];
      if(length is! int||length<1||length>ChunkedMediaCodec.maxPlaintextBytes||mime is! String){
        throw const FixturePreviewUnavailable();
      }
      final preview=FixtureMediaPreview._(worker,MetadataEditorSession.newEntryId(),length,mime);
      channel.setMethodCallHandler(preview._handle);
      return preview;
    }catch(_){
      try{
        if(worker.requiresReopen){await worker.close();}
        else if(opened){await worker.closeMediaReaderFixture();}
      }finally{_occupied=false;}
      rethrow;
    }
  }

  Future<dynamic> _handle(MethodCall call)async{
    final args=call.arguments;
    if(args is! Map||args['token']!=_token||_closed){
      throw PlatformException(code:'PREVIEW_CLOSED');
    }
    if(call.method=='ended'){
      final reason=args['reason'];
      if(!_ended.isCompleted)_ended.complete(reason is String?reason:'closed');
      unawaited(close().catchError((Object _){}));
      return null;
    }
    if(call.method!='readAt'||!_used||_pendingRead!=null)throw PlatformException(code:'PREVIEW_INVALID');
    final offset=args['offset'],maximum=args['maximum'];
    if(offset is! int||maximum is! int||offset<0||offset>=length||
      maximum<1||maximum>ChunkedMediaCodec.chunkBytes||offset+maximum>length){
      throw PlatformException(code:'PREVIEW_INVALID');
    }
    final pending=_worker.readMediaAtFixture(offset,maximum);
    _pendingRead=pending;
    try{
      final bytes=await pending;
      if(_closed||bytes.length!=maximum){
        bytes.fillRange(0,bytes.length,0);
        throw PlatformException(code:'PREVIEW_CLOSED');
      }
      // StandardMessageCodec serializes after return; do not wipe before
      // encoding. Native wipes its returned copy; Dart GC is not erasure.
      return bytes;
    }finally{_pendingRead=null;}
  }

  Map<String,Object> get _request=>{'token':_token,'length':length,'mime':mime};

  /// Downsampled PNG, max 1080x1080 and 6 MiB; only after verified range reads.
  /// No entire original compressed image is assembled by this adapter.
  Future<Uint8List> image()async{
    if(_closed||_used||!['image/jpeg','image/png'].contains(mime)){
      throw const FixturePreviewUnavailable();
    }
    _used=true;
    try{
      final bytes=await channel.invokeMethod<Uint8List>('image',_request).timeout(const Duration(minutes:2));
      if(_closed||bytes==null||bytes.isEmpty||bytes.length>6*1024*1024){
        if(bytes!=null)bytes.fillRange(0,bytes.length,0);
        throw const FixturePreviewUnavailable();
      }
      return bytes;
    }finally{await close();}
  }

  /// Native returns after decoder preparation and start, not merely request
  /// acceptance. Completion/errors/background reported through ended.
  Future<int> play()async{
    if(_closed||_used||!mime.startsWith('audio/'))throw const FixturePreviewUnavailable();
    _used=true;
    try{
      final result=await channel.invokeMapMethod<String,dynamic>('play',_request)
        .timeout(const Duration(minutes:2));
      final duration=result?['durationMs'];
      if(_closed||duration is! int||duration<0)throw const FixturePreviewUnavailable();
      return duration;
    }catch(_){await close();rethrow;}
  }
  /// An accepted native seek request is not proof of actual playback position.
  Future<void> seek(int positionMs)async{
    if(_closed||!_used||!mime.startsWith('audio/')||positionMs<0){
      throw const FixturePreviewUnavailable();
    }
    await channel.invokeMethod<void>('seek',{'token':_token,'positionMs':positionMs})
      .timeout(const Duration(seconds:30));
  }

  Future<void> close()=>_closing??=_close();
  Future<void> _close()async{
    _closed=true;
    try{
      try{
        await channel.invokeMethod<void>('close',{'token':_token})
          .timeout(const Duration(seconds:10));
      }finally{
        final pending=_pendingRead;
        if(pending!=null){try{await pending;}catch(_){}}
        if(_worker.requiresReopen){await _worker.close();throw const FixturePreviewUnavailable();}
        await _worker.closeMediaReaderFixture();
      }
    }finally{
      channel.setMethodCallHandler(null);
      _occupied=false;
      if(!_ended.isCompleted)_ended.complete('closed');
    }
  }
}
