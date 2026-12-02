/// QA-only channel adapter; native host registration remains disabled.
/// No bearer token, URL, or arbitrary HTTP method crosses this channel.
library;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:navin_journal_core/cloud_gateway_client.dart';

class AndroidCloudGatewayExchange implements CloudGatewayExchange {
  const AndroidCloudGatewayExchange();
  static const channel=MethodChannel('navin_journal/cloud_https_qa_v1');
  @override Future<bool> isCurrent(String leaseId)async{
    try{return await channel.invokeMethod<bool>('isCurrent',{'leaseId':leaseId})==true;}
    catch(_){return false;}
  }
  @override Future<Uint8List> post({required String leaseId,required String path,
    required Uint8List body,required int maxResponseBytes})async{
    try{
      final reply=await channel.invokeMethod<Uint8List>('post',{
        'leaseId':leaseId,'path':path,'body':body,'maxResponseBytes':maxResponseBytes,
      });
      if(reply==null||reply.isEmpty||reply.length>maxResponseBytes)throw const CloudGatewayRejected();
      return reply;
    }catch(_){throw const CloudGatewayRejected();}
  }
}
