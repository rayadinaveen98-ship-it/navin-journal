/// R07-E1: fictional-only device-local cloud recovery custody.
/// No network, UI, native lease issuance or automatic key export.
/// Caller holds exclusive unlocked vault lease and authenticates account.
/// Existing manual archives retain their own independent recovery keys.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'account_binding_store.dart';
import 'cloud_object_codec.dart';
import 'native_restore_publisher.dart';
import 'cloud_lifecycle_store.dart';

class CloudRecoveryRejected implements Exception {
  const CloudRecoveryRejected();
  @override String toString()=>'CloudRecoveryRejected';
}

void _wipe(List<int>? b){if(b!=null){try{b.fillRange(0,b.length,0);}on UnsupportedError{/* best effort */}}}
bool _same(List<int> a,List<int> b){
  if(a.length!=b.length)return false;
  var difference=0;
  for(var i=0;i<a.length;i++){difference|=a[i]^b[i];}
  return difference==0;
}

/// Owns a copy of the portable root. Destroy on lock/maintenance/sign-out.
/// Returned buffers and derived RecoveryKeys are separately caller-owned.
class CloudRecoveryMaterial {
  CloudRecoveryMaterial._(this.scope,this._root);
  final CloudNamespace scope;
  final Uint8List _root;
  bool _closed=false;
  Uint8List snapshot(){
    if(_closed)throw const CloudRecoveryRejected();
    return Uint8List.fromList(_root);
  }
  /// Existing V5 codec accepts a RecoveryKey. Derive a domain-specific
  /// backup root; neither the device DEK nor raw sync root is used as it.
  /// Each V5 archive still generates its own independent random salt.
  Future<RecoveryKey> backupKey()async{
    final copy=snapshot();
    List<int>? raw;
    try{
      final key=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
        secretKey:SecretKey(copy),nonce:ascii.encode('navin-journal|cloud|v1|'+scope.vaultId),
        info:ascii.encode('epoch:'+scope.epoch.toString()+'|backup-archive-v5'));
      raw=await key.extractBytes();
      if(_closed)throw const CloudRecoveryRejected();
      return RecoveryKey.fromBytes(raw);
    }finally{_wipe(raw);_wipe(copy);}
  }
  void destroy(){_closed=true;_wipe(_root);}
}

/// Write-once encrypted consent + recovery root record, bound to exact
/// device vault, linked account and cloud epoch via authenticated AAD.
/// No credential/token stored. A staged or ambiguous file blocks cloud
/// authorization only. Revocation/rotation/deletion need R07-F protocol.
/// This is NOT proof that a remote account is enrolled or that the user
/// actually retained an offline copy; host must obtain explicit consent.
class CloudRecoveryStore {
  CloudRecoveryStore(this.bindingStore);
  final AccountBindingStore bindingStore;
  static const filename='cloud-recovery-v1.enc';
  static const stageName='cloud-recovery-v1.stage';
  static const policyVersion=1;
  static const _size=60; // nonce 12 + root 32 + tag 16
  File get _file=>File(bindingStore.root.path+'/'+filename);
  File get _stage=>File(bindingStore.root.path+'/'+stageName);

