/// R05-B isolated filesystem/manifest foundation. No active schema upgrade,
/// catalog commit, native importer or cloud integration. The owning worker
/// MUST hold the exclusive vault lease throughout each operation.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'chunked_media_codec.dart';
import 'native_restore_publisher.dart';

class MediaStoreRejected implements Exception {
  const MediaStoreRejected();
  @override String toString()=> 'MediaStoreRejected';
}

String _hex(List<int> bytes)=>bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();
bool _id(String s)=>RegExp(r'^[0-9a-f]{32}$').hasMatch(s)&&s.length==32;
bool _digest(String s)=>RegExp(r'^[0-9a-f]{64}$').hasMatch(s)&&s.length==64;
bool _equal(String a,String b){
  if(a.length!=b.length)return false;
  var diff=0;
  for(var i=0;i<a.length;i++){diff|=a.codeUnitAt(i)^b.codeUnitAt(i);}
  return diff==0;
}

/// Domain-separated HKDF-SHA256 outputs. Vault ID must come from verified
/// key envelope, not a caller-supplied account name or untrusted file.
class MediaVaultKeys {
  MediaVaultKeys._(this._blob,this._manifest);
  final Uint8List _blob,_manifest;
  bool _destroyed=false;
  static Future<MediaVaultKeys> derive(Uint8List vaultDek,String vaultId) async{
    if(vaultDek.length!=32||!_id(vaultId))throw const MediaStoreRejected();
    final owned=Uint8List.fromList(vaultDek);
    final hkdf=Hkdf(hmac:Hmac.sha256(),outputLength:32);
    Future<Uint8List> one(String purpose) async {
      final key=await hkdf.deriveKey(secretKey:SecretKey(owned),
        nonce:ascii.encode('navin-journal|media-vault|v1|'+vaultId),
        info:ascii.encode('navin-journal|media|'+purpose+'|v1'));
      return Uint8List.fromList(await key.extractBytes());
    }
    Uint8List? blob;
    try{blob=await one('blob');return MediaVaultKeys._(blob,await one('manifest'));}
    catch(_){blob?.fillRange(0,blob.length,0);rethrow;}
    finally{owned.fillRange(0,owned.length,0);}
  }
  Uint8List _blobCopy(){
    if(_destroyed)throw const MediaStoreRejected();
    return Uint8List.fromList(_blob);
  }
  Future<String> _sign(List<int> data) async{
    if(_destroyed)throw const MediaStoreRejected();
    final copy=Uint8List.fromList(_manifest);
    try{return _hex((await Hmac.sha256().calculateMac(data,secretKey:SecretKey(copy))).bytes);}
    finally{copy.fillRange(0,copy.length,0);}
  }
  void destroy(){
    _destroyed=true;_blob.fillRange(0,_blob.length,0);_manifest.fillRange(0,_manifest.length,0);
  }
}

/// Manifest binds record identity, name/MIME, exact size and SHA-256 of
/// the entire immutable encrypted file. HMAC does not prove freshness of
/// an entire older catalog; future authoritative DB CAS owns that policy.
class MediaFileManifest {
  MediaFileManifest._({required this.identity,required this.name,required this.mime,
    required this.cipherSha256,required this.mac});
  final MediaBlobIdentity identity;
  final String name,mime,cipherSha256,mac;
  static const format='NJR-MEDIA-MANIFEST-1';
  static const allowedMime={'image/jpeg','image/png','audio/mpeg','audio/mp4',
    'audio/wav','audio/x-wav','audio/ogg','audio/aac'};
  static void validateLabel(String name,String mime){
    if(!allowedMime.contains(mime)||name.trim().isEmpty||name=='.'||name=='..'||
      name.contains('/')||name.contains('\\')||name.runes.length>160||
      name.runes.any((r)=>r<32||r==127))throw const MediaStoreRejected();
  }
  static Map<String,Object> _payload(MediaBlobIdentity id,String name,String mime,String digest)=>
    {'format':format,'entryId':id.entryId,'attachmentId':id.attachmentId,
      'length':id.plaintextLength,'name':name,'mime':mime,'cipherSha256':digest};
  Map<String,Object> toMap()=>{..._payload(identity,name,mime,cipherSha256),'mac':mac};

