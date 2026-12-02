import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/library/media_stream_port.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';

const token='12345678-1234-1234-1234-123456789abc';
Map<String,Object> selection(int length)=>{'token':token,'length':length,'mime':'audio/wav','name':'Audio.wav'};
void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(()=>messenger.setMockMethodCallHandler(MediaStreamPort.channel,null));
  test('selection and bounded sequential pulls, exact EOF and close',()async{
    var calls=0,closed=0;
    messenger.setMockMethodCallHandler(MediaStreamPort.channel,(call)async{
      if(call.method=='streamAudio')return selection(3);
      if(call.method=='streamPull'){
        expect(call.arguments['token'],token);
        expect(call.arguments['maximum'],2);
        calls++;
        return Uint8List.fromList(calls==1?[1,2]:calls==2?[3]:[]);
      }
      if(call.method=='streamClose'){closed++;return null;}
      fail('unexpected call');
    });
    final picked=(await const MediaStreamPort().choose(false))!;
    expect(picked.length,3);
    expect(await picked.read(2),[1,2]);
    expect(await picked.read(2),[3]);
    expect(await picked.read(2),isEmpty);
    await expectLater(picked.read(2),throwsA(isA<MediaStreamUnavailable>()));
    await picked.close();await picked.close();
    expect(closed,1);
  });
  test('reject early EOF and close native handle',()async{
    var closed=false;
    messenger.setMockMethodCallHandler(MediaStreamPort.channel,(call)async{
      if(call.method=='streamAudio')return selection(3);
      if(call.method=='streamPull')return Uint8List(0);
      if(call.method=='streamClose'){closed=true;return null;}
      fail('unexpected call');
    });
    final picked=(await const MediaStreamPort().choose(false))!;
    await expectLater(picked.read(2),throwsA(isA<MediaStreamUnavailable>()));
    expect(closed,isTrue);
  });
  test('reject oversized selection and oversized pull without requesting data',()async{
    var length=ChunkedMediaCodec.maxPlaintextBytes+1,closed=0,pulls=0;
    messenger.setMockMethodCallHandler(MediaStreamPort.channel,(call)async{
      if(call.method=='streamAudio')return selection(length);
      if(call.method=='streamClose'){closed++;return null;}
      if(call.method=='streamPull'){pulls++;return Uint8List(0);}
      fail('unexpected call');
    });
    await expectLater(const MediaStreamPort().choose(false),throwsA(isA<MediaStreamUnavailable>()));
    expect(closed,1);
    length=ChunkedMediaCodec.maxPlaintextBytes;
    final picked=(await const MediaStreamPort().choose(false))!;
    await expectLater(picked.read(ChunkedMediaCodec.chunkBytes+1),throwsA(isA<MediaStreamUnavailable>()));
    expect(pulls,0);await picked.close();
  });
  test('cancelled picker returns no selection',()async{
    messenger.setMockMethodCallHandler(MediaStreamPort.channel,(_)async=>null);
    expect(await const MediaStreamPort().choose(true),isNull);
  });
}
