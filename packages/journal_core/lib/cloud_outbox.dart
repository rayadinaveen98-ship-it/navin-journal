/// R07-B2 isolated, append-only encrypted queue. The exclusive private-root
/// lease must be held for its lifetime; no app/worker integration yet.
/// Journal commits and enqueue are NOT atomic in this fixture. Host must
/// supply acknowledged mutation IDs and later provide durable capture.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'cloud_object_codec.dart';
import 'cloud_operation_codec.dart';
import 'native_restore_publisher.dart';

enum CloudQueueState {queued,uploading,commitPending,reconcileRequired,verified,conflict,paused}
enum CloudQueueEvent {enqueue,beginUpload,objectsVerified,unknown,confirmed,conflicted,pause,absent}
class CloudQueueRejected implements Exception{
  const CloudQueueRejected();
  @override String toString()=>'CloudQueueRejected';
}
class CloudQueueItem{
  const CloudQueueItem._(this.operation,this.state,this.attempts,this.remoteRevision);
  final SealedCloudOperation operation;
  final CloudQueueState state;
  final int attempts;
  final int? remoteRevision;
}

/// Backend-neutral authoritative lookup result. NOT a signed receipt; the
/// transport must validate the authenticated server response, same epoch,
/// identity, target, operation ID and digest before constructing it.
class CloudCommitEvidence{
  const CloudCommitEvidence({required this.operationId,required this.digest,
    required this.vaultId,required this.epoch,required this.targetId,
    required this.remoteRevision});
  final String operationId,digest,vaultId,targetId;
  final int epoch,remoteRevision;
  bool matches(SealedCloudOperation op)=>operationId==op.header.operationId&&digest==op.digest&&
    vaultId==op.header.namespace.vaultId&&epoch==op.header.namespace.epoch&&
    targetId==op.header.targetId&&remoteRevision==op.header.expectedRevision+1;
}

