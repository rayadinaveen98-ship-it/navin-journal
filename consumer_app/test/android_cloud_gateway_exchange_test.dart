import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_core/cloud_gateway_client.dart';
import '../lib/account/android_cloud_gateway_exchange.dart';

void main(){
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger=TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const port=AndroidCloudGatewayExchange();
  tearDown(()=>messenger.setMockMethodCallHandler(AndroidCloudGatewayExchange.channel,null));
  test('only opaque lease and bounded ciphertext request cross channel',()async{
    messenger.setMockMethodCallHandler(AndroidCloudGatewayExchange.channel,(call)async{
      if(call.method=='isCurrent')return true;
      expect(call.method,'post');
      expect((call.arguments as Map).keys.toSet(),{'leaseId','path','body','maxResponseBytes'});
      expect(call.arguments['path'],'/v1/lookup');
      return Uint8List.fromList([1,2]);
    });
    expect(await port.isCurrent('fixture'),true);
    expect(await port.post(leaseId:'fixture',path:'/v1/lookup',body:Uint8List(2),maxResponseBytes:4),[1,2]);
  });
  test('native refusal and oversized reply fail closed',()async{
    messenger.setMockMethodCallHandler(AndroidCloudGatewayExchange.channel,(call)async{
      if(call.method=='isCurrent')throw PlatformException(code:'UNAVAILABLE');
      return Uint8List(5);
    });
    expect(await port.isCurrent('fixture'),false);
    await expectLater(port.post(leaseId:'fixture',path:'/v1/lookup',body:Uint8List(2),maxResponseBytes:4),throwsA(isA<CloudGatewayRejected>()));
  });
}
