/// R05-E1 portable streaming archive primitive. Fixture only: no live
/// vault activation, SAF publication, cloud upload or restore transaction.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:navin_journal_recovery_archive_spike/product_snapshot_v4.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'chunked_media_codec.dart';
import 'encrypted_media_store.dart';

typedef ArchiveMediaSource=Future<Uint8List> Function(ArchiveMediaRecord record,int offset,int maximum);
typedef ArchiveMediaSink=Future<void> Function(ArchiveMediaRecord record,int offset,Uint8List bytes);

class ArchiveMediaRecord {
  ArchiveMediaRecord({required this.identity,required this.name,required this.mime,
    this.retired=false}){
    MediaFileManifest.validateLabel(name,mime);
  }
  final MediaBlobIdentity identity;
  final String name,mime;
  final bool retired;
  Map<String,Object> toMap()=>{'entryId':identity.entryId,'attachmentId':identity.attachmentId,
    'length':identity.plaintextLength,'name':name,'mime':mime,'retired':retired};
  factory ArchiveMediaRecord.fromMap(Map<String,dynamic> raw){
    if(raw.length!=6)throw const ArchiveRejected();
    return ArchiveMediaRecord(identity:MediaBlobIdentity(entryId:raw['entryId'] as String,
      attachmentId:raw['attachmentId'] as String,plaintextLength:raw['length'] as int),
      name:raw['name'] as String,mime:raw['mime'] as String,retired:raw['retired'] as bool);
  }
}

class VerifiedStreamingArchive {
  VerifiedStreamingArchive._(this.textMetadata,this.records);
  final Map<String,dynamic> textMetadata;
  final List<ArchiveMediaRecord> records;
}

/// NJRARC005: magic(9), random archive salt(32), manifest ciphertext
/// length(u32 BE), nonce(12), encrypted canonical manifest, tag(16),
/// active media records in manifest order (NJRMEDIA1), final HMAC(32).
/// Manifest AEAD binds header. Archive-specific HKDF keys separate
/// metadata, blob and footer domains. Footer authenticates SHA256 of ALL
/// preceding bytes, with a distinct key. EOF is mandatory.
/// No plaintext is written to disk by this codec.
/// Restore sink must be quarantined until verify returns, even after
/// authenticated chunks: incomplete/corrupt archives MUST NOT publish.
class StreamingMediaArchive {
  static const format='NJR-RECOVERY-5';
  static const maxManifestBytes=16*1024*1024;
  static const maxRecords=10000;
  // Provisional fixture safety bound, NOT final account or storage quota.
  static const maxMediaTotal=2*1024*1024*1024;
  static const _headerLength=45;
  static final _magic=ascii.encode('NJRARC005');
  final _cipher=AesGcm.with256bits();

  static void _wipe(List<int>? bytes){
    if(bytes!=null){try{bytes.fillRange(0,bytes.length,0);}on UnsupportedError{/* best effort */}}
  }
  static bool _equal(List<int> a,List<int> b){
    if(a.length!=b.length)return false;
    var diff=0;for(var i=0;i<a.length;i++){diff|=a[i]^b[i];}return diff==0;
  }
  static Future<Uint8List> _derive(Uint8List root,Uint8List salt,String purpose)async{
    final key=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(
      secretKey:SecretKey(root),nonce:salt,info:ascii.encode('navin-journal|archive-v5|'+purpose));
    return Uint8List.fromList(await key.extractBytes());
  }
  static Future<Uint8List> _footer(Uint8List key,List<int> digest)async=>
    Uint8List.fromList((await Hmac.sha256().calculateMac(
      [...ascii.encode('navin-journal|archive-v5|complete|'),...digest],
      secretKey:SecretKey(key))).bytes);
  static Uint8List _header(Uint8List salt,int length){
    final data=ByteData(4)..setUint32(0,length,Endian.big);
    return Uint8List.fromList([..._magic,...salt,...data.buffer.asUint8List()]);
  }