  static Future<MediaFileManifest> _create(MediaVaultKeys keys,MediaBlobIdentity id,
    String name,String mime,String digest) async{
    validateLabel(name,mime);
    if(!_digest(digest))throw const MediaStoreRejected();
    final mac=await keys._sign(utf8.encode(jsonEncode(_payload(id,name,mime,digest))));
    return MediaFileManifest._(identity:id,name:name,mime:mime,cipherSha256:digest,mac:mac);
  }
  /// Restore a retired identity WITHOUT resurrecting its ciphertext.
  /// Only an authenticated retired archive record may use this sentinel;
  /// it must never be inserted as a live manifest.
  static Future<MediaFileManifest> restoredRetiredFixture(MediaVaultKeys keys,
    MediaBlobIdentity id,String name,String mime)=>
    _create(keys,id,name,mime,List.filled(64,'0').join());

  static Future<MediaFileManifest> authenticate(Map<String,Object?> raw,MediaVaultKeys keys)async{
    // Freeze small primitive map before any asynchronous operation.
    final map=Map<String,Object?>.of(raw);
    try{
      if(map.length!=8||map['format']!=format)throw const MediaStoreRejected();
      final id=MediaBlobIdentity(entryId:map['entryId'] as String,
        attachmentId:map['attachmentId'] as String,plaintextLength:map['length'] as int);
      final name=map['name'] as String,mime=map['mime'] as String,
        digest=map['cipherSha256'] as String,mac=map['mac'] as String;
      if(!_digest(mac))throw const MediaStoreRejected();
      final expected=await _create(keys,id,name,mime,digest);
      if(!_equal(expected.mac,mac))throw const MediaStoreRejected();
      return expected;
    }catch(_){throw const MediaStoreRejected();}
  }
}

/// Private, already-created media directory; no symlink following for leaf
/// paths under the cooperative exclusive vault lease. Never use untrusted
/// external/shared directories. No concurrent writer outside that lease.
class EncryptedMediaStore {
  EncryptedMediaStore({required Directory root,required this.keys,
    this.injectFailure}):root=root.absolute;
  final Directory root;
  final MediaVaultKeys keys;
  final void Function(String checkpoint)? injectFailure;
  bool _busy=false;
  String _path(String name)=>root.path+Platform.pathSeparator+name;
  File _file(MediaBlobIdentity id)=>File(_path(id.attachmentId+'.njm'));
  Future<void> _checkRoot()async{
    if(await FileSystemEntity.type(root.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const MediaStoreRejected();
    }
  }
  Future<T> _exclusive<T>(Future<T> Function() action)async{
    if(_busy)throw const MediaStoreRejected();
    _busy=true;
    try{await _checkRoot();return await action();}
    finally{_busy=false;}
  }

  // Verify authenticated chunks AND complete ciphertext digest from the
  // same open file handle. No plaintext destination or unbounded buffer.
  Future<String> _verify(File file,MediaBlobIdentity id,{String? legacyPlainSha256,MediaWrite? sink})async{
    if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file){
      throw const MediaStoreRejected();
    }
    final handle=await file.open(mode:FileMode.read);
    Uint8List? key;
    try{
      key=keys._blobCopy();
      if(await handle.length()!=id.encodedLength)throw const MediaStoreRejected();
      final hash=Sha256().newHashSink();
      final plainHash=legacyPlainSha256==null?null:Sha256().newHashSink();
      try{
        await ChunkedMediaCodec().decrypt(identity:id,mediaKey:key,read:(maximum)async{
          final part=await handle.read(maximum);hash.add(part);return part;
        },write:(bytes)async{plainHash?.add(bytes);if(sink!=null)await sink(bytes);});
      }finally{hash.close();plainHash?.close();}
      if(plainHash!=null&&!_equal(base64Encode((await plainHash.hash()).bytes),legacyPlainSha256!)){
        throw const MediaStoreRejected();
      }
      return _hex((await hash.hash()).bytes);
    }finally{key?.fillRange(0,key.length,0);await handle.close();}
  }

