/// Isolated prepared schema-3 QA storage bridge. No automatic migration,
/// no active consumer activation. Host must exclusively own fixture vault.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:isolate';
import 'dart:io';
import 'package:navin_journal_core/encrypted_media_store.dart';
import 'package:navin_journal_core/chunked_media_codec.dart';
import 'dart:typed_data';
import 'metadata_discovery_query.dart';
import 'editor_save_checkpoint.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'package:navin_journal_recovery_archive_spike/recovery_archive.dart';

class MetadataWorkerUnavailable implements Exception {
  const MetadataWorkerUnavailable();
  @override String toString() => 'MetadataWorkerUnavailable';
}
class MetadataWorkerConflict implements Exception {
  const MetadataWorkerConflict();
  @override String toString() => 'MetadataWorkerConflict';
}
class MetadataWorkerUnknownAcknowledgement implements Exception {
  const MetadataWorkerUnknownAcknowledgement();
  @override String toString() => 'MetadataWorkerUnknownAcknowledgement';
}

/// One in-flight command, no automatic retries. A timeout poisons the
/// connection. Close waits for the worker to finish before reopening.
class MetadataStorageWorker {
  final SendPort _commands;
  final ReceivePort _exitPort;
  final Future<void> _exited;
  bool _busy = false, _closed = false, _poisoned = false;
  final bool mediaFixture;
  bool _mediaReaderOpen=false;
  MetadataStorageWorker._(this._commands, this._exitPort, this._exited,{required this.mediaFixture,required bool recoveryPending}):_recoveryPending=recoveryPending;
  bool _recoveryPending;
  bool get recoveryPending=>_recoveryPending;
  bool get requiresReopen => _poisoned;
  bool get busy => _busy||_mediaReaderOpen;

  static Future<MetadataStorageWorker> open(String path, {required TestVaultKey key}) => _open(path,key:key);
  /// Fixture only; caller owns the exclusive vault lease and verified root.
  static Future<MetadataStorageWorker> openMediaFixture(String path,{required TestVaultKey key,
    required String mediaRoot,required String vaultId})=>
    _open(path,key:key,mediaRoot:mediaRoot,vaultId:vaultId);
  static Future<MetadataStorageWorker> _open(String path,{required TestVaultKey key,
    String? mediaRoot,String? vaultId}) async {
    final hex = key.hex;
    final raw = Uint8List.fromList(List.generate(32,
      (i) => int.parse(hex.substring(i*2,i*2+2), radix:16)));
    final material = TransferableTypedData.fromList([raw]);
    raw.fillRange(0,raw.length,0);
    final ready = ReceivePort(), exit = ReceivePort();
    final exited = exit.first.then<void>((_) {});
    Isolate? isolate;
    try {
      isolate = await Isolate.spawn(_metadataLoop, [ready.sendPort,path,material,mediaRoot,vaultId],
        onExit:exit.sendPort, errorsAreFatal:true);
      final result = await Future.any<Object?>([
        ready.first, exited.then<Object?>((_) => null),
      ]).timeout(const Duration(seconds:60));
      if(result is! List||result.length!=2||result[0] is! SendPort||result[1] is! bool)throw const MetadataWorkerUnavailable();
      return MetadataStorageWorker._(result[0] as SendPort,exit,exited,mediaFixture:mediaRoot!=null,recoveryPending:result[1] as bool);
    } catch (_) {
      // Startup performs reads only, not migration or mutation.
      isolate?.kill(priority:Isolate.immediate);
      exit.close();
      throw const MetadataWorkerUnavailable();
    } finally { ready.close(); }
  }

  Future<Object?> _call(String action, Map<String,Object?> fields,{Duration timeout=const Duration(seconds:60)}) async {
    if (_closed || _poisoned || _busy || (_mediaReaderOpen && action!='media_read_at' && action!='media_reader_close')) throw const MetadataWorkerUnavailable();
    _busy = true;
    final reply = ReceivePort();
    try {
      _commands.send([reply.sendPort,action,fields]);
      final result = await Future.any<Object?>([
        reply.first,_exited.then<Object?>((_) => null),
      ]).timeout(timeout);
      if (result is! Map) {
        _poisoned = true;
        throw const MetadataWorkerUnknownAcknowledgement();
      }
      if (result['ok'] == true) return result['value'];
      if (result['code'] == 'conflict') throw const MetadataWorkerConflict();
      // A storage failure is not an assertion that no commit occurred.
      _poisoned = true;
      throw const MetadataWorkerUnknownAcknowledgement();
    } on TimeoutException {
      _poisoned = true;
      throw const MetadataWorkerUnknownAcknowledgement();
    } finally { reply.close(); _busy = false; }
  }

