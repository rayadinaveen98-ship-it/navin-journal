/// R07-E3d: scoped backup transport adapter. No tokens, endpoint selection
/// or lease creation. A trusted native host must issue the lease separately.
library;
import 'dart:convert';
import 'dart:typed_data';
import 'cloud_backup_publisher.dart';
import 'cloud_gateway_client.dart';
import 'cloud_object_codec.dart';

abstract interface class BackupBinaryExchange {
  Future<Uint8List> backupPut({required String leaseId,required String path,required Uint8List body});
  Future<Uint8List> backupGet({required String leaseId,required String path,required int exactLength});
}
class CloudBackupGatewayClient implements BackupPublicationPort {
  CloudBackupGatewayClient({required this.scope,required this.leaseId,
    required this.exchange,required this.binary,required bool qaEnabled}):_enabled=qaEnabled;
  final CloudNamespace scope;
  final String leaseId;
  final CloudGatewayExchange exchange;
  final BackupBinaryExchange binary;
  final bool _enabled;
  bool _closed=false,_busy=false;
  @override Future<bool> isCurrent()async{
    try{return _enabled&&!_closed&&RegExp(r'^[a-f0-9]{32}$').hasMatch(leaseId)&&await exchange.isCurrent(leaseId)&&!_closed;}
    catch(_){return false;}
  }
  void close(){_closed=true;}
  void _scope(BackupPoint p){
    if(p.scope.vaultId!=scope.vaultId||p.scope.epoch!=scope.epoch)throw const BackupPublicationRejected();
  }
  Future<T> _request<T>(Future<T> Function() fn)async{
    if(_busy)throw const BackupPublicationRejected();
    _busy=true;
    try{
      if(!await isCurrent())throw const BackupPublicationRejected();
      final result=await fn();
      if(!await isCurrent()){
        if(result is Uint8List)result.fillRange(0,result.length,0);
        throw const BackupPublicationRejected();
      }
      return result;
    }catch(_){throw const BackupPublicationRejected();}
    finally{_busy=false;}
  }
  static Map<String,dynamic> _json(Uint8List raw,Set<String> fields){
    try{
      if(raw.isEmpty||raw.length>4096)throw const BackupPublicationRejected();
      final value=jsonDecode(utf8.decode(raw));
      if(value is! Map<String,dynamic>||value.length!=fields.length||
        !value.keys.toSet().containsAll(fields))throw const BackupPublicationRejected();
      return value;
    }finally{raw.fillRange(0,raw.length,0);}
  }
  Future<Map<String,dynamic>> _control(BackupPoint p,String action,Set<String> fields)async{
    _scope(p);
    return _request(()async{
      final body=Uint8List.fromList(utf8.encode(jsonEncode(p.toMap())));
      try{
        if(body.length>16384)throw const BackupPublicationRejected();
        return _json(await exchange.post(leaseId:leaseId,path:'/v1/backup/'+action,
          body:body,maxResponseBytes:4096),fields);
      }finally{body.fillRange(0,body.length,0);}
    });
  }
  @override Future<BackupRemoteReceipt> lookup(BackupPoint p)async{
    final r=await _control(p,'lookup',{'status','point','digest','bytes'});
    if(r['point']!=p.id||r['digest']!=p.digest||r['bytes'] is! int||r['bytes']!=p.bytes){
      throw const BackupPublicationRejected();
    }
    final state=switch(r['status']){
      'absent'=>BackupRemoteState.absent,'reserved'=>BackupRemoteState.reserved,
      'verified'=>BackupRemoteState.verified,_=>throw const BackupPublicationRejected(),
    };
    return BackupRemoteReceipt(scope:scope,pointId:p.id,descriptorDigest:p.digest,state:state,bytes:p.bytes);
  }
  @override Future<void> reserve(BackupPoint p)async{
    final r=await _control(p,'reserve',{'status'});
    if(r['status']!='reserved'&&r['status']!='verified')throw const BackupPublicationRejected();
  }
  @override Future<void> commit(BackupPoint p)async{
    final r=await _control(p,'finalize',{'status','sequence'});
    final seq=r['sequence'];
    if(r['status']!='verified'||seq is! int||seq<1||seq>4096)throw const BackupPublicationRejected();
  }
  String _partPath(BackupPoint p,BackupPart part){
    _scope(p);
    final ordinal=p.parts.indexOf(part);
    if(ordinal<0||ordinal>25||part.length<1||part.length>CloudBackupPublisher.partBytes){
      throw const BackupPublicationRejected();
    }
    return '/v1/backup/${scope.vaultId}/${scope.epoch}/${p.id}/${p.digest}/part-${ordinal.toString().padLeft(3,'0')}';
  }
  @override Future<void> put(BackupPoint p,BackupPart part,Uint8List ciphertext)async{
    final path=_partPath(p,part);
    await _request(()async{
      if(ciphertext.length!=part.length||await cloudCipherDigest(ciphertext)!=part.digest)throw const BackupPublicationRejected();
      final r=_json(await binary.backupPut(leaseId:leaseId,path:path,body:ciphertext),{'status'});
      if(r['status']!='verified-part')throw const BackupPublicationRejected();
    });
  }
  @override Future<Uint8List> read(BackupPoint p,BackupPart part)async{
    final path=_partPath(p,part);
    return _request(()async{
      final bytes=await binary.backupGet(leaseId:leaseId,path:path,exactLength:part.length);
      if(bytes.length!=part.length||await cloudCipherDigest(bytes)!=part.digest){
        bytes.fillRange(0,bytes.length,0);throw const BackupPublicationRejected();
      }
      return bytes;
    });
  }
}