  /// Stage -> flush -> verify -> no-clobber publish -> verify again.
  /// Returned manifest is NOT a database receipt. Caller must commit it
  /// with exact entry CAS, and preserve the file if acknowledgement is
  /// unknown. No automatic cleanup, even on failed import.
  Future<MediaFileManifest> publish({required MediaBlobIdentity identity,
    required String name,required String mime,required MediaRead read})=>_exclusive(()async{
      MediaFileManifest.validateLabel(name,mime);
      final target=_file(identity);
      if(await FileSystemEntity.type(target.path,followLinks:false)!=FileSystemEntityType.notFound){
        throw const MediaStoreRejected();
      }
      final rng=math.Random.secure();
      final suffix=_hex(List<int>.generate(16,(_)=>rng.nextInt(256)));
      final stage=File(_path('.stage-'+identity.attachmentId+'-'+suffix+'.njm'));
      await stage.create(exclusive:true);
      final handle=await stage.open(mode:FileMode.writeOnly);
      Uint8List? key;
      try{
        key=keys._blobCopy();
        await ChunkedMediaCodec().encrypt(identity:identity,mediaKey:key,read:read,
          write:(bytes)async{await handle.writeFrom(bytes);});
        await handle.flush();
      }finally{key?.fillRange(0,key.length,0);await handle.close();}
      final digest=await _verify(stage,identity);
      final manifest=await MediaFileManifest._create(keys,identity,name,mime,digest);
      injectFailure?.call('after_media_stage_verified');
      await NativeRestorePublisher().publishMediaFile(staging:stage,destination:target,
        injectFailure:injectFailure);
      if(!_equal(await _verify(target,identity),digest))throw const MediaStoreRejected();
      return manifest;
    });

  Future<void> verify(Map<String,Object?> authenticatedCatalogRecord)=>_exclusive(()async{
    final manifest=await MediaFileManifest.authenticate(authenticatedCatalogRecord,keys);
    if(!_equal(await _verify(_file(manifest.identity),manifest.identity),manifest.cipherSha256)){
      throw const MediaStoreRejected();
    }
  });

  /// Fixture-only sequential read. Verify the complete immutable object
  /// before emitting bytes, then authenticate and hash the second pass too.
  /// Caller holds the exclusive lease; sink must treat output as provisional
  /// until successful completion, and must not persist plaintext.
  Future<void> streamVerified(Map<String,Object?> record,MediaWrite sink)=>_exclusive(()async{
    final manifest=await MediaFileManifest.authenticate(record,keys);
    final file=_file(manifest.identity);
    if(!_equal(await _verify(file,manifest.identity),manifest.cipherSha256)){
      throw const MediaStoreRejected();
    }
    if(!_equal(await _verify(file,manifest.identity,sink:sink),manifest.cipherSha256)){
      throw const MediaStoreRejected();
    }
  });

  /// Incremental destination writer for a private, uncommitted restore
  /// candidate. Individual files may publish inside that candidate before
  /// archive completion, but the candidate must remain quarantined.
  Future<MediaRestoreWriter> beginRestoreFixture({required MediaBlobIdentity identity,
    required String name,required String mime})async{
    if(_busy)throw const MediaStoreRejected();
    _busy=true;
    RandomAccessFile? handle;
    Uint8List? key;
    try{
      await _checkRoot();
      MediaFileManifest.validateLabel(name,mime);
      final target=_file(identity);
      if(await FileSystemEntity.type(target.path,followLinks:false)!=FileSystemEntityType.notFound){
        throw const MediaStoreRejected();
      }
      final rng=math.Random.secure();
      final suffix=_hex(List<int>.generate(16,(_)=>rng.nextInt(256)));
      final stage=File(_path('.stage-'+identity.attachmentId+'-'+suffix+'.njm'));
      await stage.create(exclusive:true);
      final opened=await stage.open(mode:FileMode.writeOnly);
      handle=opened;
      final owned=keys._blobCopy();key=owned;
      final codec=ChunkedMediaCodec(),header=codec.newRecordHeader(identity);
      await opened.writeFrom(header);
      return MediaRestoreWriter._(this,identity,name,mime,stage,target,opened,owned,header);
    }catch(_){
      key?.fillRange(0,key.length,0);
      try{await handle?.close();}finally{_busy=false;}
      rethrow;
    }
  }

