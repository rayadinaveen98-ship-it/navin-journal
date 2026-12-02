import 'dart:typed_data';
import 'dart:math' as math;
import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';

const id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
final ns=CloudNamespace('11111111111111111111111111111111',1);
final key=Uint8List.fromList(List.filled(32,7));
class Fixture {
  final objects=<String,Uint8List>{};
  Future<void> write(String name,Uint8List bytes)async{
    expect(bytes.length,lessThanOrEqualTo(CloudObjectCodec.maxPartBytes));
    if(objects.containsKey(name))throw StateError('No overwrite');
    objects[name]=Uint8List.fromList(bytes);
  }
  Future<Uint8List> read(String name,int maximum)async{
    final bytes=objects[name]!;
    if(bytes.length!=maximum)throw StateError('Length mismatch');
    return Uint8List.fromList(bytes);
  }
  Future<CloudObjectRef> stage(int length,{int? sourceLength})async{
    var offset=0;
    return CloudObjectCodec().stage(namespace:ns,objectId:id,recoverySecret:key,length:length,
      read:(n)async{
        expect(n,lessThanOrEqualTo(256*1024));
        final count=math.min(n,(sourceLength??length)-offset);
        final bytes=Uint8List.fromList(List.generate(count,(i)=>(offset+i)%251));
        offset+=count;return bytes;
      },write:write);
  }
}
void main(){
  test('multi-part roundtrip, ordered bounded ciphertext and independent verification',()async{
    final f=Fixture(),length=CloudObjectCodec.plainPartBytes+53;
    final ref=await f.stage(length);
    expect(f.objects.keys.last,CloudObjectCodec.manifestPath(ns,id));
    expect(f.objects.length,3);
    var offset=0;
    final verified=await CloudObjectCodec().verify(namespace:ns,reference:ref,recoverySecret:key,
      read:f.read,sink:(bytes)async{
        for(var i=0;i<bytes.length;i++){
          if(bytes[i]!=(offset+i)%251)fail('Plaintext mismatch');
        }
        offset+=bytes.length;
      });
    expect(verified,length);expect(offset,length);
  });
  test('wrong recovery key, wrong epoch and forged manifest receipt rejected',()async{
    final f=Fixture(),ref=await f.stage(17);
    Future<int> verify(CloudNamespace namespace,CloudObjectRef r,Uint8List k)=>
      CloudObjectCodec().verify(namespace:namespace,reference:r,recoverySecret:k,read:f.read);
    await expectLater(verify(ns,ref,Uint8List(32)),throwsA(isA<CloudObjectRejected>()));
    await expectLater(verify(CloudNamespace(ns.vaultId,2),ref,key),throwsA(isA<CloudObjectRejected>()));
    await expectLater(verify(ns,CloudObjectRef(objectId:id,manifestLength:ref.manifestLength,
      manifestDigest:List.filled(64,'0').join()),key),throwsA(isA<CloudObjectRejected>()));
  });
  test('modified or missing ciphertext part rejected before confirmation',()async{
    final f=Fixture(),ref=await f.stage(100);
    final part=CloudObjectCodec.partPath(ns,id,0);
    f.objects[part]![13]^=1;
    await expectLater(CloudObjectCodec().verify(namespace:ns,reference:ref,recoverySecret:key,
      read:f.read),throwsA(isA<CloudObjectRejected>()));
    f.objects.remove(part);
    await expectLater(CloudObjectCodec().verify(namespace:ns,reference:ref,recoverySecret:key,
      read:f.read),throwsA(isA<CloudObjectRejected>()));
  });
  test('short or overlong source never publishes manifest',()async{
    for(final length in [16,18]){
      final f=Fixture();
      await expectLater(f.stage(17,sourceLength:length),throwsA(isA<CloudObjectRejected>()));
      expect(f.objects.containsKey(CloudObjectCodec.manifestPath(ns,id)),isFalse);
    }
  });
  test('write-once transport refuses accidental reuse of object identity',()async{
    final f=Fixture();await f.stage(10);
    await expectLater(f.stage(10),throwsA(isA<CloudObjectRejected>()));
  });
}
