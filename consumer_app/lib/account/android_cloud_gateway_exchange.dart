/// QA-only channel adapter; native host registration remains disabled.
/// No bearer token, URL, or arbitrary HTTP method crosses this channel.
library;
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:navin_journal_core/cloud_gateway_client.dart';
import 'package:navin_journal_core/cloud_backup_gateway_client.dart';

class AndroidCloudGatewayExchange implements CloudGatewayExchange, BackupBinaryExchange {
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
  @override Future<Uint8List> backupPut({required String leaseId,required String path,
    required Uint8List body})=>_binary('backupPut',leaseId,path,body,4096);
  @override Future<Uint8List> backupGet({required String leaseId,required String path,
    required int exactLength})=>_binary('backupGet',leaseId,path,Uint8List(0),exactLength);
  Future<Uint8List> _binary(String method,String leaseId,String path,Uint8List body,int limit)async{
    try{
      final reply=await channel.invokeMethod<Uint8List>(method,{
        'leaseId':leaseId,'path':path,'body':body,'maxResponseBytes':limit,
      });
      if(reply==null||reply.isEmpty||reply.length>limit||
        (method=='backupGet'&&reply.length!=limit))throw const CloudGatewayRejected();
      return reply;
    }catch(_){throw const CloudGatewayRejected();}
  }

}