  Future<Map<String,dynamic>> catalog() async =>
    Map<String,dynamic>.from(await _call('catalog',{}) as Map);
  Future<Map<String,dynamic>> discover(Map<String,Object?> filters) async =>
    Map<String,dynamic>.from(await _call('discover',filters) as Map);
  Future<Map<String,dynamic>> entry(String id) async =>
    Map<String,dynamic>.from(await _call('entry',{'entryId':id}) as Map);
  Future<void> purgePage(String id,int version,int deletedAtMs) async{
    await _call('purge_page',{'entryId':id,'expectedVersion':version,'expectedDeletedAtMs':deletedAtMs});
  }
  Future<void> purgeJournal(String id,int deletedAtMs,Map<String,int> versions) async{
    await _call('purge_journal',{'journalId':id,'expectedDeletedAtMs':deletedAtMs,'expectedVersions':versions});
  }
  Future<void> removeMedia(String entryId,int version,String id,String digest) async{
    await _call('remove_media',{'entryId':entryId,'expectedVersion':version,'id':id,'expectedDigest':digest});
  }
  Future<void> attachMedia({required String id,required String entryId,required int expectedVersion,
    required String name,required String mime,required Uint8List bytes}) async{
    if(mediaFixture)throw const MetadataWorkerUnavailable();
    await _call('attach_media',{'id':id,'entryId':entryId,'expectedVersion':expectedVersion,
      'name':name,'mime':mime,'bytes':TransferableTypedData.fromList([bytes])});
  }
  Future<Uint8List> readMedia(String entryId,String id) async {
    if(mediaFixture)throw const MetadataWorkerUnavailable();
    final result=await _call('read_media',{'entryId':entryId,'id':id});
    return (result as TransferableTypedData).materialize().asUint8List();
  }
  /// One outstanding pull per chunk, bounded transfers, no source URI or
  /// key crossing the transport. Close waits for worker exit on unknown ACK.
  Future<void> importMediaFixture({required String id,required String entryId,
    required int expectedVersion,required String name,required String mime,
    required int length,required MediaRead read})async{
    if(!mediaFixture||_closed||_poisoned||_busy)throw const MetadataWorkerUnavailable();
    MediaBlobIdentity(entryId:entryId,attachmentId:id,plaintextLength:length);
    MediaFileManifest.validateLabel(name,mime);
    final port=ReceivePort();
    var ended=false,serving=false;
    final subscription=port.listen((dynamic request)async{
      if(request is! List||request.length!=2||request[0] is! SendPort)return;
      final reply=request[0] as SendPort,maximum=request[1];
      if(ended||serving||maximum is! int||maximum<1||maximum>ChunkedMediaCodec.chunkBytes){
        reply.send(null);return;
      }
      serving=true;
      Uint8List? bytes;
      try{
        bytes=await read(maximum);
        if(ended||bytes.length>maximum){reply.send(null);return;}
        reply.send(TransferableTypedData.fromList([bytes]));
      }catch(_){reply.send(null);}
      finally{bytes?.fillRange(0,bytes.length,0);serving=false;}
    });
    try{
      await _call('import_media_fixture',{'id':id,'entryId':entryId,
        'expectedVersion':expectedVersion,'name':name,'mime':mime,'length':length,
        'pull':port.sendPort},timeout:const Duration(minutes:5));
    }finally{ended=true;await subscription.cancel();port.close();}
  }