  static Future<void> _validate(Map<String,dynamic> text,List<ArchiveMediaRecord> records)async{
    if(records.length>maxRecords||text['attachments'] is! List||
      (text['attachments'] as List).isNotEmpty)throw const ArchiveRejected();
    final encoded=await ProductSnapshotV4Codec().encode(text);
    _wipe(encoded);
    final entries=(text['entries'] as List).map((e)=>e['id']).toSet();
    String? previous;
    var total=0;
    for(final r in records){
      final id=r.identity.attachmentId;
      if(previous!=null&&previous.compareTo(id)>=0)throw const ArchiveRejected();
      previous=id;
      if(!r.retired){
        if(!entries.contains(r.identity.entryId))throw const ArchiveRejected();
        total+=r.identity.plaintextLength;
        if(total>maxMediaTotal)throw const ArchiveRejected();
      }
    }
  }

  /// Caller supplies a stable text/catalog snapshot and an exclusive lease
  /// across source reads. Source returns owned buffers, empty at exact EOF.
  /// Output remains an uncommitted encrypted candidate until final footer
  /// and independent readback verification succeed.
  Future<void> export({required RecoveryKey recoveryKey,
    required Map<String,dynamic> textMetadata,required List<ArchiveMediaRecord> records,
    required ArchiveMediaSource source,required MediaWrite write})async{
    Uint8List? plaintext,root,metaKey,blobKey,footerKey;
    final hash=Sha256().newHashSink();
    var hashClosed=false;
    try{
      // Canonical frozen copy before first asynchronous validation.
      plaintext=Uint8List.fromList(utf8.encode(jsonEncode({'format':format,
        'text':textMetadata,'media':[for(final r in records)r.toMap()]})));
      if(plaintext.isEmpty||plaintext.length>maxManifestBytes)throw const ArchiveRejected();
      final manifest=jsonDecode(utf8.decode(plaintext)) as Map<String,dynamic>;
      final text=manifest['text'] as Map<String,dynamic>;
      final rows=(manifest['media'] as List).map((r)=>ArchiveMediaRecord.fromMap(
        Map<String,dynamic>.from(r as Map))).toList(growable:false);
      await _validate(text,rows);
      root=recoveryKey.snapshot();
      final rng=math.Random.secure();
      final salt=Uint8List.fromList(List.generate(32,(_)=>rng.nextInt(256)));
      metaKey=await _derive(root,salt,'metadata');
      final blob=await _derive(root,salt,'media');blobKey=blob;
      footerKey=await _derive(root,salt,'footer');
      final header=_header(salt,plaintext.length);
      final box=await _cipher.encrypt(plaintext,secretKey:SecretKey(metaKey),aad:header);
      if(box.nonce.length!=12||box.mac.bytes.length!=16||box.cipherText.length!=plaintext.length){
        throw const ArchiveRejected();
      }
      Future<void> emit(Uint8List bytes)async{
        for(var offset=0;offset<bytes.length;offset+=ChunkedMediaCodec.chunkBytes){
          final part=Uint8List.sublistView(bytes,offset,math.min(bytes.length,offset+ChunkedMediaCodec.chunkBytes));
          hash.add(part);await write(part);
        }
      }
      await emit(header);
      await emit(Uint8List.fromList(box.nonce));
      await emit(Uint8List.fromList(box.cipherText));
      await emit(Uint8List.fromList(box.mac.bytes));
      for(final row in rows){
        if(row.retired)continue;
        var offset=0;
        await ChunkedMediaCodec().encrypt(identity:row.identity,mediaKey:blob,
          read:(maximum)async{
            final bytes=await source(row,offset,maximum);
            if(bytes.length>maximum){_wipe(bytes);throw const ArchiveRejected();}
            offset+=bytes.length;return bytes;
          },write:emit);
      }
      hash.close();hashClosed=true;
      await write(await _footer(footerKey,(await hash.hash()).bytes));
    }catch(_){throw const ArchiveRejected();}
    finally{
      if(!hashClosed)hash.close();
      _wipe(plaintext);_wipe(root);_wipe(metaKey);_wipe(blobKey);_wipe(footerKey);
    }
  }