  /// Open one pinned read session under the caller's exclusive vault lease.
  /// Hold the same file descriptor for all reads. Every chunk digest is
  /// pinned during full verification, preventing later in-place substitution.
  Future<VerifiedMediaReader> openVerifiedReader(Map<String,Object?> record)async{
    if(_busy)throw const MediaStoreRejected();
    _busy=true;
    RandomAccessFile? handle;
    Uint8List? key;
    try{
      await _checkRoot();
      final m=await MediaFileManifest.authenticate(record,keys);
      final file=_file(m.identity);
      if(await FileSystemEntity.type(file.path,followLinks:false)!=FileSystemEntityType.file){
        throw const MediaStoreRejected();
      }
      final opened=await file.open(mode:FileMode.read);
      handle=opened;
      final owned=keys._blobCopy();key=owned;
      if(await opened.length()!=m.identity.encodedLength)throw const MediaStoreRejected();
      final header=await opened.read(ChunkedMediaCodec.headerBytes);
      if(header.length!=ChunkedMediaCodec.headerBytes)throw const MediaStoreRejected();
      final hash=Sha256().newHashSink(),pins=<String>[];
      try{
        hash.add(header);
        for(var i=0;i<m.identity.chunkCount;i++){
          final size=math.min(ChunkedMediaCodec.chunkBytes,
            m.identity.plaintextLength-i*ChunkedMediaCodec.chunkBytes);
          final bytes=await opened.read(size+ChunkedMediaCodec.recordOverhead);
          if(bytes.length!=size+ChunkedMediaCodec.recordOverhead)throw const MediaStoreRejected();
          hash.add(bytes);
          pins.add(_hex((await Sha256().hash(bytes)).bytes));
          final plain=await ChunkedMediaCodec().decryptRecord(identity:m.identity,
            mediaKey:owned,header:header,index:i,record:bytes);
          plain.fillRange(0,plain.length,0);
        }
        if((await opened.read(1)).isNotEmpty)throw const MediaStoreRejected();
      }finally{hash.close();}
      if(!_equal(_hex((await hash.hash()).bytes),m.cipherSha256))throw const MediaStoreRejected();
      return VerifiedMediaReader._(m,opened,owned,header,pins,()=>_busy=false);
    }catch(_){
      key?.fillRange(0,key.length,0);
      try{await handle?.close();}finally{_busy=false;}
      rethrow;
    }
  }

  /// Independent plaintext equivalence check against an authenticated legacy
  /// attachment digest. No plaintext is retained or exported.
  Future<void> verifyLegacyPlaintext(Map<String,Object?> record,String expectedBase64Sha256)=>_exclusive(()async{
    final manifest=await MediaFileManifest.authenticate(record,keys);
    if(!_equal(await _verify(_file(manifest.identity),manifest.identity,
      legacyPlainSha256:expectedBase64Sha256),manifest.cipherSha256)){
      throw const MediaStoreRejected();
    }
  });

  /// Read-only reconciliation inventory. No deletion or automatic adoption.
  /// Recognized orphan/staged names alone do not establish ownership.
  Future<List<String>> inventory()=>_exclusive(()async{
    final names=<String>[];
    final pattern=RegExp(r'^(?:[a-f0-9]{32}|\.stage-[a-f0-9]{32}-[a-f0-9]{32})\.njm$');
    await for(final item in root.list(followLinks:false)){
      final name=item.uri.pathSegments.last;
      if(!pattern.hasMatch(name)||await FileSystemEntity.type(item.path,followLinks:false)!=FileSystemEntityType.file){
        throw const MediaStoreRejected();
      }
      names.add(name);
    }
    names.sort();return List<String>.unmodifiable(names);
  });
}


