/// R07-E4a: encrypted device-local backup scheduling journal. QA only.
/// Caller exclusively owns private schedule directory and vault lease.
/// No timer, WorkManager, notification, native lease or network activation.
/// Entire-history rollback needs a separate trusted anchor; no silent pruning.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'cloud_object_codec.dart';
import 'cloud_backup_publisher.dart';
import 'native_restore_publisher.dart';

enum BackupFrequency {off,daily,weekly}
enum BackupDue {disabled,notDue,ready,blocked,reconcileRequired,clockUncertain}
class BackupScheduleRejected implements Exception {
  const BackupScheduleRejected();
  @override String toString()=>'BackupScheduleRejected';
}
class BackupScheduleState {
  const BackupScheduleState._({this.frequency=BackupFrequency.off,this.wifiOnly=true,
    this.configuredAt=0,this.observedAt=0,this.lastSuccess,this.lastPoint,this.lastDigest,this.lastBytes,
    this.pendingPoint,this.pendingDigest,this.pendingBytes,this.startedAt});
  final BackupFrequency frequency;
  final bool wifiOnly;
  final int configuredAt,observedAt;
  final int? lastSuccess,lastBytes,pendingBytes,startedAt;
  final String? lastPoint,lastDigest,pendingPoint,pendingDigest;
  bool get pending=>pendingPoint!=null;
  DateTime? get lastVerifiedAt=>lastSuccess==null?null:DateTime.fromMillisecondsSinceEpoch(lastSuccess!,isUtc:true);
  DateTime? get nextDueAt{
    if(frequency==BackupFrequency.off)return null;
    final anchor=(lastSuccess??0)>configuredAt?lastSuccess!:configuredAt;
    return DateTime.fromMillisecondsSinceEpoch(anchor,isUtc:true).add(
      Duration(days:frequency==BackupFrequency.daily?1:7));
  }
  BackupDue due({required DateTime now,required bool authorized,required bool online,required bool wifi}){
    if(now.millisecondsSinceEpoch<observedAt)return BackupDue.clockUncertain;
    if(pending)return BackupDue.reconcileRequired;
    if(frequency==BackupFrequency.off)return BackupDue.disabled;
    if(now.isBefore(nextDueAt!))return BackupDue.notDue;
    return authorized&&online&&(!wifiOnly||wifi)?BackupDue.ready:BackupDue.blocked;
  }
}
class BackupScheduleStore {
  BackupScheduleStore._(this.root,this.scope,this._key);
  final Directory root;
  final CloudNamespace scope;
  final Uint8List _key;
  static const maxEvents=4096,maxEventBytes=4096;
  BackupScheduleState _state=const BackupScheduleState._();
  int _seq=0;
  String _previous=List.filled(64,'0').join();
  bool _closed=false,_busy=false,_poisoned=false;
  void _check(){if(_closed||_poisoned)throw const BackupScheduleRejected();}
  BackupScheduleState get state{_check();return _state;}
  static bool _id(Object? s)=>s is String&&RegExp(r'^[a-f0-9]{32}$').hasMatch(s);
  static bool _digest(Object? s)=>s is String&&RegExp(r'^[a-f0-9]{64}$').hasMatch(s);
  static Future<BackupScheduleStore> open({required Directory root,required CloudNamespace scope,
    required Uint8List deviceDek})async{
    if(deviceDek.length!=32||await FileSystemEntity.type(root.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const BackupScheduleRejected();
    }
    final copy=Uint8List.fromList(deviceDek);
    BackupScheduleStore? store;
    try{
      final k=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
        secretKey:SecretKey(copy),nonce:ascii.encode(scope.vaultId),
        info:ascii.encode('navin-journal|backup-schedule|v1|epoch:'+scope.epoch.toString()));
      store=BackupScheduleStore._(root,scope,Uint8List.fromList(await k.extractBytes()));
      await store._load();return store;
    }catch(_){store?.close();throw const BackupScheduleRejected();}
    finally{copy.fillRange(0,copy.length,0);}
  }
  String _filename(int seq)=>'schedule-'+seq.toString().padLeft(8,'0')+'.enc';
  List<int> _aad(int seq)=>utf8.encode(jsonEncode({'format':'NJR-BACKUP-SCHEDULE-1',...scope.toMap(),'sequence':seq}));
  Future<Map<String,dynamic>> _decode(Uint8List wire,int seq)async{
    if(wire.length<29||wire.length>maxEventBytes)throw const BackupScheduleRejected();
    final plain=await AesGcm.with256bits().decrypt(SecretBox(wire.sublist(12,wire.length-16),
      nonce:wire.sublist(0,12),mac:Mac(wire.sublist(wire.length-16))),secretKey:SecretKey(_key),aad:_aad(seq));
    try{
      final text=utf8.decode(plain),v=jsonDecode(text);
      if(v is! Map<String,dynamic>||jsonEncode(v)!=text||v.length!=5||
        v['sequence']!=seq||v['previous']!=_previous||v['data'] is! Map<String,dynamic>){
        throw const BackupScheduleRejected();
      }
      return v;
    }finally{try{plain.fillRange(0,plain.length,0);}on UnsupportedError{/* best effort */}}
  }
  BackupScheduleState _transition(Map<String,dynamic> e){
    final time=e['at'],kind=e['kind'],data=e['data'] as Map<String,dynamic>,s=_state;
    if(time is! int||time<1||time<s.observedAt||time>4102444800000)throw const BackupScheduleRejected();
    if(kind=='configure'){
      if(s.pending||data.length!=2||data['wifiOnly'] is! bool)throw const BackupScheduleRejected();
      final frequency=BackupFrequency.values.byName(data['frequency'] as String);
      return BackupScheduleState._(frequency:frequency,wifiOnly:data['wifiOnly'] as bool,
        configuredAt:frequency==s.frequency?s.configuredAt:time,observedAt:time,
        lastSuccess:s.lastSuccess,lastPoint:s.lastPoint,lastDigest:s.lastDigest,lastBytes:s.lastBytes);
    }
    if(kind=='begin'){
      if(s.pending||data.length!=3||!_id(data['point'])||!_digest(data['digest'])||
        data['bytes'] is! int||(data['bytes'] as int)<30||
        (data['bytes'] as int)>CloudBackupPublisher.quotaBytes||data['point']==s.lastPoint){
        throw const BackupScheduleRejected();
      }
      return BackupScheduleState._(frequency:s.frequency,wifiOnly:s.wifiOnly,configuredAt:s.configuredAt,
        observedAt:time,lastSuccess:s.lastSuccess,lastPoint:s.lastPoint,lastDigest:s.lastDigest,lastBytes:s.lastBytes,pendingPoint:data['point'] as String,
        pendingDigest:data['digest'] as String,pendingBytes:data['bytes'] as int,startedAt:time);
    }
    // An authoritative exact receipt is required to clear an in-flight
    // record. No generic failure/timeout/cancel path clears it.
    if(kind=='verified'){
      if(!s.pending||data.length!=3||data['point']!=s.pendingPoint||
        data['digest']!=s.pendingDigest||data['bytes']!=s.pendingBytes)throw const BackupScheduleRejected();
      return BackupScheduleState._(frequency:s.frequency,wifiOnly:s.wifiOnly,configuredAt:s.configuredAt,
        observedAt:time,lastSuccess:time,lastPoint:s.pendingPoint,lastDigest:s.pendingDigest,lastBytes:s.pendingBytes);
    }
    throw const BackupScheduleRejected();
  }
  Future<void> _load()async{
    final files=<String,File>{};
    await for(final f in root.list(followLinks:false)){
      final name=f.uri.pathSegments.last;
      if(!RegExp(r'^schedule-[0-9]{8}\.enc$').hasMatch(name)||files.length>=maxEvents||
        await FileSystemEntity.type(f.path,followLinks:false)!=FileSystemEntityType.file)throw const BackupScheduleRejected();
      files[name]=File(f.path);
    }
    for(var i=1;i<=files.length;i++){
      final f=files[_filename(i)];
      if(f==null||await f.length()>maxEventBytes)throw const BackupScheduleRejected();
      final bytes=await f.readAsBytes();
      _state=_transition(await _decode(bytes,i));_seq=i;_previous=await cloudCipherDigest(bytes);
    }
  }
  Future<void> _append(String kind,Map<String,Object> data,DateTime now,{void Function(String)? fault})async{
    _check();if(_busy||_seq>=maxEvents)throw const BackupScheduleRejected();
    _busy=true;var started=false;
    Uint8List? clear;
    try{
      final seq=_seq+1,event=<String,dynamic>{'sequence':seq,'previous':_previous,
        'at':now.millisecondsSinceEpoch,'kind':kind,'data':data};
      final next=_transition(event);
      clear=Uint8List.fromList(utf8.encode(jsonEncode(event)));
      if(clear.length+28>maxEventBytes)throw const BackupScheduleRejected();
      final box=await AesGcm.with256bits().encrypt(clear,secretKey:SecretKey(_key),aad:_aad(seq));
      final wire=Uint8List.fromList([...box.nonce,...box.cipherText,...box.mac.bytes]);
      final dest=File(root.path+'/'+_filename(seq)),stage=File(dest.path+'.stage');
      started=true;await stage.create(exclusive:true);await stage.writeAsBytes(wire,flush:true);
      await NativeRestorePublisher().publishMediaFile(staging:stage,destination:dest,injectFailure:fault);
      final saved=await dest.readAsBytes(),digest=await cloudCipherDigest(wire);
      if(saved.length!=wire.length||await cloudCipherDigest(saved)!=digest)throw const BackupScheduleRejected();
      await _decode(saved,seq);
      _seq=seq;_previous=digest;_state=next;
    }catch(_){if(started)_poisoned=true;throw const BackupScheduleRejected();}
    finally{clear?.fillRange(0,clear.length,0);_busy=false;}
  }
  Future<void> configure({required BackupFrequency frequency,required bool wifiOnly,required DateTime now})=>
    _append('configure',{'frequency':frequency.name,'wifiOnly':wifiOnly},now);
  bool _matchesScope(CloudNamespace s)=>s.vaultId==scope.vaultId&&s.epoch==scope.epoch;
  /// Durable begin BEFORE any network reservation. Caller must independently
  /// verify pair and trusted authorization; flags alone do not authorize I/O.
  /// Manual attempt works with schedule off but still honors Wi-Fi policy.
  Future<void> begin({required BackupPoint point,required DateTime now,
    required bool manual,required bool authorized,required bool online,required bool wifi,
    void Function(String)? fault})async{
    _check();
    if(!_matchesScope(point.scope)||!authorized||!online||(_state.wifiOnly&&!wifi)||
      (!manual&&_state.due(now:now,authorized:authorized,online:online,wifi:wifi)!=BackupDue.ready)){
      throw const BackupScheduleRejected();
    }
    await _append('begin',{'point':point.id,'digest':point.digest,'bytes':point.bytes},now,fault:fault);
  }
  /// A reopened pending attempt must reconcile the same immutable spool,
  /// never create a different point. Host must check lease and receipt.
  bool matchesPending(BackupPoint point){
    _check();return _matchesScope(point.scope)&&_state.pendingPoint==point.id&&
      _state.pendingDigest==point.digest&&_state.pendingBytes==point.bytes;
  }
  bool matchesLastVerified(BackupPoint point){
    _check();return !_state.pending&&_matchesScope(point.scope)&&_state.lastPoint==point.id&&
      _state.lastDigest==point.digest&&_state.lastBytes==point.bytes;
  }
  Future<void> confirm({required BackupPoint point,required BackupRemoteReceipt receipt,
    required DateTime now,void Function(String)? fault})async{
    if(!matchesPending(point)||!receipt.matches(point)||receipt.state!=BackupRemoteState.verified){
      throw const BackupScheduleRejected();
    }
    await _append('verified',{'point':point.id,'digest':point.digest,'bytes':point.bytes},now,fault:fault);
  }
  void close(){
    if(_busy)throw const BackupScheduleRejected();
    _closed=true;_key.fillRange(0,_key.length,0);
  }
}
