/// R07-F3: QA durable local lifecycle intent. Caller owns exclusive
/// unlocked vault and has already revoked host/native generations.
/// No local content/key deletion, network, or automatic reconnection.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'account_binding_store.dart';
import 'cloud_object_codec.dart';
import 'native_restore_publisher.dart';

enum CloudLifecycleAction {disconnect,cloudData,account}
enum CloudLifecycleStatus {disconnected,pending,purged,identityDeleted}
class CloudLifecycleRejected implements Exception{
  const CloudLifecycleRejected();
  @override String toString()=>'CloudLifecycleRejected';
}
class CloudLifecycleIntent{
  const CloudLifecycleIntent._(this.scope,this.requestId,this.action);
  final CloudNamespace scope;
  final String requestId;
  final CloudLifecycleAction action;
  String get wireIntent=>switch(action){
    CloudLifecycleAction.disconnect=>'disconnect',
    CloudLifecycleAction.cloudData=>'cloud-data',
    CloudLifecycleAction.account=>'account',
  };
  Map<String,Object> toMap()=>{'request':requestId,...scope.toMap(),'intent':wireIntent};
}
class CloudLifecycleStore{
  CloudLifecycleStore(this.bindingStore);
  final AccountBindingStore bindingStore;
  static const intentName='cloud-lifecycle-v1.enc',receiptName='cloud-lifecycle-receipt-v1.enc',
    identityName='cloud-lifecycle-identity-v1.enc';
  static const names=[intentName,receiptName,identityName];
  static Future<FileSystemEntityType> _type(String p)=>FileSystemEntity.type(p,followLinks:false);
  static Future<bool> blocksCloud(Directory root)async{
    if(await _type(root.path)!=FileSystemEntityType.directory)return true;
    for(final n in names){
      if(await _type(root.path+'/'+n)!=FileSystemEntityType.notFound||
        await _type(root.path+'/'+n+'.stage')!=FileSystemEntityType.notFound)return true;
    }
    return false;
  }
  Future<void> _check(Uint8List dek,VaultAccountBinding account)async{
    if(dek.length!=32||await _type(bindingStore.root.path)!=FileSystemEntityType.directory)throw const CloudLifecycleRejected();
    final binding=await bindingStore.read(dek);
    if(binding==null||!binding.matches(account))throw const CloudLifecycleRejected();
    for(final n in names){
      if(await _type(bindingStore.root.path+'/'+n+'.stage')!=FileSystemEntityType.notFound)throw const CloudLifecycleRejected();
    }
  }
  Future<Uint8List> _key(Uint8List dek)async{
    final k=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(secretKey:SecretKey(dek),
      nonce:ascii.encode(bindingStore.vaultId),info:ascii.encode('navin-journal|cloud-lifecycle|v1'));
    return Uint8List.fromList(await k.extractBytes());
  }
  List<int> _aad(String n,VaultAccountBinding a,CloudNamespace s)=>utf8.encode(jsonEncode({
    'format':'NJR-LIFECYCLE-1','record':n,'localVault':bindingStore.vaultId,'account':a.toMap(),...s.toMap()
  }));
  Future<Map<String,dynamic>?> _read(String n,Uint8List dek,VaultAccountBinding a,CloudNamespace s)async{
    await _check(dek,a);
    final f=File(bindingStore.root.path+'/'+n),kind=await _type(f.path);
    if(kind==FileSystemEntityType.notFound)return null;
    if(kind!=FileSystemEntityType.file||await f.length()<29||await f.length()>4096)throw const CloudLifecycleRejected();
    final wire=await f.readAsBytes(),key=await _key(dek);
    List<int>? clear;
    try{
      if(wire.length<29||wire.length>4096)throw const CloudLifecycleRejected();
      clear=await AesGcm.with256bits().decrypt(SecretBox(wire.sublist(12,wire.length-16),
        nonce:wire.sublist(0,12),mac:Mac(wire.sublist(wire.length-16))),secretKey:SecretKey(key),aad:_aad(n,a,s));
      final text=utf8.decode(clear),v=jsonDecode(text);
      if(v is! Map<String,dynamic>||jsonEncode(v)!=text)throw const CloudLifecycleRejected();
      return v;
    }finally{key.fillRange(0,key.length,0);clear?.fillRange(0,clear.length,0);}
  }
  Future<void> _write(String n,Map<String,Object> value,Uint8List dek,VaultAccountBinding a,CloudNamespace s)async{
    final current=await _read(n,dek,a,s);
    if(current!=null){
      if(jsonEncode(current)!=jsonEncode(value))throw const CloudLifecycleRejected();
      return;
    }
    final key=await _key(dek),clear=Uint8List.fromList(utf8.encode(jsonEncode(value)));
    try{
      final box=await AesGcm.with256bits().encrypt(clear,secretKey:SecretKey(key),aad:_aad(n,a,s));
      final f=File(bindingStore.root.path+'/'+n),stage=File(f.path+'.stage');
      await stage.create(exclusive:true);
      await stage.writeAsBytes([...box.nonce,...box.cipherText,...box.mac.bytes],flush:true);
      await NativeRestorePublisher().publishMediaFile(staging:stage,destination:f);
      if(jsonEncode(await _read(n,dek,a,s))!=jsonEncode(value))throw const CloudLifecycleRejected();
    }finally{key.fillRange(0,key.length,0);clear.fillRange(0,clear.length,0);}
  }
  Future<CloudLifecycleIntent?> read({required Uint8List dek,required VaultAccountBinding account,required CloudNamespace scope})async{
    final v=await _read(intentName,dek,account,scope);
    if(v==null){if(await blocksCloud(bindingStore.root))throw const CloudLifecycleRejected();return null;}
    final id=v['request'];
    if(v.length!=4||v['vault']!=scope.vaultId||v['epoch']!=scope.epoch||
      id is! String||!RegExp(r'^[a-f0-9]{32}$').hasMatch(id))throw const CloudLifecycleRejected();
    final action=switch(v['intent']){
      'disconnect'=>CloudLifecycleAction.disconnect,'cloud-data'=>CloudLifecycleAction.cloudData,
      'account'=>CloudLifecycleAction.account,_=>throw const CloudLifecycleRejected(),
    };
    return CloudLifecycleIntent._(scope,id,action);
  }
  /// Host must verify explicit user consent, fresh authentication, local
  /// history preservation and revoke current leases. Booleans are fixture
  /// preconditions, not independent proof of native authorization.
  Future<CloudLifecycleIntent> begin({required Uint8List dek,required VaultAccountBinding account,
    required CloudNamespace scope,required CloudLifecycleAction action,
    required bool explicitApproval,required bool localHistoryPreserved})async{
    if(!explicitApproval||!localHistoryPreserved)throw const CloudLifecycleRejected();
    final current=await read(dek:dek,account:account,scope:scope);
    if(current!=null){
      if(current.action!=action)throw const CloudLifecycleRejected();return current;
    }
    final intent=CloudLifecycleIntent._(scope,newCloudId(),action);
    await _write(intentName,intent.toMap(),dek,account,scope);
    return (await read(dek:dek,account:account,scope:scope))!;
  }
  Map<String,Object> _expected(CloudLifecycleIntent i,String status)=>{'status':status,'request':i.requestId,
    'vault':i.scope.vaultId,'retiredEpoch':i.scope.epoch,'fencedEpoch':i.scope.epoch+1,'intent':i.wireIntent};
  bool _matches(Map<String,dynamic>? v,Map<String,Object> e)=>v!=null&&v.length==e.length&&e.entries.every((p)=>v[p.key]==p.value);
  /// Input must come from independently authenticated trusted service
  /// receipt, not UI or failed login. Local copies remain unchanged.
  Future<void> recordPurge({required Uint8List dek,required VaultAccountBinding account,
    required CloudNamespace scope,required Map<String,dynamic> verifiedReceipt})async{
    final i=await read(dek:dek,account:account,scope:scope);
    if(i==null||i.action==CloudLifecycleAction.disconnect||!_matches(verifiedReceipt,_expected(i,'purged')))throw const CloudLifecycleRejected();
    await _write(receiptName,_expected(i,'purged'),dek,account,scope);
  }
  Future<void> recordIdentityDeletion({required Uint8List dek,required VaultAccountBinding account,
    required CloudNamespace scope,required Map<String,dynamic> verifiedReceipt})async{
    final i=await read(dek:dek,account:account,scope:scope);
    if(i==null||i.action!=CloudLifecycleAction.account||
      !_matches(await _read(receiptName,dek,account,scope),_expected(i,'purged'))||
      !_matches(verifiedReceipt,_expected(i,'identity-deleted')))throw const CloudLifecycleRejected();
    await _write(identityName,_expected(i,'identity-deleted'),dek,account,scope);
  }
  Future<CloudLifecycleStatus?> status({required Uint8List dek,required VaultAccountBinding account,required CloudNamespace scope})async{
    final i=await read(dek:dek,account:account,scope:scope);
    if(i==null)return null;
    final purge=await _read(receiptName,dek,account,scope),identity=await _read(identityName,dek,account,scope);
    if(i.action==CloudLifecycleAction.disconnect){
      if(purge!=null||identity!=null)throw const CloudLifecycleRejected();
      return CloudLifecycleStatus.disconnected;
    }
    if(identity!=null){
      if(i.action!=CloudLifecycleAction.account||!_matches(purge,_expected(i,'purged'))||
        !_matches(identity,_expected(i,'identity-deleted')))throw const CloudLifecycleRejected();
      return CloudLifecycleStatus.identityDeleted;
    }
    if(purge!=null){
      if(!_matches(purge,_expected(i,'purged')))throw const CloudLifecycleRejected();
      return CloudLifecycleStatus.purged;
    }
    return CloudLifecycleStatus.pending;
  }
}
