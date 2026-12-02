import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';

const entry='11111111111111111111111111111111';
const attachment='22222222222222222222222222222222';
MediaBlobIdentity id(int size,{String entryId=entry,String attachmentId=attachment})=>
  MediaBlobIdentity(entryId:entryId,attachmentId:attachmentId,plaintextLength:size);
Uint8List key()=>Uint8List.fromList(List.generate(32,(i)=>i+1));
MediaRead reader(Uint8List value,{int split=32768}){
  var offset=0;
  return (int maximum)async{
    final int requested=maximum<split?maximum:split;
    final int end=offset+requested<value.length?offset+requested:value.length;
    final next=Uint8List.fromList(value.sublist(offset,end));
    offset=end;return next;
  };
}
Future<Uint8List> encrypt(Uint8List value)async{
  final output=BytesBuilder(copy:true);
  await ChunkedMediaCodec().encrypt(identity:id(value.length),mediaKey:key(),
    read:reader(value),write:(bytes)async{output.add(bytes);});
  return output.takeBytes();
}
void main(){
  test('50 MiB bound, exact record arithmetic and invalid identities',(){
    final maximum=id(50*1024*1024);
    expect(maximum.chunkCount,200);
    expect(maximum.encodedLength,50*1024*1024+29+200*28);
    expect(()=>id(0),throwsA(isA<MediaCodecRejected>()));
    expect(()=>id(50*1024*1024+1),throwsA(isA<MediaCodecRejected>()));
    expect(()=>id(1,entryId:'../../file'),throwsA(isA<MediaCodecRejected>()));
  });
  test('multiple chunks, short reads, exact length, fresh encryption and roundtrip',()async{
    final value=Uint8List.fromList(List.generate(ChunkedMediaCodec.chunkBytes+71,(i)=>i%251));
    final encrypted=await encrypt(value),other=await encrypt(value);
    expect(encrypted.length,id(value.length).encodedLength);
    expect(encrypted, isNot(equals(other)));
    final restored=BytesBuilder(copy:true);
    await ChunkedMediaCodec().decrypt(identity:id(value.length),mediaKey:key(),
      read:reader(encrypted,split:8191),write:(bytes)async{restored.add(bytes);});
    expect(restored.takeBytes(),value);
  });
  test('reject tamper, truncated, trailing, wrong identity and wrong key',()async{
    final value=Uint8List.fromList(List.generate(80,(i)=>i));
    final encrypted=await encrypt(value);
    final tampered=Uint8List.fromList(encrypted);
    tampered[40]^=1;
    final cases=[tampered,Uint8List.fromList(encrypted.sublist(0,encrypted.length-1)),
      Uint8List.fromList([...encrypted,7])];
    for(final bad in cases){
      await expectLater(ChunkedMediaCodec().verify(identity:id(value.length),mediaKey:key(),
        read:reader(bad)),throwsA(isA<MediaCodecRejected>()));
    }
    await expectLater(ChunkedMediaCodec().verify(identity:id(value.length,
      attachmentId:'33333333333333333333333333333333'),mediaKey:key(),
      read:reader(encrypted)),throwsA(isA<MediaCodecRejected>()));
    await expectLater(ChunkedMediaCodec().verify(identity:id(value.length),
      mediaKey:Uint8List(32),read:reader(encrypted)),throwsA(isA<MediaCodecRejected>()));
  });
  test('reject mixed chunks from different encryption generations',()async{
    final value=Uint8List(ChunkedMediaCodec.chunkBytes+20);
    final a=await encrypt(value),b=await encrypt(value);
    final split=ChunkedMediaCodec.headerBytes+ChunkedMediaCodec.chunkBytes+
      ChunkedMediaCodec.recordOverhead;
    final mixed=Uint8List.fromList([...a.sublist(0,split),...b.sublist(split)]);
    await expectLater(ChunkedMediaCodec().verify(identity:id(value.length),
      mediaKey:key(),read:reader(mixed)),throwsA(isA<MediaCodecRejected>()));
  });
  test('reject wrong declared input length, oversized callback and sink failure',()async{
    final codec=ChunkedMediaCodec();
    for(final length in [4,6]){
      await expectLater(codec.encrypt(identity:id(length),mediaKey:key(),
        read:reader(Uint8List(5)),write:(_)async{}),throwsA(isA<MediaCodecRejected>()));
    }
    await expectLater(codec.encrypt(identity:id(3),mediaKey:key(),
      read:(n)async=>Uint8List(n+1),write:(_)async{}),throwsA(isA<MediaCodecRejected>()));
    await expectLater(codec.encrypt(identity:id(3),mediaKey:key(),
      read:reader(Uint8List(3)),write:(_)async{throw StateError('disk full');}),
      throwsA(isA<MediaCodecRejected>()));
  });
}
