/// R07-B1: provider-neutral encrypted object protocol, fictional data only.
/// Transport receives opaque identifiers and ciphertext, never journal keys.
/// Caller must bind cloud vault ID and epoch to an authenticated account and
/// authoritative remote lifecycle. No transport, key custody or commit here.
library;
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

class CloudObjectRejected implements Exception{
  const CloudObjectRejected();
  @override String toString()=>'CloudObjectRejected';
}
bool _id(String x)=>x.length==32&&RegExp(r'^[a-f0-9]{32}$').hasMatch(x);
bool _digest(String x)=>x.length==64&&RegExp(r'^[a-f0-9]{64}$').hasMatch(x);
String _hex(List<int> x)=>x.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
Future<String> cloudCipherDigest(List<int> bytes)async=>_hex((await Sha256().hash(bytes)).bytes);
void _wipe(List<int>? x){if(x!=null){try{x.fillRange(0,x.length,0);}on UnsupportedError{/* best effort */}}}
bool _equal(String a,String b){
  if(a.length!=b.length)return false;
  var diff=0;for(var i=0;i<a.length;i++){diff|=a.codeUnitAt(i)^b.codeUnitAt(i);}return diff==0;
}
String newCloudId(){final rng=math.Random.secure();return _hex(List.generate(16,(_)=>rng.nextInt(256)));}

class CloudNamespace{
  CloudNamespace(this.vaultId,this.epoch){
    if(!_id(vaultId)||epoch<1||epoch>0x7fffffff)throw const CloudObjectRejected();
  }
  final String vaultId;
  final int epoch;
  Map<String,Object> toMap()=>{'vault':vaultId,'epoch':epoch};
}
/// This receipt must ultimately be carried by an authenticated remote
/// operation. A hash alone does not authenticate the server or freshness.
class CloudObjectRef{
  CloudObjectRef({required this.objectId,required this.manifestLength,required this.manifestDigest}){
    if(!_id(objectId)||manifestLength<29||manifestLength>CloudObjectCodec.maxManifestBytes||
      !_digest(manifestDigest))throw const CloudObjectRejected();
  }
  final String objectId,manifestDigest;
  final int manifestLength;
  Map<String,Object> toMap()=>{'object':objectId,'manifestLength':manifestLength,'manifestDigest':manifestDigest};
  factory CloudObjectRef.parse(Map<String,dynamic> m){
    if(m.length!=3)throw const CloudObjectRejected();
    return CloudObjectRef(objectId:m['object'] as String,manifestLength:m['manifestLength'] as int,
      manifestDigest:m['manifestDigest'] as String);
  }
}
/// Opaque relative keys; backend must independently enforce ownership and
/// epoch, write-once upload, receipt and quota. No public bucket URLs.
typedef CloudCipherWrite=Future<void> Function(String key,Uint8List bytes);
typedef CloudCipherRead=Future<Uint8List> Function(String key,int exactLength);
typedef CloudPlainRead=Future<Uint8List> Function(int maximum);
typedef CloudPlainWrite=Future<void> Function(Uint8List bytes);

class CloudObjectCodec{
  static const maxPartBytes=4*1024*1024;
  static const plainPartBytes=maxPartBytes-28;
  static const maxPlainBytes=50*1024*1024;
  static const maxManifestBytes=8192;
  final _cipher=AesGcm.with256bits();

