/// R05-A isolated QA primitive. Not an active vault, archive, importer or
/// publication protocol. Call only with a dedicated, domain-separated 256-bit
/// media key; never pass a database key, recovery key or Google credential.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

typedef MediaRead = Future<Uint8List> Function(int maximum);
typedef MediaWrite = Future<void> Function(Uint8List bytes);

class MediaCodecRejected implements Exception {
  const MediaCodecRejected();
  @override String toString() => 'MediaCodecRejected';
}

/// Strict, externally authenticated manifest identity. Bind the entry and
/// attachment IDs as AAD so a valid blob cannot be swapped between records.
/// Vault identity is separated by its dedicated media key.
class MediaBlobIdentity {
  MediaBlobIdentity({required this.entryId,required this.attachmentId,
    required this.plaintextLength}) {
    final id=RegExp(r'^[0-9a-f]{32}$');
    if(!id.hasMatch(entryId)||!id.hasMatch(attachmentId)||
      plaintextLength<1||plaintextLength>ChunkedMediaCodec.maxPlaintextBytes) {
      throw const MediaCodecRejected();
    }
  }
  final String entryId,attachmentId;
  final int plaintextLength;
  int get chunkCount => (plaintextLength+ChunkedMediaCodec.chunkBytes-1)~/
    ChunkedMediaCodec.chunkBytes;
  int get encodedLength => ChunkedMediaCodec.headerBytes+plaintextLength+
    chunkCount*ChunkedMediaCodec.recordOverhead;
}

/// Binary NJRMEDIA1 format: fixed header (9 ASCII bytes magic + uint32 BE
/// plaintext length + 16 random blob-generation bytes), then each record
/// [12-byte nonce | ciphertext of expected chunk length | 16-byte tag].
/// AAD binds the full header, external entry/attachment IDs and index/length.
/// Each encryption has a new blob generation and library-generated nonce.
/// No unauthenticated plaintext staging, base64 or whole-file allocations.
///
/// Read callback must return 0..maximum bytes (empty means EOF), owned by
/// caller of read; writer must finish consuming/copying before completion.
/// Decryption delivers only authenticated chunks, but whole-object completion
/// is NOT established until final EOF check. Destination must remain
/// quarantined / transactional until success. No automatic publication.
class ChunkedMediaCodec {
  static const maxPlaintextBytes=50*1024*1024;
  static const chunkBytes=256*1024;
  static const headerBytes=29;
  static const recordOverhead=28;
  static final _magic=ascii.encode('NJRMEDIA1');
  final _cipher=AesGcm.with256bits();

  static Uint8List _number(int value){
    final data=ByteData(4)..setUint32(0,value,Endian.big);
    return data.buffer.asUint8List();
  }
  static Uint8List _header(MediaBlobIdentity identity){
    final rng=math.Random.secure();
    return Uint8List.fromList([..._magic,..._number(identity.plaintextLength),
      for(var i=0;i<16;i++)rng.nextInt(256)]);
  }
  static bool _matchesHeader(Uint8List header,MediaBlobIdentity identity){
    if(header.length!=headerBytes)return false;
    for(var i=0;i<_magic.length;i++){if(header[i]!=_magic[i])return false;}
    return ByteData.sublistView(header,9,13).getUint32(0,Endian.big)==identity.plaintextLength;
  }
  static Uint8List _aad(Uint8List header,MediaBlobIdentity id,int index,int size)=>
    Uint8List.fromList([...ascii.encode('navin-journal|media-chunk|v1|'),
      ...header,...ascii.encode(id.entryId),...ascii.encode(id.attachmentId),
      ..._number(index),..._number(size)]);

  static void _wipe(List<int> value){
    try{value.fillRange(0,value.length,0);}on UnsupportedError{/* best effort */}
  }

  /// Exact-length assembly tolerates short reads; never requests >chunkBytes.
  static Future<Uint8List> _exact(MediaRead read,int size) async{
    if(size<1||size>chunkBytes)throw const MediaCodecRejected();
    final result=Uint8List(size);
    var offset=0;
    try{
      while(offset<size){
        final part=await read(size-offset);
        try{
          if(part.isEmpty||part.length>size-offset)throw const MediaCodecRejected();
          result.setRange(offset,offset+part.length,part);
          offset+=part.length;
        }finally{_wipe(part);}
      }
      return result;
    }catch(_){_wipe(result);rethrow;}
  }
  static Future<void> _eof(MediaRead read) async{
    final extra=await read(1);
    try{if(extra.isNotEmpty)throw const MediaCodecRejected();}
    finally{_wipe(extra);}
  }