  /// Sequential read into a bounded consumer. Data is provisional until
  /// successful completion; no media decoding/playback inside this worker.
  Future<void> streamMediaFixture(String entryId,String id,MediaWrite sink)async{
    if(!mediaFixture||_closed||_poisoned||_busy)throw const MetadataWorkerUnavailable();
    final port=ReceivePort();
    var ended=false,serving=false;
    final subscription=port.listen((dynamic request)async{
      if(request is! List||request.length!=2||request[0] is! SendPort||
        request[1] is! TransferableTypedData)return;
      final reply=request[0] as SendPort;
      final bytes=(request[1] as TransferableTypedData).materialize().asUint8List();
      if(ended||serving||bytes.isEmpty||bytes.length>ChunkedMediaCodec.chunkBytes){
        bytes.fillRange(0,bytes.length,0);reply.send(false);return;
      }
      serving=true;
      try{await sink(bytes);reply.send(!ended);}
      catch(_){reply.send(false);}
      finally{bytes.fillRange(0,bytes.length,0);serving=false;}
    });
    try{
      await _call('stream_media_fixture',{'entryId':entryId,'id':id,'sink':port.sendPort},
        timeout:const Duration(minutes:5));
    }finally{ended=true;await subscription.cancel();port.close();}
  }

  /// Fixture preview session. Locks out every other worker command until
  /// closed, so catalog retirement/lock/erase cannot race the reader.
  Future<Map<String,dynamic>> openMediaReaderFixture(String entryId,String id)async{
    if(!mediaFixture||_mediaReaderOpen)throw const MetadataWorkerUnavailable();
    final result=await _call('media_reader_open',{'entryId':entryId,'id':id},
      timeout:const Duration(minutes:5));
    _mediaReaderOpen=true;
    return Map<String,dynamic>.from(result as Map);
  }
  Future<Uint8List> readMediaAtFixture(int offset,int maximum)async{
    if(!_mediaReaderOpen||offset<0||maximum<1||maximum>ChunkedMediaCodec.chunkBytes){
      throw const MetadataWorkerUnavailable();
    }
    final result=await _call('media_read_at',{'offset':offset,'maximum':maximum});
    return (result as TransferableTypedData).materialize().asUint8List();
  }
  Future<void> closeMediaReaderFixture()async{
    if(!_mediaReaderOpen)return;
    await _call('media_reader_close',{});
    _mediaReaderOpen=false;
  }

  Future<void> attachPublishedFixture(Map<String,Object?> manifest,int expectedVersion) async{
    if(!mediaFixture)throw const MetadataWorkerUnavailable();
    await _call('attach_published',{'manifest':Map<String,Object?>.of(manifest),'expectedVersion':expectedVersion});
  }
  Future<List<String>> mediaInventoryFixture() async{
    if(!mediaFixture)throw const MetadataWorkerUnavailable();
    return List<String>.from(await _call('media_inventory',{}) as List);
  }
  Future<int> saveEditor(Map<String,Object?> fields)async{
    try{return await _call('editor_save',fields) as int;}
    on MetadataWorkerUnknownAcknowledgement{_recoveryPending=true;rethrow;}
  }
  Future<Map<String,Object?>?> pendingEditorSave()async{
    final value=await _call('editor_pending',{});
    return value==null?null:Map<String,Object?>.from(value as Map);
  }
  Future<bool> recoverEditorSave()async{
    final result=await _call('editor_recover',{})==true;
    if(result)_recoveryPending=false;
    return result;
  }
  Future<int> edit(Map<String,Object?> fields) async =>
    await _call('edit',fields) as int;
  Future<void> createEntry(Map<String,Object?> fields) async { await _call('create_entry',fields); }
  Future<int> changeEntry(Map<String,Object?> fields) async =>
    await _call('change_entry',fields) as int;
  Future<String> preserveConflict(Map<String,Object?> fields) async =>
    await _call('conflict_copy',fields) as String;
  Future<void> createJournal(Map<String,Object?> fields) async { await _call('create_journal',fields); }
  Future<void> changeJournal(Map<String,Object?> fields) async { await _call('change_journal',fields); }
  Future<void> updateProfile({required String expectedName,required String? expectedDefault,
    required String name,required String? defaultJournalId}) async {
    await _call('profile',{'expectedName':expectedName,'expectedDefault':expectedDefault,
      'name':name,'defaultJournalId':defaultJournalId});
  }
  Future<void> updateCover({required String journalId,required String expectedCover,required String cover}) async {
    await _call('cover',{'journalId':journalId,'expectedCover':expectedCover,'cover':cover});
  }
  Future<void> reorder({required List<String> expectedOrder,required List<String> newOrder}) async {
    await _call('reorder',{'expectedOrder':expectedOrder,'newOrder':newOrder});
  }
  /// Internal fixture-only private spool export. The host owns the
  /// exclusive lease and spool path; never accept an external URI or path.
  Future<Map<String,dynamic>> exportV5SpoolFixture(RecoveryKey recoveryKey,String spoolPath)async{
    if(!mediaFixture)throw const MetadataWorkerUnavailable();
    final bytes=recoveryKey.snapshot();
    try{
      return Map<String,dynamic>.from(await _call('export_v5_spool',
        {'key':TransferableTypedData.fromList([bytes]),'path':spoolPath},
        timeout:const Duration(minutes:20)) as Map);
    }finally{bytes.fillRange(0,bytes.length,0);}
  }
  Future<Uint8List> exportV4(RecoveryKey recoveryKey) async {
    if(mediaFixture)throw const MetadataWorkerUnavailable();
    final bytes = recoveryKey.snapshot();
    try {
      final value = await _call('export',{'key':TransferableTypedData.fromList([bytes])});
      return (value as TransferableTypedData).materialize().asUint8List();
    } finally { bytes.fillRange(0,bytes.length,0); }
  }
  /// A poisoned worker can be closed once the local await has returned.
  /// Never force-kill a running mutation; wait for its actual exit.
  Future<void> close() async {
    if (_closed) { await _exited; return; }
    if (_busy) throw const MetadataWorkerUnavailable();
    _closed = true;
    _commands.send([null,'close',<String,Object?>{}]);
    await _exited;
    _exitPort.close();
  }
}