  /// Sink is OPTIONAL for verify-only. Restore sinks must not expose,
  /// publish or commit any plaintext/records until full footer + EOF pass.
  /// All read requests are <=256 KiB; only the encrypted manifest is
  /// assembled as a bounded (16 MiB max) buffer.
  Future<VerifiedStreamingArchive> verify({required RecoveryKey recoveryKey,
    required MediaRead read,ArchiveMediaSink? sink})async{
    Uint8List? root,metaKey,blobKey,footerKey,plaintext;
    final hash=Sha256().newHashSink();
    var hashClosed=false;
    Future<Uint8List> exact(int length,{bool include=true})async{
      if(length<1||length>maxManifestBytes)throw const ArchiveRejected();
      final bytes=Uint8List(length);
      var offset=0;
      try{
        while(offset<length){
          final max=math.min(length-offset,ChunkedMediaCodec.chunkBytes);
          final part=await read(max);
          try{
            if(part.isEmpty||part.length>max)throw const ArchiveRejected();
            bytes.setRange(offset,offset+part.length,part);offset+=part.length;
            if(include)hash.add(part);
          }finally{_wipe(part);}
        }
        return bytes;
      }catch(_){_wipe(bytes);rethrow;}
    }
    try{
      final header=await exact(_headerLength);
      if(!_equal(header.sublist(0,9),_magic))throw const ArchiveRejected();
      final size=ByteData.sublistView(header,41,45).getUint32(0,Endian.big);
      if(size<1||size>maxManifestBytes)throw const ArchiveRejected();
      final salt=Uint8List.sublistView(header,9,41);
      root=recoveryKey.snapshot();
      metaKey=await _derive(root,salt,'metadata');
      final blob=await _derive(root,salt,'media');blobKey=blob;
      footerKey=await _derive(root,salt,'footer');
      final nonce=await exact(12),encrypted=await exact(size),tag=await exact(16);
      final decoded=await _cipher.decrypt(SecretBox(encrypted,nonce:nonce,mac:Mac(tag)),
        secretKey:SecretKey(metaKey),aad:header);
      plaintext=Uint8List.fromList(decoded);_wipe(decoded);
      final json=utf8.decode(plaintext);
      final manifest=jsonDecode(json) as Map<String,dynamic>;
      if(manifest.length!=3||manifest['format']!=format||jsonEncode(manifest)!=json||
        manifest['media'] is! List||(manifest['media'] as List).length>maxRecords){
        throw const ArchiveRejected();
      }
      final text=manifest['text'] as Map<String,dynamic>;
      final rows=(manifest['media'] as List).map((r)=>ArchiveMediaRecord.fromMap(
        Map<String,dynamic>.from(r as Map))).toList(growable:false);
      await _validate(text,rows);
      for(final row in rows){
        if(row.retired)continue;
        var consumed=0,position=0;
        final expected=row.identity.encodedLength;
        await ChunkedMediaCodec().decrypt(identity:row.identity,mediaKey:blob,
          read:(maximum)async{
            if(consumed==expected)return Uint8List(0);
            final bytes=await exact(math.min(maximum,expected-consumed));
            consumed+=bytes.length;return bytes;
          },write:(bytes)async{
            if(sink!=null)await sink(row,position,bytes);
            position+=bytes.length;
          });
        if(consumed!=expected||position!=row.identity.plaintextLength)throw const ArchiveRejected();
      }
      hash.close();hashClosed=true;
      final expected=await _footer(footerKey,(await hash.hash()).bytes);
      final actual=await exact(32,include:false);
      if(!_equal(expected,actual))throw const ArchiveRejected();
      final extra=await read(1);
      try{if(extra.isNotEmpty)throw const ArchiveRejected();}
      finally{_wipe(extra);}
      return VerifiedStreamingArchive._(text,List.unmodifiable(rows));
    }catch(_){throw const ArchiveRejected();}
    finally{
      if(!hashClosed)hash.close();
      _wipe(root);_wipe(metaKey);_wipe(blobKey);_wipe(footerKey);_wipe(plaintext);
    }
  }
}