/// Fixed provisional bounds. Fail closed when capacity reached; no silent
/// eviction. Entire-history rollback/deletion by a privileged attacker is
/// not prevented by AEAD/hash chaining; remote anchors are a later gate.
class CloudOutbox{
  CloudOutbox._(this.root,this.namespace,this._key);
  final Directory root;
  final CloudNamespace namespace;
  final Uint8List _key;
  final _items=<String,CloudQueueItem>{};
  int _sequence=0;
  String _previous=List.filled(64,'0').join();
  bool _busy=false,_closed=false,_poisoned=false;
  static const maxEvents=4096,maxEventBytes=512*1024,maxHistoryBytes=32*1024*1024,maxAttempts=5;
  int _historyBytes=0;
  bool get requiresReopen=>_poisoned;
  List<CloudQueueItem> get items{
    _check();return List.unmodifiable(_items.values);
  }
  CloudQueueItem? item(String id){_check();return _items[id];}
  void _check(){if(_closed||_poisoned)throw const CloudQueueRejected();}
  static Future<CloudOutbox> open({required Directory root,required CloudNamespace namespace,
    required Uint8List deviceDek})async{
    if(deviceDek.length!=32||
      await FileSystemEntity.type(root.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const CloudQueueRejected();
    }
    final copy=Uint8List.fromList(deviceDek);
    CloudOutbox? queue;
    try{
      final k=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(secretKey:SecretKey(copy),
        nonce:ascii.encode('navin-journal|outbox|v1|'+namespace.vaultId),
        info:ascii.encode('epoch:'+namespace.epoch.toString()));
      queue=CloudOutbox._(root,namespace,Uint8List.fromList(await k.extractBytes()));
      await queue._load();
      // Any in-flight transfer is uncertain after process death. Persist
      // this before exposing the queue to any future dispatcher.
      for(final row in queue._items.values.toList()){
        if(row.state==CloudQueueState.uploading||row.state==CloudQueueState.commitPending){
          await queue.markUnknown(row.operation.header.operationId);
        }
      }
      return queue;
    }catch(_){queue?.close();throw const CloudQueueRejected();}
    finally{copy.fillRange(0,copy.length,0);}
  }
  String _filename(int n)=>'event-'+n.toString().padLeft(8,'0')+'.enc';
  List<int> _aad(int n)=>utf8.encode(jsonEncode({'format':'NJR-OUTBOX-1',...namespace.toMap(),'sequence':n}));
  Future<Map<String,dynamic>> _decode(Uint8List bytes,int n)async{
    if(bytes.length<29||bytes.length>maxEventBytes)throw const CloudQueueRejected();
    final plain=await AesGcm.with256bits().decrypt(SecretBox(bytes.sublist(12,bytes.length-16),
      nonce:bytes.sublist(0,12),mac:Mac(bytes.sublist(bytes.length-16))),
      secretKey:SecretKey(_key),aad:_aad(n));
    try{
      final text=utf8.decode(plain),event=jsonDecode(text) as Map<String,dynamic>;
      if(jsonEncode(event)!=text||event.length!=6||event['sequence']!=n||
        event['previous']!=_previous)throw const CloudQueueRejected();
      return event;
    }finally{try{plain.fillRange(0,plain.length,0);}on UnsupportedError{/* best effort */}}
  }
  Future<void> _load()async{
    final files=<String,File>{};
    await for(final entity in root.list(followLinks:false)){
      final name=entity.uri.pathSegments.last;
      // Unconfirmed staging is blocking evidence; never auto-delete it.
      if(!RegExp(r'^event-[0-9]{8}\.enc$').hasMatch(name)||
        await FileSystemEntity.type(entity.path,followLinks:false)!=FileSystemEntityType.file||
        files.length>=maxEvents)throw const CloudQueueRejected();
      files[name]=File(entity.path);
    }
    for(var n=1;n<=files.length;n++){
      final file=files[_filename(n)];
      if(file==null)throw const CloudQueueRejected();
      final size=await file.length();
      if(size<29||size>maxEventBytes||_historyBytes+size>maxHistoryBytes)throw const CloudQueueRejected();
      final bytes=await file.readAsBytes();
      if(bytes.length!=size)throw const CloudQueueRejected();
      final event=await _decode(bytes,n);
      final next=await _transition(event);
      _items[next.operation.header.operationId]=next;
      _sequence=n;_previous=await cloudCipherDigest(bytes);_historyBytes+=size;
    }
  }
  Future<CloudQueueItem> _transition(Map<String,dynamic> event)async{
    final id=event['id'] as String;
    final kind=CloudQueueEvent.values.byName(event['event'] as String);
    final current=_items[id];
    final payload=event['payload'],revision=event['revision'];
    if(kind==CloudQueueEvent.enqueue){
      if(current!=null||payload is! Map||revision!=null)throw const CloudQueueRejected();
      final op=await CloudOperationCodec().parse(Map<String,dynamic>.from(payload));
      if(op.header.operationId!=id||op.header.namespace.vaultId!=namespace.vaultId||
        op.header.namespace.epoch!=namespace.epoch)throw const CloudQueueRejected();
      // Serialize unresolved local mutations to one opaque target; host
      // must explicitly resolve/rebase before enqueuing another.
      if(_items.values.any((r)=>r.operation.header.targetId==op.header.targetId&&
        r.state!=CloudQueueState.verified))throw const CloudQueueRejected();
      return CloudQueueItem._(op,CloudQueueState.queued,0,null);
    }
    if(current==null||payload!=null)throw const CloudQueueRejected();
    final s=current.state,op=current.operation;
    var attempts=current.attempts;
    int? resultRevision;
    late CloudQueueState next;
    switch(kind){
      case CloudQueueEvent.enqueue:throw const CloudQueueRejected();
      case CloudQueueEvent.beginUpload:
        if(s!=CloudQueueState.queued||attempts>=maxAttempts||revision!=null)throw const CloudQueueRejected();
        attempts++;next=CloudQueueState.uploading;
      case CloudQueueEvent.objectsVerified:
        if(s!=CloudQueueState.uploading||revision!=null)throw const CloudQueueRejected();
        next=CloudQueueState.commitPending;
      case CloudQueueEvent.unknown:
        if((s!=CloudQueueState.uploading&&s!=CloudQueueState.commitPending)||revision!=null){
          throw const CloudQueueRejected();
        }
        next=CloudQueueState.reconcileRequired;
      case CloudQueueEvent.confirmed:
        if((s!=CloudQueueState.commitPending&&s!=CloudQueueState.reconcileRequired)||
          revision!=op.header.expectedRevision+1)throw const CloudQueueRejected();
        resultRevision=revision as int;next=CloudQueueState.verified;
      case CloudQueueEvent.conflicted:
        if((s!=CloudQueueState.commitPending&&s!=CloudQueueState.reconcileRequired)||
          revision is! int||revision<=op.header.expectedRevision||revision>0x7fffffff){
          throw const CloudQueueRejected();
        }
        resultRevision=revision;next=CloudQueueState.conflict;
      case CloudQueueEvent.pause:
        if((s!=CloudQueueState.queued&&s!=CloudQueueState.reconcileRequired)||revision!=null){
          throw const CloudQueueRejected();
        }
        next=CloudQueueState.paused;
      case CloudQueueEvent.absent:
        if(s!=CloudQueueState.reconcileRequired||revision!=op.header.expectedRevision){
          throw const CloudQueueRejected();
        }
        next=attempts>=maxAttempts?CloudQueueState.paused:CloudQueueState.queued;
    }
    return CloudQueueItem._(op,next,attempts,resultRevision);
  }
  Future<void> _append(String id,CloudQueueEvent kind,{Map<String,Object>? payload,int? revision,
    void Function(String)? injectFailure})async{
    _check();
    if(_busy||_sequence>=maxEvents)throw const CloudQueueRejected();
    _busy=true;
    var publicationStarted=false;
    Uint8List? plain;
    try{
      final seq=_sequence+1;
      final event=<String,dynamic>{'sequence':seq,'previous':_previous,'id':id,
        'event':kind.name,'payload':payload,'revision':revision};
      final next=await _transition(event);
      final clear=Uint8List.fromList(utf8.encode(jsonEncode(event)));plain=clear;
      if(clear.length+28>maxEventBytes||_historyBytes+clear.length+28>maxHistoryBytes){
        throw const CloudQueueRejected();
      }
      final box=await AesGcm.with256bits().encrypt(clear,secretKey:SecretKey(_key),aad:_aad(seq));
      final bytes=Uint8List.fromList([...box.nonce,...box.cipherText,...box.mac.bytes]);
      final target=File(root.path+'/'+_filename(seq)),stage=File(target.path+'.stage');
      publicationStarted=true;
      await stage.create(exclusive:true);await stage.writeAsBytes(bytes,flush:true);
      await NativeRestorePublisher().publishMediaFile(staging:stage,destination:target,
        injectFailure:injectFailure);
      final saved=await target.readAsBytes();
      final digest=await cloudCipherDigest(bytes);
      if(saved.length!=bytes.length||await cloudCipherDigest(saved)!=digest)throw const CloudQueueRejected();
      await _decode(saved,seq);
      _items[id]=next;_sequence=seq;_previous=digest;_historyBytes+=saved.length;
    }catch(_){if(publicationStarted)_poisoned=true;throw const CloudQueueRejected();}
    finally{plain?.fillRange(0,plain.length,0);_busy=false;}
  }
  /// Verify operation AEAD before accepting it. This does not establish
  /// atomic capture of the journal transaction, deferred to host wiring.
  Future<void> enqueue(SealedCloudOperation op,Uint8List recoverySecret)async{
    final clear=await CloudOperationCodec().open(op,recoverySecret,namespace);
    clear.fillRange(0,clear.length,0);
    await _append(op.header.operationId,CloudQueueEvent.enqueue,payload:op.toMap());
  }
  Future<void> beginUpload(String id)=>_append(id,CloudQueueEvent.beginUpload);
  Future<void> objectsVerified(String id)=>_append(id,CloudQueueEvent.objectsVerified);
  Future<void> markUnknown(String id,{void Function(String)? injectFailure})=>
    _append(id,CloudQueueEvent.unknown,injectFailure:injectFailure);
  Future<void> confirm(CloudCommitEvidence evidence)async{
    final current=item(evidence.operationId);
    if(current==null||!evidence.matches(current.operation))throw const CloudQueueRejected();
    await _append(evidence.operationId,CloudQueueEvent.confirmed,revision:evidence.remoteRevision);
  }
  /// Caller must have authoritative lookup for this exact operation and
  /// epoch, proving no receipt and unchanged target revision. A timeout,
  /// local clock, cached value or generic 404 is NEVER such evidence.
  Future<void> reconcileAbsent(String id,{required int epoch,required int observedRevision})async{
    if(epoch!=namespace.epoch)throw const CloudQueueRejected();
    await _append(id,CloudQueueEvent.absent,revision:observedRevision);
  }
  /// Caller validated authoritative CAS conflict and exact operation absence.
  /// Conflict is terminal here; later conflict-copy resolution is explicit.
  Future<void> conflict(String id,{required int epoch,required int observedRevision})async{
    if(epoch!=namespace.epoch)throw const CloudQueueRejected();
    await _append(id,CloudQueueEvent.conflicted,revision:observedRevision);
  }
  Future<void> pause(String id)=>_append(id,CloudQueueEvent.pause);
  void close(){
    if(_busy)throw const CloudQueueRejected();
    if(_closed)return;
    _closed=true;_key.fillRange(0,_key.length,0);_items.clear();
  }
}