/// Single verified file descriptor; no plaintext cache or temporary file.
/// One range at a time, at most 256 KiB result and two decoded chunks.
/// Must be closed before releasing lease, locking vault or mutating catalog.
class VerifiedMediaReader {
  VerifiedMediaReader._(this.manifest,this._handle,this._key,this._header,
    this._pins,this._release);
  final MediaFileManifest manifest;
  final RandomAccessFile _handle;
  final Uint8List _key,_header;
  final List<String> _pins;
  final void Function() _release;
  bool _busy=false,_closed=false;
  int get length=>manifest.identity.plaintextLength;
  Future<Uint8List> readAt(int offset,int maximum)async{
    if(_closed||_busy||offset<0||offset>length||maximum<1||
      maximum>ChunkedMediaCodec.chunkBytes)throw const MediaStoreRejected();
    if(offset==length)return Uint8List(0);
    _busy=true;
    final output=Uint8List(math.min(maximum,length-offset));
    try{
      var written=0;
      while(written<output.length){
        final position=offset+written,index=position~/ChunkedMediaCodec.chunkBytes;
        final within=position%ChunkedMediaCodec.chunkBytes;
        final size=math.min(ChunkedMediaCodec.chunkBytes,length-index*ChunkedMediaCodec.chunkBytes);
        await _handle.setPosition(ChunkedMediaCodec.headerBytes+
          index*(ChunkedMediaCodec.chunkBytes+ChunkedMediaCodec.recordOverhead));
        final bytes=await _handle.read(size+ChunkedMediaCodec.recordOverhead);
        if(bytes.length!=size+ChunkedMediaCodec.recordOverhead||
          !_equal(_hex((await Sha256().hash(bytes)).bytes),_pins[index])){
          throw const MediaStoreRejected();
        }
        final plain=await ChunkedMediaCodec().decryptRecord(identity:manifest.identity,
          mediaKey:_key,header:_header,index:index,record:bytes);
        try{
          final count=math.min(plain.length-within,output.length-written);
          output.setRange(written,written+count,plain,within);
          written+=count;
        }finally{plain.fillRange(0,plain.length,0);}
      }
      return output;
    }catch(_){output.fillRange(0,output.length,0);rethrow;}
    finally{_busy=false;}
  }
  Future<void> close()async{
    if(_closed)return;
    if(_busy)throw const MediaStoreRejected();
    _closed=true;_key.fillRange(0,_key.length,0);
    try{await _handle.close();}finally{_release();}
  }
}


/// One sequential writer in a quarantined restore candidate. No plaintext
/// disk output; caller must abort on any incomplete archive/error.
class MediaRestoreWriter {
  MediaRestoreWriter._(this._store,this.identity,this.name,this.mime,this._stage,
    this._target,this._handle,this._key,this._header);
  final EncryptedMediaStore _store;
  final MediaBlobIdentity identity;
  final String name,mime;
  final File _stage,_target;
  final RandomAccessFile _handle;
  final Uint8List _key,_header;
  final _plainHash=Sha256().newHashSink();
  int _offset=0,_index=0;
  bool _busy=false,_closed=false,_failed=false,_hashClosed=false;
  Future<void> append(int offset,Uint8List bytes)async{
    if(_closed||_busy||_failed||offset!=_offset||_index>=identity.chunkCount){
      throw const MediaStoreRejected();
    }
    _busy=true;
    try{
      final record=await ChunkedMediaCodec().encryptRecord(identity:identity,
        mediaKey:_key,header:_header,index:_index,plaintext:bytes);
      _plainHash.add(bytes);
      await _handle.writeFrom(record);
      _offset+=bytes.length;_index++;
    }catch(_){_failed=true;rethrow;}
    finally{_busy=false;}
  }
  Future<MediaFileManifest> finish()async{
    if(_closed||_busy||_failed||_offset!=identity.plaintextLength||
      _index!=identity.chunkCount)throw const MediaStoreRejected();
    _closed=true;
    try{
      try{await _handle.flush();}finally{await _handle.close();}
      _plainHash.close();_hashClosed=true;
      final expected=base64Encode((await _plainHash.hash()).bytes);
      final digest=await _store._verify(_stage,identity,legacyPlainSha256:expected);
      final manifest=await MediaFileManifest._create(_store.keys,identity,name,mime,digest);
      await NativeRestorePublisher().publishMediaFile(staging:_stage,destination:_target,
        injectFailure:_store.injectFailure);
      if(!_equal(await _store._verify(_target,identity,legacyPlainSha256:expected),digest)){
        throw const MediaStoreRejected();
      }
      return manifest;
    }finally{
      if(!_hashClosed){_plainHash.close();_hashClosed=true;}
      _key.fillRange(0,_key.length,0);_store._busy=false;
    }
  }
  Future<void> abort()async{
    if(_closed)return;
    if(_busy)throw const MediaStoreRejected();
    _closed=true;
    try{await _handle.close();}
    finally{
      if(!_hashClosed){_plainHash.close();_hashClosed=true;}
      _key.fillRange(0,_key.length,0);_store._busy=false;
    }
  }
}
