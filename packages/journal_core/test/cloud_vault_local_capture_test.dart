import 'dart:io';
import 'package:navin_journal_core/cloud_backup_execution.dart';
import 'package:navin_journal_core/cloud_backup_schedule.dart';
import 'package:navin_journal_core/cloud_host_gate.dart';
import 'package:navin_journal_core/account_binding_store.dart';
import 'package:navin_journal_core/cloud_backup_publisher.dart';
import 'package:navin_journal_core/cloud_backup_gateway_client.dart';
import 'package:navin_journal_core/cloud_gateway_client.dart';
import 'dart:convert';
import 'dart:typed_data';
import 'package:test/test.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_core/cloud_inbound.dart';
import 'package:navin_journal_core/cloud_dispatcher.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/cloud_operation_codec.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final secret=Uint8List.fromList(List.filled(32,9));
const target='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',id='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const id2='cccccccccccccccccccccccccccccccc';
class Feed implements CloudFeedPort{
  Feed(this.op);
  final SealedCloudOperation op;
  @override Future<CloudFeedRow> next(CloudNamespace namespace,int after)async=>
    CloudFeedRow(head:1,sequence:1,operation:op);
}
class DispatchPort implements CloudDispatchPort{
  bool committed=false,offline=false,loseAck=false,wrong=false,neverCommit=false;
  int commits=0,revision=0,sequence=1;
  @override Future<List<CloudObjectRef>> ensureObjects(SealedCloudOperation op)async=>op.header.objects;
  @override Future<void> commit(SealedCloudOperation op)async{
    commits++;if(!neverCommit){committed=true;revision=op.header.expectedRevision+1;}
    if(loseAck)throw StateError('fixture');
  }
  @override Future<CloudLookup> lookup(SealedCloudOperation op)async{
    if(offline)throw StateError('fixture');
    return CloudLookup(operationId:op.header.operationId,digest:op.digest,
      vaultId:ns.vaultId,epoch:wrong?2:ns.epoch,targetId:op.header.targetId,
      revision:revision,confirmed:committed,sequence:committed?sequence:null);
  }
}
class ConflictPort implements CloudDispatchPort{
  ConflictPort(this.winner);
  final SealedCloudOperation winner;
  bool valid=true;
  @override Future<List<CloudObjectRef>> ensureObjects(SealedCloudOperation op)async=>throw StateError('unexpected');
  @override Future<void> commit(SealedCloudOperation op)async=>throw StateError('unexpected');
  @override Future<CloudLookup> lookup(SealedCloudOperation op)async{
    final won=op.digest==winner.digest;
    return CloudLookup(operationId:op.header.operationId,digest:op.digest,
      vaultId:ns.vaultId,epoch:ns.epoch,targetId:op.header.targetId,
      revision:valid?1:0,confirmed:won,sequence:won?1:null);
  }
}
class BackupExchangeFixture implements CloudGatewayExchange,BackupBinaryExchange {
  bool active=true,loseAck=false,corrupt=false;
  String state='absent';
  int uploads=0,finalizations=0;
  final Map<String,Uint8List> stored={};
  @override Future<bool> isCurrent(String leaseId)async=>active;
  Uint8List reply(Map<String,Object> value)=>Uint8List.fromList(utf8.encode(jsonEncode(value)));
  @override Future<Uint8List> post({required String leaseId,required String path,
    required Uint8List body,required int maxResponseBytes})async{
    final d=jsonDecode(utf8.decode(body)) as Map<String,dynamic>;
    if(path.endsWith('/lookup'))return reply({'status':state,'point':d['point'],
      'digest':await cloudCipherDigest(body),'bytes':(d['archiveLength'] as int)+(d['ledgerLength'] as int)});
    if(path.endsWith('/reserve')){state='reserved';return reply({'status':state});}
    if(path.endsWith('/finalize')){
      finalizations++;state='verified';
      if(loseAck)throw StateError('fixture acknowledgement lost');
      return reply({'status':state,'sequence':1});
    }
    throw StateError('unexpected route');
  }
  @override Future<Uint8List> backupPut({required String leaseId,required String path,required Uint8List body})async{
    uploads++;stored[path]=Uint8List.fromList(body);return reply({'status':'verified-part'});
  }
  @override Future<Uint8List> backupGet({required String leaseId,required String path,required int exactLength})async{
    final bytes=Uint8List.fromList(stored[path]!);if(corrupt)bytes[0]^=1;return bytes;
  }
}
void main(){
  late Directory root;
  late String path,entry;
  late TestVaultKey key;
  late MediaVaultKeys mediaKeys;
  late EncryptedMediaStore media;
  CloudVaultLocalCaptureFixture open({void Function(String)? fault})=>CloudVaultLocalCaptureFixture(
    path:path,key:key,media:media,namespace:ns,injectFailure:fault);
  Future<Map<String,dynamic>> inspect()=>CloudVaultPreparation.inspectFixture(path:path,key:key,media:media,vault:ns.vaultId,epoch:ns.epoch);
  Future<SealedCloudOperation> save({String operationId=id,int version=1,String mood='happy',String body='తెలుగు new',void Function(String)? fault})=>
    open(fault:fault).save(operationId:operationId,target:target,expectedLocalVersion:version,
      title:'New',body:body,eventAtMs:null,mood:mood,tags:['Cinema'],favorite:true,
      spans:[{'start':0,'end':2,'marks':['bold']}],recoverySecret:secret);
  setUp(()async{
    root=await Directory.systemTemp.createTemp('nj-local-capture-');path=root.path+'/vault.db';
    key=TestVaultKey.random();
    final v=JournalVault.open(path,key:key,create:true);
    try{entry=v.createEntry(journalId:v.createJournal('Fixture'),title:'Old',body:'Old body');}finally{v.close();}
    await MetadataMigration.prepareFixture(path:path,key:key);
    mediaKeys=await MediaVaultKeys.derive(Uint8List.fromList(List.filled(32,7)),ns.vaultId);
    media=EncryptedMediaStore(root:await Directory(root.path+'/media').create(),keys:mediaKeys);
    await MediaCatalogMigration.prepareFixture(path:path,key:key,media:media);
    await CloudVaultPreparation.prepareFixture(path:path,key:key,media:media,vault:ns.vaultId,epoch:1,targets:{target:entry});
  });
  tearDown(()async{mediaKeys.destroy();key.destroy();await root.delete(recursive:true);});
  test('local text, revision and exact encrypted capture commit together',()async{
    final op=await save();
    final reopened=await open().readCapture(id,secret);
    expect(reopened!.digest,op.digest);expect(reopened.bytes,op.bytes);
    final state=await inspect(),meta=state['metadata'] as Map;
    expect(meta['entries'][0]['body'],'తెలుగు new');
    expect(meta['revisions'][0]['body'],'Old body');
    expect(meta['annotations'][0]['favorite'],true);
    expect(state['mappings'][0]['local_version'],2);
    expect(state['mappings'][0]['remote_revision'],0);
    await expectLater(open().readCapture(id,Uint8List(32)),throwsA(isA<CloudOperationRejected>()));
  });
  test('failure before capture rolls back edit and ledger',()async{
    await expectLater(save(fault:(p){if(p=='after_local_edit_before_capture')throw StateError('fixture');}),throwsStateError);
    expect((await inspect())['metadata']['entries'][0]['body'],'Old body');
    expect(await open().readCapture(id,secret),isNull);
    expect((await save()).header.operationId,id);
  });
  test('lost ACK recovered by exact operation ID, no resealing',()async{
    await expectLater(save(fault:(p){if(p=='after_local_capture_commit')throw StateError('fixture');}),throwsStateError);
    final recovered=await open().readCapture(id,secret);
    expect(recovered,isNotNull);
    await expectLater(save(),throwsA(isA<CloudInboundRejected>()));
    expect((await open().readCapture(id,secret))!.digest,recovered!.digest);
  });
  test('unchanged local edit and unconfirmed echo both fail closed',()async{
    final op=await save();
    await expectLater(save(operationId:id2,version:2),throwsA(isA<CloudInboundRejected>()));
    final c=CloudInboundCoordinator(namespace:ns,feed:Feed(op),
      store:CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns),recoverySecret:secret);
    try{expect(await c.step(),CloudInboundResult.uncertain);}finally{c.close();}
    final state=await inspect();
    expect(state['metadata']['entries'][0]['version'],2);
    expect(state['checkpoint']['cursor'],0);
    expect((await open().readCapture(id,secret))!.digest,op.digest);
  });
  test('invalid metadata or stale local version leaves no capture',()async{
    await expectLater(save(version:2),throwsA(isA<CloudInboundRejected>()));
    await expectLater(save(mood:'invalid'),throwsA(isA<Exception>()));
    expect(await open().readCapture(id,secret),isNull);
    expect((await inspect())['metadata']['entries'][0]['version'],1);
  });
  test('dispatch lost ACK then exact ordered own echo retires capture without rewriting',()async{
    final op=await save(),port=DispatchPort()..loseAck=true;
    final bridge=CloudVaultDispatchFixture(capture:open(),port:port);
    expect(await bridge.step(id,secret),CloudDispatchResult.verified);
    expect(port.commits,1);
    expect(await bridge.step(id,secret),CloudDispatchResult.verified);
    expect(port.commits,1);
    expect((await open().readCapture(id,secret))!.digest,op.digest);
    final c=CloudInboundCoordinator(namespace:ns,feed:Feed(op),
      store:CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns),recoverySecret:secret);
    try{expect(await c.step(),CloudInboundResult.ownEcho);}finally{c.close();}
    final state=await inspect();
    expect(state['metadata']['entries'][0]['version'],2);
    expect(state['metadata']['revisions'],hasLength(1));
    expect(state['mappings'][0]['remote_revision'],1);
    expect(state['checkpoint']['cursor'],1);
    expect(await open().readCapture(id,secret),isNull);
    expect((await CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns).readCheckpoint()).last!.kind,CloudApplyKind.ownEcho);
  });
  test('offline or wrong identity lookup never dispatches',()async{
    await save();
    final port=DispatchPort()..offline=true;
    final bridge=CloudVaultDispatchFixture(capture:open(),port:port);
    expect(await bridge.step(id,secret),CloudDispatchResult.uncertain);
    port.offline=false;port.wrong=true;
    expect(await bridge.step(id,secret),CloudDispatchResult.uncertain);
    expect(port.commits,0);expect(await open().readCapture(id,secret),isNotNull);
  });
  test('bounded unchanged-base attempts pause and retain exact capture',()async{
    final op=await save(),port=DispatchPort()..neverCommit=true;
    for(var i=0;i<5;i++){
      final bridge=CloudVaultDispatchFixture(capture:open(),port:port);
      expect(await bridge.step(id,secret),i==4?CloudDispatchResult.paused:CloudDispatchResult.retryDeferred);
    }
    expect(await CloudVaultDispatchFixture(capture:open(),port:port).step(id,secret),CloudDispatchResult.paused);
    expect(port.commits,5);expect((await open().readCapture(id,secret))!.digest,op.digest);
  });
  test('competing remote revision prevents commit and preserves saved local data',()async{
    await save();
    final port=DispatchPort()..revision=1;
    expect(await CloudVaultDispatchFixture(capture:open(),port:port).step(id,secret),CloudDispatchResult.conflict);
    expect(port.commits,0);expect(await open().readCapture(id,secret),isNotNull);
    expect((await inspect())['metadata']['entries'][0]['body'],'తెలుగు new');
  });
  test('echo precommit fault rolls back receipt and capture removal',()async{
    final op=await save();
    expect(await CloudVaultDispatchFixture(capture:open(),port:DispatchPort()).step(id,secret),CloudDispatchResult.verified);
    final c=CloudInboundCoordinator(namespace:ns,feed:Feed(op),
      store:CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns,
        injectFailure:(p){if(p=='after_echo_before_commit')throw StateError('fixture');}),recoverySecret:secret);
    try{expect(await c.step(),CloudInboundResult.uncertain);}finally{c.close();}
    expect(await open().readCapture(id,secret),isNotNull);
    expect((await inspect())['checkpoint']['cursor'],0);
    final retry=CloudInboundCoordinator(namespace:ns,feed:Feed(op),
      store:CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns),recoverySecret:secret);
    try{expect(await retry.step(),CloudInboundResult.ownEcho);}finally{retry.close();}
  });

  test('three offline edits remain immutable and dispatch only after preceding echo',()async{
    const id3='dddddddddddddddddddddddddddddddd';
    final first=await save();
    final second=await save(operationId:id2,version:2,body:'Second offline');
    final third=await save(operationId:id3,version:3,body:'Third offline');
    expect([first.header.expectedRevision,second.header.expectedRevision,third.header.expectedRevision],[0,1,2]);
    expect((await open().readCapture(id,secret))!.bytes,first.bytes);
    expect((await open().readCapture(id2,secret))!.bytes,second.bytes);
    expect((await inspect())['metadata']['entries'][0]['body'],'Third offline');
    final port=DispatchPort();
    final bridge=CloudVaultDispatchFixture(capture:open(),port:port);
    expect(await bridge.step(id2,secret),CloudDispatchResult.retryDeferred);
    expect(port.commits,0);
    expect(await bridge.step(id,secret),CloudDispatchResult.verified);
    expect(await bridge.step(id3,secret),CloudDispatchResult.retryDeferred);
    final receiver=CloudInboundCoordinator(namespace:ns,feed:Feed(first),
      store:CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns),recoverySecret:secret);
    try{expect(await receiver.step(),CloudInboundResult.ownEcho);}finally{receiver.close();}
    final state=await inspect();
    expect(state['metadata']['entries'][0]['body'],'Third offline');
    expect(state['metadata']['entries'][0]['version'],4);
    expect(state['metadata']['revisions'],hasLength(3));
    expect(state['mappings'][0]['remote_revision'],1);
    expect(await open().readCapture(id,secret),isNull);
    expect((await open().readCapture(id2,secret))!.digest,second.digest);
    final next=DispatchPort()..revision=1..sequence=2;
    expect(await CloudVaultDispatchFixture(capture:open(),port:next).step(id2,secret),CloudDispatchResult.verified);
    expect(next.commits,1);
  });
  test('failed second offline save retains first capture and prior local revision',()async{
    final first=await save();
    await expectLater(save(operationId:id2,version:2,body:'Second offline',
      fault:(p){if(p=='after_local_edit_before_capture')throw StateError('fixture');}),throwsStateError);
    expect((await open().readCapture(id,secret))!.digest,first.digest);
    expect(await open().readCapture(id2,secret),isNull);
    expect((await inspect())['metadata']['entries'][0]['version'],2);
  });
  test('competing revision stops dispatch of later immutable operations',()async{
    await save();
    final second=await save(operationId:id2,version:2,body:'Second offline');
    final port=DispatchPort()..revision=1;
    final bridge=CloudVaultDispatchFixture(capture:open(),port:port);
    expect(await bridge.step(id,secret),CloudDispatchResult.conflict);
    expect(await bridge.step(id2,secret),CloudDispatchResult.retryDeferred);
    expect(port.commits,0);
    expect((await open().readCapture(id2,secret))!.digest,second.digest);
    expect((await inspect())['metadata']['entries'][0]['body'],'Second offline');
  });

  test('competing feed is durably latched and freezes dispatch without discarding pending edits',()async{
    final helper=CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns);
    final base=await helper.baseDigest(target);
    final first=await save();
    final second=await save(operationId:id2,version:2,body:'Second offline');
    final remote=await CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,
      operationId:'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',targetId:target,expectedRevision:0,objects:[]),secret,
      Uint8List.fromList(utf8.encode(jsonEncode({'format':'NJR-RICH-EDIT-1','baseDigest':base,
        'title':'Remote','body':'Remote body','eventAtMs':null,'mood':null,'tags':[],
        'favorite':false,'spans':[]}))));
    final receiver=CloudInboundCoordinator(namespace:ns,feed:Feed(remote),store:helper,recoverySecret:secret);
    try{expect(await receiver.step(),CloudInboundResult.conflictBlocked);
      expect(await receiver.step(),CloudInboundResult.conflictBlocked);}finally{receiver.close();}
    final reopened=CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns);
    expect((await reopened.readBlocked(secret))!.bytes,remote.bytes);
    await expectLater(reopened.readBlocked(Uint8List(32)),throwsA(isA<CloudOperationRejected>()));
    expect((await open().readCapture(id,secret))!.digest,first.digest);
    expect((await open().readCapture(id2,secret))!.digest,second.digest);
    final port=DispatchPort();
    expect(await CloudVaultDispatchFixture(capture:open(),port:port).step(id,secret),CloudDispatchResult.retryDeferred);
    expect(port.commits,0);
    final state=await inspect();
    expect(state['metadata']['entries'][0]['body'],'Second offline');
    expect(state['checkpoint']['cursor'],0);
  });
  test('fault while latching conflict rolls back and permits exact retry',()async{
    final first=await save();
    final remote=await CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,
      operationId:'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',targetId:target,expectedRevision:0,objects:[]),secret,
      Uint8List.fromList(utf8.encode('unsupported fixture mutation')));
    final failed=CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns,
      injectFailure:(p){if(p=='after_conflict_latch')throw StateError('fixture');});
    final receiver=CloudInboundCoordinator(namespace:ns,feed:Feed(remote),store:failed,recoverySecret:secret);
    try{expect(await receiver.step(),CloudInboundResult.uncertain);}finally{receiver.close();}
    final reopened=CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns);
    expect(await reopened.readBlocked(secret),isNull);
    expect((await open().readCapture(id,secret))!.digest,first.digest);
    final retry=CloudInboundCoordinator(namespace:ns,feed:Feed(remote),store:reopened,recoverySecret:secret);
    try{expect(await retry.step(),CloudInboundResult.conflictBlocked);}finally{retry.close();}
    expect((await reopened.readBlocked(secret))!.digest,remote.digest);
  });

  test('explicit conflict resolution preserves history and exact retired bytes',()async{
    final helper=CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns);
    final base=await helper.baseDigest(target);
    final first=await save();
    final second=await save(operationId:id2,version:2,body:'Second offline');
    final remote=await CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,
      operationId:'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',targetId:target,expectedRevision:0,objects:[]),secret,
      Uint8List.fromList(utf8.encode(jsonEncode({'format':'NJR-RICH-EDIT-1','baseDigest':base,
        'title':'Remote','body':'Remote body','eventAtMs':null,'mood':null,'tags':[],
        'favorite':false,'spans':[]}))));
    final receiver=CloudInboundCoordinator(namespace:ns,feed:Feed(remote),store:helper,recoverySecret:secret);
    try{expect(await receiver.step(),CloudInboundResult.conflictBlocked);}finally{receiver.close();}
    final port=ConflictPort(remote);
    final resolver=CloudVaultConflictFixture(capture:open(),port:port);
    await expectLater(resolver.preserveLocalHistoryAndAcceptRemote(expectedDigest:remote.digest,
      expectedLocalVersion:2,recoverySecret:secret),throwsA(isA<CloudInboundRejected>()));
    port.valid=false;
    await expectLater(resolver.preserveLocalHistoryAndAcceptRemote(expectedDigest:remote.digest,
      expectedLocalVersion:3,recoverySecret:secret),throwsA(isA<CloudInboundRejected>()));
    port.valid=true;
    final fault=CloudVaultConflictFixture(capture:open(),port:port,
      injectFailure:(p){if(p=='after_conflict_preservation')throw StateError('fixture');});
    await expectLater(fault.preserveLocalHistoryAndAcceptRemote(expectedDigest:remote.digest,
      expectedLocalVersion:3,recoverySecret:secret),throwsStateError);
    expect((await helper.readBlocked(secret))!.digest,remote.digest);
    expect((await inspect())['metadata']['entries'][0]['body'],'Second offline');
    expect(await resolver.readRetired(remote.digest,secret),isEmpty);
    await resolver.preserveLocalHistoryAndAcceptRemote(expectedDigest:remote.digest,
      expectedLocalVersion:3,recoverySecret:secret);
    final state=await inspect();
    expect(state['metadata']['entries'][0]['body'],'Remote body');
    expect((state['metadata']['revisions'] as List).map((r)=>r['body']),
      containsAll(['Old body','తెలుగు new','Second offline']));
    expect(state['checkpoint']['cursor'],1);
    expect(await open().readCapture(id,secret),isNull);
    expect(await open().readCapture(id2,secret),isNull);
    final preserved=await resolver.readRetired(remote.digest,secret);
    expect(preserved.map((p)=>p.digest),[first.digest,second.digest]);
    expect(preserved.first.bytes,first.bytes);
    await expectLater(save(operationId:id,version:4,body:'Cannot reuse ID'),throwsA(isA<CloudInboundRejected>()));
    expect(await helper.readBlocked(secret),isNull);
  });

  test('review, further local save during conflict, stale review, atomic keep-local rebase',()async{
    const thirdId='dddddddddddddddddddddddddddddddd';
    const rebaseId='ffffffffffffffffffffffffffffffff';
    final helper=CloudVaultInboundFixture(path:path,key:key,media:media,namespace:ns);
    final base=await helper.baseDigest(target);
    final first=await save();
    final second=await save(operationId:id2,version:2,body:'Second offline');
    final remote=await CloudOperationCodec().seal(CloudOperationHeader(namespace:ns,
      operationId:'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',targetId:target,expectedRevision:0,objects:[]),secret,
      Uint8List.fromList(utf8.encode(jsonEncode({'format':'NJR-RICH-EDIT-1','baseDigest':base,
        'title':'Remote','body':'Remote body','eventAtMs':null,'mood':null,'tags':[],
        'favorite':false,'spans':[]}))));
    final receiver=CloudInboundCoordinator(namespace:ns,feed:Feed(remote),store:helper,recoverySecret:secret);
    try{expect(await receiver.step(),CloudInboundResult.conflictBlocked);}finally{receiver.close();}
    final resolver=CloudVaultConflictFixture(capture:open(),port:ConflictPort(remote));
    final review=await resolver.review(secret);
    expect(review!['local']['body'],'Second offline');
    expect(review['remote']['body'],'Remote body');
    final third=await save(operationId:thirdId,version:3,body:'Writing continues');
    expect(await CloudVaultDispatchFixture(capture:open(),port:DispatchPort()).step(id,secret),CloudDispatchResult.retryDeferred);
    await expectLater(resolver.keepLocal(expectedDigest:remote.digest,expectedLocalVersion:3,
      newOperationId:rebaseId,recoverySecret:secret),throwsA(isA<CloudInboundRejected>()));
    final updated=await resolver.review(secret);
    expect(updated!['localVersion'],4);
    final failure=CloudVaultConflictFixture(capture:open(),port:ConflictPort(remote),
      injectFailure:(p){if(p=='after_conflict_preservation')throw StateError('fixture');});
    await expectLater(failure.keepLocal(expectedDigest:remote.digest,expectedLocalVersion:4,
      newOperationId:rebaseId,recoverySecret:secret),throwsStateError);
    expect(await open().readCapture(rebaseId,secret),isNull);
    expect((await helper.readBlocked(secret))!.digest,remote.digest);
    await resolver.keepLocal(expectedDigest:remote.digest,expectedLocalVersion:4,
      newOperationId:rebaseId,recoverySecret:secret);
    final state=await inspect();
    expect(state['metadata']['entries'][0]['body'],'Writing continues');
    expect(state['metadata']['entries'][0]['version'],6);
    expect((state['metadata']['revisions'] as List).map((r)=>r['body']),
      containsAll(['Old body','తెలుగు new','Second offline','Writing continues','Remote body']));
    expect(state['checkpoint']['cursor'],1);
    final retired=await resolver.readRetired(remote.digest,secret);
    expect(retired.map((p)=>p.digest),[first.digest,second.digest,third.digest]);
    final fresh=await open().readCapture(rebaseId,secret);
    expect(fresh!.header.expectedRevision,1);
    expect(await resolver.review(secret),isNull);
  });

  test('paired backup preserves pending encrypted operations and rejects swapped archive',()async{
    const point='dddddddddddddddddddddddddddddddd';
    final first=await save();
    final second=await save(operationId:id2,version:2,body:'Second offline');
    final a=await Directory(root.path+'/backup-a').create();
    final receipt=await CloudBackupFixture.exportPair(path:path,key:key,media:media,
      scope:ns,pointId:point,recoverySecret:secret,spool:a);
    expect(receipt.containsKey('ledger'),false);
    final verified=await CloudBackupFixture.verifyPair(spool:a,scope:ns,pointId:point,recoverySecret:secret);
    final ledger=verified['ledger'] as Map;
    final rows=ledger['cloud_local_capture'] as List;
    expect(rows.map((r)=>r['digest']),[first.digest,second.digest]);
    expect(jsonDecode(rows.first['wire'] as String),first.toMap());
    expect((await inspect())['metadata']['entries'][0]['body'],'Second offline');
    await expectLater(CloudBackupFixture.verifyPair(spool:a,scope:ns,pointId:point,recoverySecret:Uint8List(32)),throwsA(isA<ArchiveRejected>()));
    await expectLater(CloudBackupFixture.verifyPair(spool:a,scope:ns,pointId:'ffffffffffffffffffffffffffffffff',recoverySecret:secret),throwsA(isA<ArchiveRejected>()));
    final b=await Directory(root.path+'/backup-b').create();
    await CloudBackupFixture.exportPair(path:path,key:key,media:media,scope:ns,
      pointId:'ffffffffffffffffffffffffffffffff',recoverySecret:secret,spool:b);
    await File(b.path+'/journal.njr').copy(a.path+'/journal.njr');
    await expectLater(CloudBackupFixture.verifyPair(spool:a,scope:ns,pointId:point,recoverySecret:secret),throwsA(isA<ArchiveRejected>()));
  });
  test('interrupted pair is not verified and cannot overwrite provisional files',()async{
    final op=await save();
    final spool=await Directory(root.path+'/interrupted-backup').create();
    const point='dddddddddddddddddddddddddddddddd';
    Future<Map<String,dynamic>> export({void Function(String)? fault})=>CloudBackupFixture.exportPair(
      path:path,key:key,media:media,scope:ns,pointId:point,recoverySecret:secret,spool:spool,injectFailure:fault);
    await expectLater(export(fault:(p){if(p=='after_cloud_backup_archive_verified')throw StateError('fixture');}),throwsStateError);
    await expectLater(CloudBackupFixture.verifyPair(spool:spool,scope:ns,pointId:point,recoverySecret:secret),throwsA(isA<ArchiveRejected>()));
    await expectLater(export(),throwsA(isA<ArchiveRejected>()));
    expect((await open().readCapture(id,secret))!.digest,op.digest);
  });

  test('paired restore retains history and encrypted ledger without restoring cloud queue',()async{
    const point='dddddddddddddddddddddddddddddddd';
    final first=await save();
    await save(operationId:id2,version:2,body:'Second offline');
    final spool=await Directory(root.path+'/restore-source').create();
    final receipt=await CloudBackupFixture.exportPair(path:path,key:key,media:media,
      scope:ns,pointId:point,recoverySecret:secret,spool:spool);
    final destinationKey=TestVaultKey.random();
    const destinationId='99999999999999999999999999999999';
    final hex=destinationKey.hex;
    final raw=Uint8List.fromList(List.generate(32,(i)=>int.parse(hex.substring(i*2,i*2+2),radix:16)));
    final keys=await MediaVaultKeys.derive(raw,destinationId);raw.fillRange(0,raw.length,0);
    try{
      final result=await CloudBackupFixture.prepareRestore(spool:spool,privateParent:root,
        destinationKey:destinationKey,destinationVaultId:destinationId,scope:ns,pointId:point,recoverySecret:secret);
      expect(result.cloudAuthorized,false);
      expect(result.archiveDigest,receipt['archive']['sha256']);
      final restoredMedia=EncryptedMediaStore(root:result.candidate.mediaDirectory,keys:keys);
      final restored=await MediaCatalogMigration.inspectFixture(path:result.candidate.databasePath,
        key:destinationKey,media:restoredMedia,includeRetired:true);
      expect(restored.textMetadata['entries'],(await inspect())['metadata']['entries']);
      expect(restored.textMetadata['revisions'],(await inspect())['metadata']['revisions']);
      expect(await File(result.directory.path+'/cloud-ledger.enc').readAsBytes(),
        await File(spool.path+'/cloud-ledger.enc').readAsBytes());
      await expectLater(CloudVaultPreparation.inspectFixture(path:result.candidate.databasePath,
        key:destinationKey,media:restoredMedia,vault:ns.vaultId,epoch:1),throwsA(isA<JournalUnavailable>()));
      expect((await open().readCapture(id,secret))!.digest,first.digest);
    }finally{keys.destroy();destinationKey.destroy();}
  });
  test('restore interruption never publishes or changes source vault',()async{
    final first=await save();
    const point='dddddddddddddddddddddddddddddddd';
    final spool=await Directory(root.path+'/restore-source').create();
    await CloudBackupFixture.exportPair(path:path,key:key,media:media,
      scope:ns,pointId:point,recoverySecret:secret,spool:spool);
    final destinationKey=TestVaultKey.random();
    try{
      await expectLater(CloudBackupFixture.prepareRestore(spool:spool,privateParent:root,
        destinationKey:destinationKey,destinationVaultId:'99999999999999999999999999999999',
        scope:ns,pointId:point,recoverySecret:secret,
        injectFailure:(p){if(p=='after_cloud_restore_content')throw StateError('fixture');}),throwsA(isA<ArchiveRejected>()));
      expect((await root.list().toList()).where((f)=>f.path.contains('.navin-cloud-quarantine-')),isEmpty);
      expect((await open().readCapture(id,secret))!.digest,first.digest);
    }finally{destinationKey.destroy();}
  });

  test('backup client reconciles lost finalization response and refuses corrupt readback',()async{
    await save();
    final spool=await Directory(root.path+'/publish-fixture').create();
    const point='dddddddddddddddddddddddddddddddd',lease='eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee';
    await CloudBackupFixture.exportPair(path:path,key:key,media:media,scope:ns,pointId:point,
      recoverySecret:secret,spool:spool);
    final exchange=BackupExchangeFixture()..corrupt=true;
    final client=CloudBackupGatewayClient(scope:ns,leaseId:lease,exchange:exchange,binary:exchange,qaEnabled:true);
    final publisher=CloudBackupPublisher(client);
    Future<BackupPublishResult> publish()=>publisher.publish(spool:spool,scope:ns,pointId:point,recoverySecret:secret);
    expect(await publish(),BackupPublishResult.uncertain);
    expect(exchange.finalizations,0);
    exchange.corrupt=false;exchange.loseAck=true;
    expect(await publish(),BackupPublishResult.verified);
    expect(exchange.finalizations,1);
    final count=exchange.uploads;
    expect(await publish(),BackupPublishResult.verified);
    expect(exchange.uploads,count);
    client.close();
    expect(await publish(),BackupPublishResult.uncertain);
    expect(exchange.uploads,count);
  });

  test('foreground backup execution records attempt before transfer and reconciles after reopen',()async{
    await save();
    final scheduleDir=await Directory(root.path+'/schedule').create();
    final spoolRoot=await Directory(root.path+'/spools').create();
    final dek=Uint8List.fromList(List.filled(32,8));
    Future<BackupScheduleStore> openSchedule()=>BackupScheduleStore.open(root:scheduleDir,scope:ns,deviceDek:dek);
    var schedule=await openSchedule();
    final binding=VaultAccountBinding(project:'navin-journal',uid:'fixture',subject:'fixture-google');
    final host=CloudHostGate()..update(CloudHostEvidence(qaEnabled:true,foreground:true,unlocked:true,
      binding:binding,confirmedAccount:binding,consentedScope:ns,vaultScope:ns,
      recoveryConfirmed:true,maintenance:false,uncertain:false));
    final exchange=BackupExchangeFixture()..corrupt=true;
    final client=CloudBackupGatewayClient(scope:ns,leaseId:'eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee',
      exchange:exchange,binary:exchange,qaEnabled:true);
    var now=DateTime.utc(2026,12,2,10);
    var wifi=false;
    CloudBackupExecution execution()=>CloudBackupExecution(schedule:schedule,host:host,port:client,
      network:()async=>BackupNetwork(online:true,wifi:wifi),spoolRoot:spoolRoot,
      path:path,key:key,media:media,clock:()=>now);
    try{
      expect(await execution().step(recoverySecret:secret),BackupExecutionResult.disabled);
      expect(await execution().step(recoverySecret:secret,manual:true),BackupExecutionResult.deferred);
      wifi=true;
      expect(await execution().step(recoverySecret:secret,manual:true),BackupExecutionResult.needsReconciliation);
      final pending=schedule.state.pendingPoint;
      expect(pending,isNotNull);expect(schedule.state.lastVerifiedAt,isNull);
      schedule.close();schedule=await openSchedule();
      expect(schedule.state.pendingPoint,pending);
      exchange.corrupt=false;exchange.loseAck=true;
      now=now.add(const Duration(minutes:1));
      expect(await execution().step(recoverySecret:secret),BackupExecutionResult.verified);
      expect(schedule.state.lastPoint,pending);expect(schedule.state.lastVerifiedAt,now);
      expect(schedule.state.pending,false);
      expect((await spoolRoot.list().toList()),hasLength(1));
      expect(await execution().step(recoverySecret:secret,manual:true),BackupExecutionResult.uncertain);
      expect(exchange.finalizations,1);
      expect(await execution().cleanupVerifiedSpool(recoverySecret:secret),true);
      expect(await spoolRoot.list().isEmpty,true);
      expect(schedule.state.lastVerifiedAt,now);
    }finally{schedule.close();host.close();client.close();dek.fillRange(0,dek.length,0);}
  });

}
