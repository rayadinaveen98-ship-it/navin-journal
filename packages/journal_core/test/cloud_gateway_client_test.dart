import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_gateway_client.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
class Exchange implements CloudGatewayExchange {
  bool current=true,revokeAfter=false;
  int calls=0;
  String? route;
  Map<String,dynamic>? request;
  Uint8List reply=Uint8List(0);
  void respond(Map<String,Object?> value){reply=Uint8List.fromList(utf8.encode(jsonEncode(value)));}
  Completer<bool>? currentProbe;
  int probes=0;
  @override Future<bool> isCurrent(String id)async{
    probes++;
    if(probes==2&&currentProbe!=null)return currentProbe!.future;
    return current&&id=='fixture-lease';
  }
  @override Future<Uint8List> post({required String leaseId,required String path,
    required Uint8List body,required int maxResponseBytes})async{
    calls++;route=path;request=jsonDecode(utf8.decode(body)) as Map<String,dynamic>;
    if(revokeAfter)current=false;
    return Uint8List.fromList(reply);
  }
}
void main(){
  late Exchange exchange;
  late SealedCloudOperation op;
  CloudGatewayClient client({bool enabled=true})=>CloudGatewayClient(namespace:ns,
    leaseId:'fixture-lease',exchange:exchange,qaEnabled:enabled);
  setUp(()async{
    exchange=Exchange();
    op=await CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,
      operationId:'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',targetId:'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      expectedRevision:0,objects:[]),Uint8List.fromList(List.filled(32,9)),Uint8List.fromList([1,2,3]));
  });
  test('exact gateway lookup uses immutable wire and parses confirmed and absent',()async{
    exchange.respond({'status':'confirmed','revision':1,'sequence':1,'digest':op.digest});
    final c=client(),r=await c.lookup(op);
    expect(r.matches(op),true);expect(r.confirmed,true);expect(exchange.route,'/v1/lookup');
    expect(exchange.request,op.toMap());
    exchange.respond({'status':'absent','revision':0});
    expect((await c.lookup(op)).confirmed,false);
  });
  test('commit reply alone is not a lookup and wrong digest rejects',()async{
    final c=client();
    exchange.respond({'status':'confirmed','revision':1,'sequence':1,'digest':op.digest});
    await c.commit(op);expect(exchange.route,'/v1/commit');
    exchange.respond({'status':'confirmed','revision':1,'sequence':1,'digest':List.filled(64,'0').join()});
    await expectLater(c.lookup(op),throwsA(isA<CloudGatewayRejected>()));
  });
  test('ordered feed exact scope, bounded head and canonical operation parse',()async{
    exchange.respond({'head':1,'sequence':1,'operation':op.toMap()});
    final c=client(),row=await c.next(ns,0);
    expect(row.operation!.digest,op.digest);
    expect(exchange.request,{'vault':ns.vaultId,'epoch':1,'after':0});
    exchange.respond({'head':2,'sequence':2,'operation':op.toMap()});
    await expectLater(c.next(ns,0),throwsA(isA<CloudGatewayRejected>()));
    exchange.respond({'head':1,'sequence':1,'operation':null});
    expect((await c.next(ns,1)).operation,isNull);
  });
  test('disabled, revoked, wrong scope and oversized response fail closed',()async{
    await expectLater(client(enabled:false).lookup(op),throwsA(isA<CloudGatewayRejected>()));
    await expectLater(client().next(CloudNamespace(ns.vaultId,2),0),throwsA(isA<CloudGatewayRejected>()));
    expect(exchange.calls,0);
    exchange.respond({'status':'absent','revision':0});
    exchange.revokeAfter=true;
    await expectLater(client().lookup(op),throwsA(isA<CloudGatewayRejected>()));
    exchange.current=true;exchange.revokeAfter=false;exchange.reply=Uint8List(4097);
    await expectLater(client().lookup(op),throwsA(isA<CloudGatewayRejected>()));
  });
  test('close while final native lease check is awaiting rejects receipt',()async{
    final c=client();
    exchange.respond({'status':'absent','revision':0});
    exchange.currentProbe=Completer<bool>();
    final result=c.lookup(op);
    final assertion=expectLater(result,throwsA(isA<CloudGatewayRejected>()));
    for(var i=0;i<10&&exchange.probes<2;i++){
      await Future<void>.delayed(Duration.zero);
    }
    expect(exchange.probes,2);
    c.close();
    exchange.currentProbe!.complete(true);
    await assertion;
  });

}
