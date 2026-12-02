/// QA-only device-local account binding. Not a cloud authorization or
/// portable archive record. Caller owns the exclusive vault root lease.
library;
import 'dart:io';
import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'native_restore_publisher.dart';

class VaultAccountBinding {
  VaultAccountBinding({required this.project,required this.uid,required this.subject}){
    if(!RegExp(r'^[a-z][a-z0-9-]{4,29}$').hasMatch(project)||
      uid.isEmpty||uid.length>128||subject.isEmpty||subject.length>255||
      (uid+subject).runes.any((r)=>r<33||r==127))throw StateError('Invalid binding');
  }
  final String project,uid,subject;
  Map<String,String> toMap()=>{'project':project,'uid':uid,'subject':subject};
  bool matches(VaultAccountBinding other)=>project==other.project&&uid==other.uid&&subject==other.subject;
  factory VaultAccountBinding.parse(Map<String,dynamic> m){
    if(m.length!=3)throw StateError('Invalid binding');
    return VaultAccountBinding(project:m['project'] as String,uid:m['uid'] as String,subject:m['subject'] as String);
  }
}
class AccountBindingStore {
  AccountBindingStore(this.root,this.vaultId){
    if(!RegExp(r'^[0-9a-f]{32}$').hasMatch(vaultId))throw StateError('Invalid vault');
  }
  final Directory root;
  final String vaultId;
  static const filename='account-binding-v1.enc',stageName='account-binding-v1.stage';
  File get _file=>File(root.path+'/'+filename);
  File get _stage=>File(root.path+'/'+stageName);
  static Future<FileSystemEntityType> _type(File f)=>FileSystemEntity.type(f.path,followLinks:false);
  List<int> get _aad=>ascii.encode('navin-journal|account-binding|v1|'+vaultId);
  Future<Uint8List> _key(Uint8List dek)async{
    if(dek.length!=32)throw StateError('Invalid key');
    final key=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
      secretKey:SecretKey(dek),nonce:ascii.encode(vaultId),info:ascii.encode('navin-journal|account-binding|v1'));
    return Uint8List.fromList(await key.extractBytes());
  }
  Future<VaultAccountBinding?> read(Uint8List dek)async{
    // An uncertain stage blocks account operations, not offline writing.
    if(await _type(_stage)!=FileSystemEntityType.notFound)throw StateError('Binding requires reconciliation');
    final kind=await _type(_file);
    if(kind==FileSystemEntityType.notFound)return null;
    if(kind!=FileSystemEntityType.file||await _file.length()<29||await _file.length()>4096)throw StateError('Binding unavailable');
    final bytes=await _file.readAsBytes(),key=await _key(dek);
    List<int>? plain;
    try{
      plain=await AesGcm.with256bits().decrypt(SecretBox(bytes.sublist(12,bytes.length-16),
        nonce:bytes.sublist(0,12),mac:Mac(bytes.sublist(bytes.length-16))),secretKey:SecretKey(key),aad:_aad);
      return VaultAccountBinding.parse(jsonDecode(utf8.decode(plain)) as Map<String,dynamic>);
    }finally{key.fillRange(0,key.length,0);plain?.fillRange(0,plain.length,0);}
  }
  /// Write-once until an explicit cloud detach protocol is approved.
  /// Signing out does not remove binding, and another identity cannot replace it.
  Future<void> bind(Uint8List dek,VaultAccountBinding desired)async{
    final current=await read(dek);
    if(current!=null){
      if(!current.matches(desired))throw StateError('Different account already linked');
      return;
    }
    final key=await _key(dek),plain=Uint8List.fromList(utf8.encode(jsonEncode(desired.toMap())));
    try{
      final box=await AesGcm.with256bits().encrypt(plain,secretKey:SecretKey(key),aad:_aad);
      await _stage.create(exclusive:true);
      await _stage.writeAsBytes([...box.nonce,...box.cipherText,...box.mac.bytes],flush:true);
      await NativeRestorePublisher().publishMediaFile(staging:_stage,destination:_file);
      final confirmed=await read(dek);
      if(confirmed==null||!confirmed.matches(desired))throw StateError('Binding not confirmed');
    }finally{key.fillRange(0,key.length,0);plain.fillRange(0,plain.length,0);}
  }
}