  static String manifestPath(CloudNamespace ns,String id){
    if(!_id(id))throw const CloudObjectRejected();
    return 'v1/'+ns.vaultId+'/'+ns.epoch.toString()+'/'+id+'/manifest';
  }
  static String partPath(CloudNamespace ns,String id,int index){
    if(!_id(id)||index<0||index>=(maxPlainBytes+plainPartBytes-1)~/plainPartBytes){
      throw const CloudObjectRejected();
    }
    return 'v1/'+ns.vaultId+'/'+ns.epoch.toString()+'/'+id+'/part-'+index.toString().padLeft(3,'0');
  }
  static Future<Uint8List> _key(Uint8List root,CloudNamespace ns,String id,String purpose)async{
    if(root.length!=32||!_id(id))throw const CloudObjectRejected();
    final owned=Uint8List.fromList(root);
    try{
      final derived=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
        secretKey:SecretKey(owned),nonce:ascii.encode('navin-journal|cloud|v1|'+ns.vaultId),
        info:ascii.encode('epoch:'+ns.epoch.toString()+'|object:'+id+'|'+purpose));
      return Uint8List.fromList(await derived.extractBytes());
    }finally{_wipe(owned);}
  }
  static List<int> _aad(CloudNamespace ns,String id,String domain,[int? index,int? total,int? length])=>
    utf8.encode(jsonEncode({'format':'NJR-CLOUD-OBJECT-1',...ns.toMap(),'object':id,
      'domain':domain,'index':index,'total':total,'length':length}));
  Future<Uint8List> _seal(Uint8List bytes,Uint8List key,List<int> aad)async{
    final box=await _cipher.encrypt(bytes,secretKey:SecretKey(key),aad:aad);
    if(box.nonce.length!=12||box.mac.bytes.length!=16||box.cipherText.length!=bytes.length){
      throw const CloudObjectRejected();
    }
    return Uint8List.fromList([...box.nonce,...box.cipherText,...box.mac.bytes]);
  }
  Future<Uint8List> _open(Uint8List bytes,Uint8List key,List<int> aad)async{
    if(bytes.length<29)throw const CloudObjectRejected();
    final plain=await _cipher.decrypt(SecretBox(
      Uint8List.sublistView(bytes,12,bytes.length-16),
      nonce:Uint8List.sublistView(bytes,0,12),mac:Mac(Uint8List.sublistView(bytes,bytes.length-16))),
      secretKey:SecretKey(key),aad:aad);
    try{return Uint8List.fromList(plain);}finally{_wipe(plain);}
  }
  Future<Uint8List> _exact(CloudPlainRead read,int count)async{
    final out=Uint8List(count);
    var offset=0;
    try{
      while(offset<count){
        final n=math.min(256*1024,count-offset);
        final part=await read(n);
        try{
          if(part.isEmpty||part.length>n)throw const CloudObjectRejected();
          out.setRange(offset,offset+part.length,part);offset+=part.length;
        }finally{_wipe(part);}
      }
      return out;
    }catch(_){_wipe(out);rethrow;}
  }

  /// Each invocation needs a newly generated ID. Never retry encryption
  /// under an old ID: durable queue must replay the exact staged ciphertext.
  /// write must finish consuming each buffer before returning. Manifest is
  /// written last; no remote commit until independent readback verification.
  Future<CloudObjectRef> stage({required CloudNamespace namespace,
    required String objectId,required Uint8List recoverySecret,required int length,
    required CloudPlainRead read,required CloudCipherWrite write})async{
    if(length<1||length>maxPlainBytes||!_id(objectId)||recoverySecret.length!=32){
      throw const CloudObjectRejected();
    }
    Uint8List? partKey,manifestKey;
    try{
      final pk=await _key(recoverySecret,namespace,objectId,'part');partKey=pk;
      final mk=await _key(recoverySecret,namespace,objectId,'manifest');manifestKey=mk;
      final rows=<Map<String,Object>>[];
      final count=(length+plainPartBytes-1)~/plainPartBytes;
      for(var i=0;i<count;i++){
        final size=math.min(plainPartBytes,length-i*plainPartBytes);
        final plain=await _exact(read,size);
        try{
          final sealed=await _seal(plain,pk,_aad(namespace,objectId,'part',i,length,size));
          final digest=await cloudCipherDigest(sealed);
          await write(partPath(namespace,objectId,i),sealed);
          rows.add({'index':i,'length':sealed.length,'sha256':digest});
        }finally{_wipe(plain);}
      }
      final extra=await read(1);
      try{if(extra.isNotEmpty)throw const CloudObjectRejected();}finally{_wipe(extra);}
      final clear=Uint8List.fromList(utf8.encode(jsonEncode({'format':'NJR-CLOUD-OBJECT-1',
        ...namespace.toMap(),'object':objectId,'length':length,'parts':rows})));
      try{
        final sealed=await _seal(clear,mk,_aad(namespace,objectId,'manifest'));
        if(sealed.length>maxManifestBytes)throw const CloudObjectRejected();
        final ref=CloudObjectRef(objectId:objectId,manifestLength:sealed.length,
          manifestDigest:await cloudCipherDigest(sealed));
        await write(manifestPath(namespace,objectId),sealed);
        return ref;
      }finally{_wipe(clear);}
    }catch(_){throw const CloudObjectRejected();}
    finally{_wipe(partKey);_wipe(manifestKey);}
  }

  /// Verify exact manifest receipt, namespace, ordered parts, AEAD and sizes.
  /// read must enforce exactLength as a hard download bound before allocating.
  /// Sink is provisional: never publish plaintext until the entire call
  /// succeeds. No claim about remote commit freshness or rollback protection.
  Future<int> verify({required CloudNamespace namespace,required CloudObjectRef reference,
    required Uint8List recoverySecret,required CloudCipherRead read,CloudPlainWrite? sink})async{
    Uint8List? partKey,manifestKey,manifest;
    try{
      final id=reference.objectId;
      final pk=await _key(recoverySecret,namespace,id,'part');partKey=pk;
      final mk=await _key(recoverySecret,namespace,id,'manifest');manifestKey=mk;
      final encrypted=await read(manifestPath(namespace,id),reference.manifestLength);
      if(encrypted.length!=reference.manifestLength||
        !_equal(await cloudCipherDigest(encrypted),reference.manifestDigest)){
        throw const CloudObjectRejected();
      }
      final clear=await _open(encrypted,mk,_aad(namespace,id,'manifest'));manifest=clear;
      final json=utf8.decode(clear),m=jsonDecode(json) as Map<String,dynamic>;
      if(jsonEncode(m)!=json||m.length!=6||m['format']!='NJR-CLOUD-OBJECT-1'||
        m['vault']!=namespace.vaultId||m['epoch']!=namespace.epoch||m['object']!=id||
        m['length'] is! int||m['parts'] is! List)throw const CloudObjectRejected();
      final length=m['length'] as int,parts=m['parts'] as List;
      if(length<1||length>maxPlainBytes||parts.length!=(length+plainPartBytes-1)~/plainPartBytes){
        throw const CloudObjectRejected();
      }
      for(var i=0;i<parts.length;i++){
        final row=parts[i] as Map;
        final size=math.min(plainPartBytes,length-i*plainPartBytes);
        final digest=row['sha256'];
        if(row.length!=3||row['index']!=i||row['length']!=size+28||
          digest is! String||!_digest(digest))throw const CloudObjectRejected();
        final bytes=await read(partPath(namespace,id,i),size+28);
        if(bytes.length!=size+28||!_equal(await cloudCipherDigest(bytes),digest)){
          throw const CloudObjectRejected();
        }
        final plain=await _open(bytes,pk,_aad(namespace,id,'part',i,length,size));
        try{
          if(plain.length!=size)throw const CloudObjectRejected();
          if(sink!=null)await sink(plain);
        }finally{_wipe(plain);}
      }
      return length;
    }catch(_){throw const CloudObjectRejected();}
    finally{_wipe(partKey);_wipe(manifestKey);_wipe(manifest);}
  }
}
