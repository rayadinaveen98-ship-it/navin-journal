/// R07-D5a: bounded gateway protocol adapter. No credentials or HTTP
/// client in Dart. Native exchange must enforce HTTPS fixed origin,
/// no redirects, response byte/deadline limits, and exact enrolled identity
/// before request and after response. Only fictional QA data until activation.
library;
import 'dart:convert';
import 'dart:typed_data';
import 'cloud_dispatcher.dart';
import 'cloud_inbound.dart';
import 'cloud_object_codec.dart';
import 'cloud_operation_codec.dart';

class CloudGatewayRejected implements Exception {
  const CloudGatewayRejected();
  @override String toString()=>'CloudGatewayRejected';
}

/// Opaque native lease identifier, never an identity token. Native owner
/// binds this to verified Firebase identity, consent, unlocked vault and
/// epoch. A stale lease may not be reused after sign-out or lock.
abstract interface class CloudGatewayExchange {
  /// Return only the exact HTTP 200 JSON body of the specified request.
  /// Native side must reject non-200, non-JSON, oversize, timeout, stale
  /// account/lease, redirects and unexpected origins. No hidden retries.
  Future<Uint8List> post({required String leaseId,required String path,
    required Uint8List body,required int maxResponseBytes});
  /// Independent current lease fence, not a cached token presence check.
  Future<bool> isCurrent(String leaseId);
}

/// Provider-neutral typed request adapter for existing /v1 gateway routes.
/// Text-only dispatch; media upload and native bridge are separate gates.
class CloudGatewayClient implements CloudDispatchPort,CloudFeedPort {
  CloudGatewayClient({required this.namespace,required this.leaseId,
    required this.exchange,required bool qaEnabled}):_enabled=qaEnabled{
    if(leaseId.isEmpty||leaseId.length>128)throw const CloudGatewayRejected();
  }
  final CloudNamespace namespace;
  final String leaseId;
  final CloudGatewayExchange exchange;
  final bool _enabled;
  bool _busy=false,_closed=false;
  static const maxJsonBytes=400*1024;

  bool _scope(CloudNamespace n)=>n.vaultId==namespace.vaultId&&n.epoch==namespace.epoch;
  void _check(CloudNamespace n){
    if(!_enabled||_closed||!_scope(n))throw const CloudGatewayRejected();
  }
  static Map<String,dynamic> _record(Object? value,Set<String> keys){
    if(value is! Map<String,dynamic>||value.length!=keys.length||
      !value.keys.toSet().containsAll(keys))throw const CloudGatewayRejected();
    return value;
  }
  static int _int(Object? value,int min,int max){
    if(value is! int||value<min||value>max)throw const CloudGatewayRejected();
    return value;
  }
  Future<Map<String,dynamic>> _post(String path,Map<String,Object> value,
    {int limit=maxJsonBytes})async{
    _check(namespace);
    if(_busy)throw const CloudGatewayRejected();
    _busy=true;
    Uint8List? body,response;
    try{
      if(!await exchange.isCurrent(leaseId)||_closed)throw const CloudGatewayRejected();
      final bytes=Uint8List.fromList(utf8.encode(jsonEncode(value)));body=bytes;
      if(bytes.isEmpty||bytes.length>maxJsonBytes)throw const CloudGatewayRejected();
      final reply=await exchange.post(leaseId:leaseId,path:path,body:bytes,maxResponseBytes:limit);
      response=reply;
      if(_closed||!await exchange.isCurrent(leaseId)||_closed||reply.isEmpty||reply.length>limit){
        throw const CloudGatewayRejected();
      }
      final decoded=jsonDecode(utf8.decode(reply));
      if(decoded is! Map<String,dynamic>)throw const CloudGatewayRejected();
      return decoded;
    }catch(_){throw const CloudGatewayRejected();}
    finally{
      if(body!=null)body.fillRange(0,body.length,0);
      if(response!=null)response.fillRange(0,response.length,0);
      _busy=false;
    }
  }
  @override Future<List<CloudObjectRef>> ensureObjects(SealedCloudOperation op)async{
    _check(op.header.namespace);
    if(op.header.objects.isNotEmpty||!await exchange.isCurrent(leaseId)||_closed)throw const CloudGatewayRejected();
    return const [];
  }
  @override Future<void> commit(SealedCloudOperation op)async{
    _check(op.header.namespace);
    if(op.header.objects.isNotEmpty)throw const CloudGatewayRejected();
    final r=await _post('/v1/commit',op.toMap(),limit:4096);
    // A commit response is never authoritative confirmation. A successful
    // call only indicates exact shape; dispatcher must independently lookup.
    _record(r,{'status','revision','sequence','digest'});
    if(r['status']!='confirmed'||r['digest']!=op.digest||
      _int(r['revision'],1,0x7fffffff)!=op.header.expectedRevision+1){
      throw const CloudGatewayRejected();
    }
    _int(r['sequence'],1,4096);
  }
  @override Future<CloudLookup> lookup(SealedCloudOperation op)async{
    _check(op.header.namespace);
    final r=await _post('/v1/lookup',op.toMap(),limit:4096);
    final confirmed=r['status']=='confirmed';
    if(confirmed){
      _record(r,{'status','revision','sequence','digest'});
      if(r['digest']!=op.digest)throw const CloudGatewayRejected();
    }else{
      _record(r,{'status','revision'});
      if(r['status']!='absent')throw const CloudGatewayRejected();
    }
    final h=op.header;
    // Server lookup verifies exact requested operation, digest, scope and
    // account; response scope is bound by that request/lease, not inferred
    // from untrusted caller JSON or a cached local revision.
    final result=CloudLookup(operationId:h.operationId,digest:op.digest,
      vaultId:namespace.vaultId,epoch:namespace.epoch,targetId:h.targetId,
      revision:_int(r['revision'],0,0x7fffffff),confirmed:confirmed,
      sequence:confirmed?_int(r['sequence'],1,4096):null);
    if(!result.matches(op))throw const CloudGatewayRejected();
    return result;
  }
  @override Future<CloudFeedRow> next(CloudNamespace n,int after)async{
    _check(n);_int(after,0,4096);
    final r=_record(await _post('/v1/feed',{...namespace.toMap(),'after':after}),{'head','sequence','operation'});
    final head=_int(r['head'],after,4096),sequence=_int(r['sequence'],after,head);
    if(r['operation']==null){
      if(head!=after||sequence!=after)throw const CloudGatewayRejected();
      return CloudFeedRow(head:head,sequence:sequence,operation:null);
    }
    if(sequence!=after+1)throw const CloudGatewayRejected();
    try{
      final op=await CloudOperationCodec().parse(_record(r['operation'],{'header','ciphertext','sha256'}));
      _check(op.header.namespace);
      if(!await exchange.isCurrent(leaseId)||_closed)throw const CloudGatewayRejected();
      return CloudFeedRow(head:head,sequence:sequence,operation:op);
    }catch(_){throw const CloudGatewayRejected();}
  }
  void close(){_closed=true;}
}