Future<void> _metadataLoop(List<Object?> init) async {
  final ready = init[0] as SendPort;
  final raw = (init[2] as TransferableTypedData).materialize().asUint8List();
  TestVaultKey? key;
  MediaVaultKeys? mediaKeys;
  VerifiedMediaReader? reader;
  EditorSaveCheckpoint? checkpoint;
  ReceivePort? commands;
  try {
    final ownedKey = TestVaultKey.fromBytes(raw);
    key = ownedKey;
    final mediaRoot=init[3] as String?;
    EncryptedMediaStore? media;
    if(mediaRoot!=null){
      final derived=await MediaVaultKeys.derive(raw,init[4] as String);
      mediaKeys=derived;media=EncryptedMediaStore(root:Directory(mediaRoot),keys:derived);
    }
    final saveCheckpoint=await EditorSaveCheckpoint.open(File(init[1] as String).parent,raw);
    checkpoint=saveCheckpoint;
    raw.fillRange(0,raw.length,0);
    final store = MetadataFixtureStore(path:init[1] as String,key:ownedKey,mediaFixture:media);
    final projection=await store.readProjection();
    if(media!=null){
      final names=(await media.inventory()).toSet();
      for(final record in projection['attachments'] as List){
        if(!names.contains((record['id'] as String)+'.njm'))throw const JournalUnavailable();
      }
    }
    final port = ReceivePort();
    commands = port;
    ready.send([port.sendPort,await saveCheckpoint.pending()]);
    await for (final dynamic request in port) {
      if (request is! List || request.length != 3) continue;
      final action = request[1];
      if (action == 'close') break;
      final reply = request[0];
      if (reply is! SendPort) continue;
      try {
        final data = Map<String,Object?>.from(request[2] as Map);
        Object? result;
        if(action=='editor_pending'){
          result=await saveCheckpoint.read();
        }else if(action=='editor_recover'){
          if(reader!=null)throw const JournalUnavailable();
          final pending=await saveCheckpoint.read();
          if(pending==null){result=true;}
          else if(await _editorState(store,pending)==null){result=false;}
          else{
            await saveCheckpoint.promotePendingStage(pending);
            result=await _reconcileEditorSave(store,saveCheckpoint,pending)!=null;
          }
        }else if(action=='editor_save'){
          if(reader!=null||await saveCheckpoint.pending())throw const JournalUnavailable();
          final frozen=EditorSaveCheckpoint.validate(data);
          final state=await _editorState(store,frozen);
          if(state==null)throw const JournalConflict();
          await saveCheckpoint.prepare(frozen);
          final version=await _reconcileEditorSave(store,saveCheckpoint,frozen);
          if(version==null)throw const JournalUnavailable();
          result=version;
        }else if(await saveCheckpoint.pending()&&!{'catalog','entry','discover'}.contains(action)){
          throw const JournalUnavailable();
        }else if(action=='media_reader_open'){
          if(reader!=null)throw const JournalUnavailable();
          final opened=await store.openMediaReaderFixture(data['entryId'] as String,data['id'] as String);
          reader=opened;
          result={'length':opened.length,'mime':opened.manifest.mime,'name':opened.manifest.name};
        }else if(action=='media_read_at'){
          final current=reader;
          if(current==null)throw const JournalUnavailable();
          final bytes=await current.readAt(data['offset'] as int,data['maximum'] as int);
          try{result=TransferableTypedData.fromList([bytes]);}
          finally{bytes.fillRange(0,bytes.length,0);}
        }else if(action=='media_reader_close'){
          await reader?.close();reader=null;
        }else{
          if(reader!=null)throw const JournalUnavailable();
          result=await _dispatchMetadata(store,action as String,data);
        }
        reply.send({'ok':true,'value':result});
      } on JournalConflict {
        reply.send({'ok':false,'code':'conflict'});
      } catch (_) {
        reply.send({'ok':false,'code':'storage'});
      }
    }
  } catch (_) { ready.send(null); }
  finally { try{await reader?.close();}finally{raw.fillRange(0,raw.length,0); key?.destroy(); mediaKeys?.destroy(); checkpoint?.close(); commands?.close();} }
}


