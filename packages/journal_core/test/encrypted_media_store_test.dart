import 'dart:io';
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:test/test.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';

const vault='11111111111111111111111111111111';
const entry='22222222222222222222222222222222';
const attachment='33333333333333333333333333333333';
MediaBlobIdentity identity(int length)=>MediaBlobIdentity(entryId:entry,
  attachmentId:attachment,plaintextLength:length);
MediaRead generated(int total){
  var remaining=total;
  return (n)async{final count=math.min(n,remaining);remaining-=count;return Uint8List(count);};
}
void main(){
  late Directory root;
  late MediaVaultKeys keys;
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-media-test-');
    keys=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),vault);
  });
  tearDown(()async{keys.destroy();await root.delete(recursive:true);});
  test('manifest verified after publication; wrong vault and modified label rejected',()async{
    final store=EncryptedMediaStore(root:root,keys:keys);
    final record=await store.publish(identity:identity(300000),name:'Photo.jpg',
      mime:'image/jpeg',read:generated(300000));
    await store.verify(record.toMap());
    expect(await store.inventory(),[attachment+'.njm']);
    await expectLater(store.verify({...record.toMap(),'name':'Other.jpg'}),
      throwsA(isA<MediaStoreRejected>()));
    final other=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),
      '44444444444444444444444444444444');
    try{await expectLater(EncryptedMediaStore(root:root,keys:other).verify(record.toMap()),
      throwsA(isA<MediaStoreRejected>()));}finally{other.destroy();}
  });
  test('no overwrite and same-identity older manifest rejects different generation',()async{
    final store=EncryptedMediaStore(root:root,keys:keys);
    final id=identity(200);
    final first=await store.publish(identity:id,name:'Audio.wav',mime:'audio/wav',read:generated(200));
    await expectLater(store.publish(identity:id,name:'Audio.wav',mime:'audio/wav',read:generated(200)),
      throwsA(isA<MediaStoreRejected>()));
    await store.verify(first.toMap());
    // Disposable fixture simulates a full authenticated old-file replay.
    await File(root.path+'/'+attachment+'.njm').delete();
    final second=await store.publish(identity:id,name:'Audio.wav',mime:'audio/wav',read:generated(200));
    expect(second.cipherSha256,isNot(first.cipherSha256));
    await expectLater(store.verify(first.toMap()),throwsA(isA<MediaStoreRejected>()));
    await store.verify(second.toMap());
  });
  test('pre-publication interruption retains stage, post-rename uncertainty retains target',()async{
    final before=EncryptedMediaStore(root:root,keys:keys,injectFailure:(point){
      if(point=='before_media_noreplace')throw StateError('fixture');
    });
    await expectLater(before.publish(identity:identity(10),name:'Audio.wav',mime:'audio/wav',
      read:generated(10)),throwsStateError);
    expect((await before.inventory()).single,startsWith('.stage-'));
    final after=EncryptedMediaStore(root:root,keys:keys,injectFailure:(point){
      if(point=='after_media_noreplace')throw StateError('fixture');
    });
    await expectLater(after.publish(identity:identity(10),name:'Audio.wav',mime:'audio/wav',
      read:generated(10)),throwsStateError);
    expect(await after.inventory(),contains(attachment+'.njm'));
    expect((await after.inventory()).length,2);
  });
  test('exact 50 MiB stream through real filesystem without whole-file fixture allocation',()async{
    final store=EncryptedMediaStore(root:root,keys:keys);
    const size=ChunkedMediaCodec.maxPlaintextBytes;
    final manifest=await store.publish(identity:identity(size),name:'Large.wav',
      mime:'audio/wav',read:generated(size));
    expect(await File(root.path+'/'+attachment+'.njm').length(),identity(size).encodedLength);
    await store.verify(manifest.toMap());
  },timeout:Timeout(Duration(minutes:5)));
  test('invalid labels and unexpected directory contents fail closed',()async{
    final store=EncryptedMediaStore(root:root,keys:keys);
    await expectLater(store.publish(identity:identity(10),name:'../Audio.wav',mime:'audio/wav',
      read:generated(10)),throwsA(isA<MediaStoreRejected>()));
    expect(await store.inventory(),isEmpty);
    await File(root.path+'/unknown').create();
    await expectLater(store.inventory(),throwsA(isA<MediaStoreRejected>()));
  });
}