  static Future<FileSystemEntityType> _type(String p)=>FileSystemEntity.type(p,followLinks:false);
  Future<void> _check(Uint8List dek,VaultAccountBinding account)async{
    if(dek.length!=32||await _type(bindingStore.root.path)!=FileSystemEntityType.directory||
      await _type(_stage.path)!=FileSystemEntityType.notFound)throw const CloudRecoveryRejected();
    if(await CloudLifecycleStore.blocksCloud(bindingStore.root))throw const CloudRecoveryRejected();
    final binding=await bindingStore.read(dek);
    if(binding==null||!binding.matches(account))throw const CloudRecoveryRejected();
  }
  List<int> _aad(VaultAccountBinding account,CloudNamespace scope)=>utf8.encode(jsonEncode({
    'format':'NJR-CLOUD-RECOVERY-1','policy':policyVersion,'localVault':bindingStore.vaultId,
    'account':account.toMap(),'scope':scope.toMap(),
  }));
  Future<Uint8List> _key(Uint8List dek)async{
    final copy=Uint8List.fromList(dek);
    List<int>? raw;
    try{
      final k=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
        secretKey:SecretKey(copy),nonce:ascii.encode(bindingStore.vaultId),
        info:ascii.encode('navin-journal|cloud-recovery-custody|v1'));
      raw=await k.extractBytes();return Uint8List.fromList(raw);
    }finally{_wipe(raw);_wipe(copy);}
  }
  Future<CloudRecoveryMaterial?> read({required Uint8List dek,required VaultAccountBinding account,
    required CloudNamespace scope})async{
    Uint8List? wrapping,wire;
    List<int>? clear;
    try{
      await _check(dek,account);
      final kind=await _type(_file.path);
      if(kind==FileSystemEntityType.notFound)return null;
      if(kind!=FileSystemEntityType.file||await _file.length()!=_size)throw const CloudRecoveryRejected();
      wire=await _file.readAsBytes();
      if(wire.length!=_size)throw const CloudRecoveryRejected();
      wrapping=await _key(dek);
      clear=await AesGcm.with256bits().decrypt(SecretBox(wire.sublist(12,44),
        nonce:wire.sublist(0,12),mac:Mac(wire.sublist(44))),secretKey:SecretKey(wrapping),
        aad:_aad(account,scope));
      if(clear.length!=32)throw const CloudRecoveryRejected();
      return CloudRecoveryMaterial._(scope,Uint8List.fromList(clear));
    }catch(_){throw const CloudRecoveryRejected();}
    finally{_wipe(clear);_wipe(wrapping);_wipe(wire);}
  }

  /// Initial enrollment only. The original random key and independently
  /// re-entered offline copy must match. Explicit consent must be obtained
  /// by the trusted caller, not inferred from Google sign-in.
  /// Existing record is never replaced, even if the supplied root differs.
  Future<void> enroll({required Uint8List dek,required VaultAccountBinding account,
    required CloudNamespace scope,required RecoveryKey generated,
    required RecoveryKey reentered,required bool explicitConsent,
    void Function(String)? injectFailure})async{
    Uint8List? first,second,wrapping,wire,verified;
    CloudRecoveryMaterial? current;
    try{
      if(!explicitConsent)throw const CloudRecoveryRejected();
      first=generated.snapshot();second=reentered.snapshot();
      if(!_same(first,second)||_same(first,dek))throw const CloudRecoveryRejected();
      current=await read(dek:dek,account:account,scope:scope);
      if(current!=null){
        verified=current.snapshot();
        if(!_same(first,verified))throw const CloudRecoveryRejected();
        return;
      }
      await _check(dek,account);
      wrapping=await _key(dek);
      final box=await AesGcm.with256bits().encrypt(first,secretKey:SecretKey(wrapping),aad:_aad(account,scope));
      wire=Uint8List.fromList([...box.nonce,...box.cipherText,...box.mac.bytes]);
      if(wire.length!=_size)throw const CloudRecoveryRejected();
      await _stage.create(exclusive:true);
      await _stage.writeAsBytes(wire,flush:true);
      injectFailure?.call('after_recovery_stage');
      await NativeRestorePublisher().publishMediaFile(staging:_stage,destination:_file);
      injectFailure?.call('after_recovery_publication');
      current=await read(dek:dek,account:account,scope:scope);
      if(current==null)throw const CloudRecoveryRejected();
      verified=current.snapshot();
      if(!_same(first,verified))throw const CloudRecoveryRejected();
    }catch(_){throw const CloudRecoveryRejected();}
    finally{current?.destroy();_wipe(first);_wipe(second);_wipe(wrapping);_wipe(wire);_wipe(verified);}
  }
}
