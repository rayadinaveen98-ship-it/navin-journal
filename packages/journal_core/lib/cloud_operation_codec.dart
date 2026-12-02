/// R07-B2 immutable remote operation. Routing metadata is opaque IDs,
/// epoch and expected revision; mutation details are encrypted. A provider
/// must enforce ownership/CAS/epoch and object upload receipts separately.
library;
import 'dart:convert';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'cloud_object_codec.dart';

class CloudOperationRejected implements Exception{
  const CloudOperationRejected();
  @override String toString()=>'CloudOperationRejected';
}
bool _id(String s)=>s.length==32&&RegExp(r'^[0-9a-f]{32}$').hasMatch(s);
bool cloudDigestValid(String s)=>s.length==64&&RegExp(r'^[0-9a-f]{64}$').hasMatch(s);
void _wipe(List<int>? b){if(b!=null){try{b.fillRange(0,b.length,0);}on UnsupportedError{/* best effort */}}}

/// The server may see opaque target IDs, object references, operation IDs,
/// epoch and revision numbers. Never use journal names or local entry IDs
/// directly as routing identifiers; host mapping is a later integration.
class CloudOperationHeader{
  CloudOperationHeader({required this.namespace,required this.operationId,
    required this.targetId,required this.expectedRevision,required List<CloudObjectRef> objects}):
    objects=List.unmodifiable(objects){
    if(!_id(operationId)||!_id(targetId)||expectedRevision<0||
      expectedRevision>=0x7fffffff||objects.length>32||
      objects.map((r)=>r.objectId).toSet().length!=objects.length){
      throw const CloudOperationRejected();
    }
    for(var i=1;i<objects.length;i++){
      if(objects[i-1].objectId.compareTo(objects[i].objectId)>=0)throw const CloudOperationRejected();
    }
  }
  final CloudNamespace namespace;
  final String operationId,targetId;
  final int expectedRevision;
  final List<CloudObjectRef> objects;
  Map<String,Object> toMap()=>{'format':'NJR-CLOUD-OP-1',...namespace.toMap(),
    'operation':operationId,'target':targetId,'base':expectedRevision,
    'objects':objects.map((r)=>r.toMap()).toList()};
  factory CloudOperationHeader.parse(Map<String,dynamic> m){
    if(m.length!=7||m['format']!='NJR-CLOUD-OP-1'||m['objects'] is! List||
      (m['objects'] as List).length>32)throw const CloudOperationRejected();
    final h=CloudOperationHeader(namespace:CloudNamespace(m['vault'] as String,m['epoch'] as int),
      operationId:m['operation'] as String,targetId:m['target'] as String,
      expectedRevision:m['base'] as int,objects:(m['objects'] as List)
        .map((r)=>CloudObjectRef.parse(Map<String,dynamic>.from(r as Map))).toList());
    return h;
  }
}

class SealedCloudOperation{
  SealedCloudOperation._(this.header,this._bytes,this.digest);
  final CloudOperationHeader header;
  final Uint8List _bytes;
  final String digest;
  Uint8List get bytes=>Uint8List.fromList(_bytes);
  Map<String,Object> toMap()=>{'header':header.toMap(),'ciphertext':base64Encode(_bytes),'sha256':digest};
}

class CloudOperationCodec{
  static const maxPlainBytes=256*1024;
  static const maxWireBytes=400*1024;
  final _cipher=AesGcm.with256bits();
  List<int> _aad(CloudOperationHeader h)=>utf8.encode(jsonEncode(h.toMap()));
  Future<Uint8List> _key(Uint8List secret,CloudOperationHeader h)async{
    if(secret.length!=32)throw const CloudOperationRejected();
    final copy=Uint8List.fromList(secret);
    try{
      final k=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
        secretKey:SecretKey(copy),nonce:ascii.encode('navin-journal|cloud|v1|'+h.namespace.vaultId),
        info:ascii.encode('epoch:'+h.namespace.epoch.toString()+'|operation:'+h.operationId));
      return Uint8List.fromList(await k.extractBytes());
    }finally{_wipe(copy);}
  }
  Future<String> _digest(CloudOperationHeader h,List<int> bytes)=>
    cloudCipherDigest([..._aad(h),0,...bytes]);
  /// One new operation ID per acknowledged local mutation. Persist sealed
  /// bytes before dispatch; retries use those bytes, not a fresh encryption.
  Future<SealedCloudOperation> seal(CloudOperationHeader header,Uint8List secret,Uint8List payload)async{
    if(payload.isEmpty||payload.length>maxPlainBytes)throw const CloudOperationRejected();
    final key=await _key(secret,header),plain=Uint8List.fromList(payload);
    try{
      final box=await _cipher.encrypt(plain,secretKey:SecretKey(key),aad:_aad(header));
      if(box.nonce.length!=12||box.mac.bytes.length!=16||box.cipherText.length!=plain.length){
        throw const CloudOperationRejected();
      }
      final bytes=Uint8List.fromList([...box.nonce,...box.cipherText,...box.mac.bytes]);
      return SealedCloudOperation._(header,bytes,await _digest(header,bytes));
    }finally{_wipe(key);_wipe(plain);}
  }
  /// Structural and digest validation only; callers must authenticate AEAD
  /// before treating contents as a trusted journal operation.
  Future<SealedCloudOperation> parse(Map<String,dynamic> m)async{
    try{
      if(m.length!=3||m['ciphertext'] is! String||
        (m['ciphertext'] as String).length>maxWireBytes||m['sha256'] is! String||
        !cloudDigestValid(m['sha256'] as String))throw const CloudOperationRejected();
      final header=CloudOperationHeader.parse(Map<String,dynamic>.from(m['header'] as Map));
      final bytes=base64Decode(m['ciphertext'] as String);
      if(bytes.length<29||bytes.length>maxPlainBytes+28||
        await _digest(header,bytes)!=m['sha256'])throw const CloudOperationRejected();
      return SealedCloudOperation._(header,bytes,m['sha256'] as String);
    }catch(_){throw const CloudOperationRejected();}
  }
  Future<Uint8List> open(SealedCloudOperation op,Uint8List secret,CloudNamespace expected)async{
    if(op.header.namespace.vaultId!=expected.vaultId||op.header.namespace.epoch!=expected.epoch){
      throw const CloudOperationRejected();
    }
    final key=await _key(secret,op.header);
    List<int>? plain;
    try{
      final bytes=op._bytes;
      if(await _digest(op.header,bytes)!=op.digest)throw const CloudOperationRejected();
      plain=await _cipher.decrypt(SecretBox(bytes.sublist(12,bytes.length-16),
        nonce:bytes.sublist(0,12),mac:Mac(bytes.sublist(bytes.length-16))),
        secretKey:SecretKey(key),aad:_aad(op.header));
      return Uint8List.fromList(plain);
    }catch(_){throw const CloudOperationRejected();}
    finally{_wipe(key);_wipe(plain);}
  }
}