// Current exact saved snapshot or a verified writable base. Never replay
// against a moved/trashed page or competing version.
Future<({int version,bool exact})?> _editorState(MetadataFixtureStore s,Map<String,Object?> d)async{
  final state=await s.readProjection(),id=d['entryId'],journal=d['journalId'],expected=d['expectedVersion'] as int;
  final writable=(state['journals'] as List).where((j)=>j['id']==journal&&j['archived']==false&&j['deletedAtMs']==null);
  if(writable.length!=1)return null;
  final entries=(state['entries'] as List).where((e)=>e['id']==id).toList();
  if(entries.isEmpty)return expected==0?(version:0,exact:false):null;
  final e=entries.single as Map;
  if(e['journalId']!=journal||e['deletedAtMs']!=null)return null;
  final version=e['version'] as int;
  if(version!=expected&&version!=expected+1)return null;
  final annotations=(state['annotations'] as List).where((a)=>a['entryId']==id&&a['version']==version);
  final a=annotations.isEmpty?null:annotations.single as Map;
  final exact=e['title']==d['title']&&e['body']==d['body']&&e['eventAtMs']==d['eventAtMs']&&
    a?['mood']==d['mood']&&(a?['favorite']==true)==d['favorite']&&
    jsonEncode(a?['tags']??[])==jsonEncode(d['tags'])&&jsonEncode(a?['spans']??[])==jsonEncode(d['spans']);
  if(version==expected+1&&!exact)return null;
  return (version:version,exact:exact);
}
Future<int?> _reconcileEditorSave(MetadataFixtureStore s,EditorSaveCheckpoint checkpoint,Map<String,Object?> d)async{
  final before=await _editorState(s,d);
  if(before==null)return null;
  final expected=d['expectedVersion'] as int;
  var version=before.version;
  if(!before.exact){
    if(version!=expected)return null;
    if(expected==0){
      await _dispatchMetadata(s,'create_entry',d);version=1;
    }else{version=await _dispatchMetadata(s,'edit',d) as int;}
  }
  final after=await _editorState(s,d);
  if(after==null||!after.exact||after.version!=version||
    (version!=expected+1&&!(expected>0&&version==expected)))throw const JournalUnavailable();
  await checkpoint.clearVerified(d);
  return version;
}