  Future<void> encrypt({required MediaBlobIdentity identity,
    required Uint8List mediaKey,required MediaRead read,required MediaWrite write}) async {
    if(mediaKey.length!=32)throw const MediaCodecRejected();
    final owned=Uint8List.fromList(mediaKey);
    final key=SecretKey(owned);
    try{
      final header=_header(identity);
      await write(Uint8List.fromList(header));
      var remaining=identity.plaintextLength;
      for(var index=0;index<identity.chunkCount;index++){
        final length=math.min(remaining,chunkBytes);
        final plain=await _exact(read,length);
        try{
          final box=await _cipher.encrypt(plain,secretKey:key,
            aad:_aad(header,identity,index,length));
          if(box.nonce.length!=12||box.mac.bytes.length!=16||
            box.cipherText.length!=length)throw const MediaCodecRejected();
          await write(Uint8List.fromList(box.nonce));
          await write(Uint8List.fromList(box.cipherText));
          await write(Uint8List.fromList(box.mac.bytes));
          remaining-=length;
        }finally{_wipe(plain);}
      }
      if(remaining!=0)throw const MediaCodecRejected();
      await _eof(read);
    }catch(_){throw const MediaCodecRejected();}
    finally{_wipe(owned);}
  }

  Future<void> decrypt({required MediaBlobIdentity identity,
    required Uint8List mediaKey,required MediaRead read,required MediaWrite write}) async{
    if(mediaKey.length!=32)throw const MediaCodecRejected();
    final owned=Uint8List.fromList(mediaKey);
    final key=SecretKey(owned);
    try{
      final header=await _exact(read,headerBytes);
      if(!_matchesHeader(header,identity))throw const MediaCodecRejected();
      var remaining=identity.plaintextLength;
      for(var index=0;index<identity.chunkCount;index++){
        final length=math.min(remaining,chunkBytes);
        final nonce=await _exact(read,12);
        final encrypted=await _exact(read,length);
        final tag=await _exact(read,16);
        List<int>? plain;
        Uint8List? output;
        try{
          plain=await _cipher.decrypt(SecretBox(encrypted,nonce:nonce,mac:Mac(tag)),
            secretKey:key,aad:_aad(header,identity,index,length));
          if(plain.length!=length)throw const MediaCodecRejected();
          output=Uint8List.fromList(plain);
          await write(output);
          remaining-=length;
        }finally{
          if(plain!=null)_wipe(plain);
          if(output!=null)_wipe(output);
        }
      }
      if(remaining!=0)throw const MediaCodecRejected();
      await _eof(read);
    }catch(_){throw const MediaCodecRejected();}
    finally{_wipe(owned);}
  }

  /// Incremental fixture restore primitive. A new generation per file;
  /// caller must write each index exactly once in order and verify the
  /// complete result before registering it in the catalog.
  Uint8List newRecordHeader(MediaBlobIdentity identity)=>_header(identity);
  Future<Uint8List> encryptRecord({required MediaBlobIdentity identity,
    required Uint8List mediaKey,required Uint8List header,required int index,
    required Uint8List plaintext})async{
    if(mediaKey.length!=32||!_matchesHeader(header,identity)||
      index<0||index>=identity.chunkCount)throw const MediaCodecRejected();
    final length=math.min(chunkBytes,identity.plaintextLength-index*chunkBytes);
    if(plaintext.length!=length)throw const MediaCodecRejected();
    final owned=Uint8List.fromList(mediaKey);
    try{
      final box=await _cipher.encrypt(plaintext,secretKey:SecretKey(owned),
        aad:_aad(header,identity,index,length));
      if(box.nonce.length!=12||box.mac.bytes.length!=16||box.cipherText.length!=length){
        throw const MediaCodecRejected();
      }
      return Uint8List.fromList([...box.nonce,...box.cipherText,...box.mac.bytes]);
    }catch(_){throw const MediaCodecRejected();}
    finally{_wipe(owned);}
  }

  /// Authenticate one complete encrypted record from a previously pinned
  /// header/generation. This alone is NOT proof of whole-object integrity.
  /// Callers must first verify full ciphertext against the authoritative
  /// manifest and pin record digests. Returned plaintext is caller-owned.
  Future<Uint8List> decryptRecord({required MediaBlobIdentity identity,
    required Uint8List mediaKey,required Uint8List header,required int index,
    required Uint8List record}) async{
    if(mediaKey.length!=32||!_matchesHeader(header,identity)||
      index<0||index>=identity.chunkCount)throw const MediaCodecRejected();
    final length=math.min(chunkBytes,identity.plaintextLength-index*chunkBytes);
    if(record.length!=length+recordOverhead)throw const MediaCodecRejected();
    final owned=Uint8List.fromList(mediaKey);
    List<int>? plain;
    try{
      plain=await _cipher.decrypt(SecretBox(
        Uint8List.sublistView(record,12,12+length),
        nonce:Uint8List.sublistView(record,0,12),
        mac:Mac(Uint8List.sublistView(record,12+length))),
        secretKey:SecretKey(owned),aad:_aad(header,identity,index,length));
      if(plain.length!=length)throw const MediaCodecRejected();
      return Uint8List.fromList(plain);
    }catch(_){throw const MediaCodecRejected();}
    finally{_wipe(owned);if(plain!=null)_wipe(plain);}
  }

  /// A complete pass with no plaintext retention by the sink. Only use to
  /// authenticate an immutable candidate; do not infer atomicity or fsync.
  Future<void> verify({required MediaBlobIdentity identity,
    required Uint8List mediaKey,required MediaRead read})=>
    decrypt(identity:identity,mediaKey:mediaKey,read:read,write:(_)async{});
}