Future<Object?> _dispatchMetadata(MetadataFixtureStore s,String action,Map<String,Object?> d) async {
  String str(String k) => d[k] as String;
  int number(String k) => d[k] as int;
  List<String> strings(String k) => List<String>.from(d[k] as List);
  List<Map<String,dynamic>> spans() => [
    for(final item in d['spans'] as List) Map<String,dynamic>.from(item as Map),
  ];
  switch (action) {
    case 'catalog':
      final state = await s.readProjection();
      final entries = state['entries'] as List;
      final versions = {for (final e in entries) e['id']:e['version']};
      return {'journals':state['journals'],'journalPresentation':state['journalPresentation'],
        'profile':state['profile'],'entries':[
          for(final e in entries) Map<String,dynamic>.from(e as Map)..remove('body'),
        ],'annotations':[
          for(final a in state['annotations'] as List)
            if(versions[a['entryId']]==a['version'])
              Map<String,dynamic>.from(a as Map)..remove('spans'),
        ]};
    case 'discover':
      return queryMetadataDiscovery(await s.readProjection(),query:d['query'] as String? ?? '',
        journalId:d['journalId'] as String?,mood:d['mood'] as String?,tag:d['tag'] as String?,
        favoritesOnly:d['favoritesOnly']==true,fromMs:d['fromMs'] as int?,beforeMs:d['beforeMs'] as int?,
        anniversaryMonth:d['anniversaryMonth'] as int?,anniversaryDay:d['anniversaryDay'] as int?,
        beforeYear:d['beforeYear'] as int?,offset:d['offset'] as int? ?? 0,limit:d['limit'] as int? ?? 30);
    case 'entry':
      final state = await s.readProjection();
      final id = str('entryId');
      final entry = (state['entries'] as List).singleWhere((e)=>e['id']==id);
      return {'entry':entry,'revisions':(state['revisions'] as List).where((r)=>r['entryId']==id).toList(),
        'annotations':(state['annotations'] as List).where((a)=>a['entryId']==id).toList(),
        'attachments':[for(final a in state['attachments'] as List) if(a['entryId']==id)
          Map<String,dynamic>.from(a as Map)..remove('data')],
        'receipts':(state['conflictCopyReceipts'] as List).where((r)=>r['sourceEntryId']==id||r['copyEntryId']==id).toList()};
    case 'purge_page':
      await s.purgePage(entryId:str('entryId'),expectedVersion:number('expectedVersion'),
        expectedDeletedAtMs:number('expectedDeletedAtMs'));return null;
    case 'purge_journal':
      await s.purgeJournal(journalId:str('journalId'),expectedDeletedAtMs:number('expectedDeletedAtMs'),
        expectedVersions:Map<String,int>.from(d['expectedVersions'] as Map));return null;
    case 'remove_media':
      await s.removeMedia(entryId:str('entryId'),expectedVersion:number('expectedVersion'),
        id:str('id'),expectedDigest:str('expectedDigest'));return null;
    case 'attach_media':
      final bytes=(d['bytes'] as TransferableTypedData).materialize().asUint8List();
      try{await s.attachMedia(id:str('id'),entryId:str('entryId'),expectedVersion:number('expectedVersion'),
        name:str('name'),mime:str('mime'),bytes:bytes);return null;}
      finally{bytes.fillRange(0,bytes.length,0);}
    case 'import_media_fixture':
      final pull=d['pull'] as SendPort;
      await s.importMediaFixture(id:str('id'),entryId:str('entryId'),
        expectedVersion:number('expectedVersion'),name:str('name'),mime:str('mime'),
        length:number('length'),read:(maximum)async{
          final response=ReceivePort();
          try{
            pull.send([response.sendPort,maximum]);
            final value=await response.first.timeout(const Duration(seconds:30));
            if(value is! TransferableTypedData)throw const JournalUnavailable();
            return value.materialize().asUint8List();
          }finally{response.close();}
        });
      return null;
    case 'stream_media_fixture':
      final sink=d['sink'] as SendPort;
      await s.streamMediaFixture(entryId:str('entryId'),id:str('id'),sink:(bytes)async{
        final response=ReceivePort();
        try{
          sink.send([response.sendPort,TransferableTypedData.fromList([bytes])]);
          if(await response.first.timeout(const Duration(seconds:30))!=true){
            throw const JournalUnavailable();
          }
        }finally{response.close();}
      });
      return null;
    case 'attach_published':
      await s.attachPublished(record:Map<String,Object?>.from(d['manifest'] as Map),expectedVersion:number('expectedVersion'));return null;
    case 'media_inventory':
      return s.mediaInventory();
    case 'read_media':
      if(s.mediaFixture!=null)throw const JournalUnavailable();
      final state=await s.read();
      final entry=(state['entries'] as List).singleWhere((e)=>e['id']==str('entryId'));
      final journal=(state['journals'] as List).singleWhere((j)=>j['id']==entry['journalId']);
      if(entry['deletedAtMs']!=null||journal['deletedAtMs']!=null)throw const JournalUnavailable();
      final row=(state['attachments'] as List).singleWhere((a)=>a['entryId']==str('entryId')&&a['id']==str('id'));
      final bytes=base64Decode(row['data'] as String);
      try{return TransferableTypedData.fromList([bytes]);}
      finally{bytes.fillRange(0,bytes.length,0);}
    case 'edit':
      return s.editEntry(entryId:str('entryId'),expectedVersion:number('expectedVersion'),
        title:str('title'),body:str('body'),eventAtMs:d['eventAtMs'] as int?,
        mood:d['mood'] as String?,tags:strings('tags'),favorite:d['favorite'] as bool,spans:spans());
    case 'create_entry':
      await s.createEntry(entryId:str('entryId'),journalId:str('journalId'),
        title:str('title'),body:str('body'),eventAtMs:d['eventAtMs'] as int?,
        mood:d['mood'] as String?,tags:strings('tags'),favorite:d['favorite'] as bool,spans:spans());
      return null;
    case 'change_entry':
      return s.changeEntry(entryId:str('entryId'),expectedVersion:number('expectedVersion'),
        operation:str('operation'),destinationJournalId:d['destinationJournalId'] as String?,revision:d['revision'] as int?);
    case 'conflict_copy':
      return s.preserveConflictCopy(operationId:str('operationId'),sourceEntryId:str('sourceEntryId'),
        journalId:str('journalId'),expectedOriginalVersion:number('expectedOriginalVersion'),
        competingVersion:number('competingVersion'),title:str('title'),body:str('body'),eventAtMs:d['eventAtMs'] as int?,
        mood:d['mood'] as String?,tags:strings('tags'),favorite:d['favorite'] as bool,spans:spans());
    case 'create_journal':
      await s.createJournal(journalId:str('journalId'),name:str('name'),cover:str('cover'));
      return null;
    case 'change_journal':
      await s.changeJournal(journalId:str('journalId'),expectedName:str('expectedName'),
        expectedArchived:d['expectedArchived'] as bool,expectedDeletedAtMs:d['expectedDeletedAtMs'] as int?,
        operation:str('operation'),name:d['name'] as String?);
      return null;
    case 'profile':
      await s.updateProfile(expectedName:str('expectedName'),expectedDefault:d['expectedDefault'] as String?,
        name:str('name'),defaultJournalId:d['defaultJournalId'] as String?);
      return null;
    case 'cover':
      await s.updateCover(journalId:str('journalId'),expectedCover:str('expectedCover'),cover:str('cover'));
      return null;
    case 'reorder':
      await s.reorder(expectedOrder:strings('expectedOrder'),newOrder:strings('newOrder'));
      return null;
    case 'export_v5_spool':
      final media=s.mediaFixture;
      if(media==null)throw const JournalUnavailable();
      final raw=(d['key'] as TransferableTypedData).materialize().asUint8List();
      RecoveryKey? recovery;
      try{
        final owned=RecoveryKey.fromBytes(raw);recovery=owned;
        return await MediaArchiveFixtureStore.exportVerifiedSpool(path:s.path,key:s.key,
          media:media,recoveryKey:owned,spool:File(str('path')));
      }finally{raw.fillRange(0,raw.length,0);recovery?.destroy();}
    case 'export':
      final raw = (d['key'] as TransferableTypedData).materialize().asUint8List();
      RecoveryKey? key;
      try {
        final ownedKey = RecoveryKey.fromBytes(raw);
        key = ownedKey;
        final archive = await s.exportV4(ownedKey);
        try { return TransferableTypedData.fromList([archive]); }
        finally { archive.fillRange(0,archive.length,0); }
      } finally { raw.fillRange(0,raw.length,0); key?.destroy(); }
    default: throw const MetadataWorkerUnavailable();
  }
}
