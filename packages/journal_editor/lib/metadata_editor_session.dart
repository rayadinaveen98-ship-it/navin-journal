/// QA-only metadata autosave adapter. Uses the existing debounce/conflict
/// state machine without changing legacy editor storage behavior.
library;
import 'dart:convert';
import 'dart:math';
import 'package:navin_journal_autosave_spike/draft_autosave.dart';
import 'metadata_storage_worker.dart';

/// An immutable snapshot: canonical JSON carries annotations alongside exact
/// title/body in memory only. Never use a plaintext persistence sidecar.
class MetadataDraft {
  final DraftContent content;
  MetadataDraft({
    required String title,required String body,required int? eventAtMs,
    required String? mood,required List<String> tags,required bool favorite,
    required List<Map<String,dynamic>> spans,
  }):content=DraftContent(title:title,body:body,metadata:jsonEncode({
    'eventAtMs':eventAtMs,'mood':mood,'tags':tags,'favorite':favorite,
    'spans':[for(final s in spans){'start':s['start'],'end':s['end'],'marks':s['marks']}],
  }));
  MetadataDraft._(this.content);
  Map<String,Object?> get fields => {
    'title':content.title,'body':content.body,
    ...Map<String,Object?>.from(jsonDecode(content.metadata!) as Map),
  };
  factory MetadataDraft.fromRead(Map<String,dynamic> read){
    final e=read['entry'] as Map;
    final rows=(read['annotations'] as List).where((a)=>a['version']==e['version']&&a['entryId']==e['id']);
    final a=rows.isEmpty?null:rows.single as Map;
    return MetadataDraft(title:e['title'] as String,body:e['body'] as String,
      eventAtMs:e['eventAtMs'] as int?,mood:a?['mood'] as String?,
      tags:List<String>.from(a?['tags'] as List? ?? const []),
      favorite:a?['favorite']==true,
      spans:[for(final s in a?['spans'] as List? ?? const [])Map<String,dynamic>.from(s as Map)]);
  }
  static MetadataDraft blank()=>MetadataDraft(title:'',body:'',eventAtMs:null,
    mood:null,tags:[],favorite:false,spans:[]);
}

class _MetadataCommitPort implements DraftCommitPort {
  final MetadataStorageWorker worker;
  final String journalId;
  bool unknownAcknowledgement=false;
  _MetadataCommitPort(this.worker,this.journalId);
  @override
  Future<CommitReceipt> commit({required String entryId,required int expectedVersion,required DraftContent content}) async {
    if(unknownAcknowledgement || worker.requiresReopen)throw const MetadataWorkerUnknownAcknowledgement();
    final fields={'entryId':entryId,'journalId':journalId,...MetadataDraft._(content).fields};
    try{
      if(expectedVersion==0){
        await worker.createEntry(fields);
        return CommitReceipt(entryId,1);
      }
      final next=await worker.edit({...fields,'expectedVersion':expectedVersion});
      // The engine returns the same version only after an exact content and
      // annotation comparison inside its write transaction.
      if(next==expectedVersion)return CommitReceipt(entryId,next,verifiedUnchanged:true);
      if(next!=expectedVersion+1){
        unknownAcknowledgement=true;
        throw const MetadataWorkerUnknownAcknowledgement();
      }
      return CommitReceipt(entryId,next);
    }on MetadataWorkerConflict{
      throw const DraftConflict();
    }on MetadataWorkerUnknownAcknowledgement{
      unknownAcknowledgement=true;
      rethrow;
    }
  }
}

/// An exact saved revision to show beside the local draft before approval.
class MetadataConflictVersion {
  const MetadataConflictVersion._(this.entryId,this.journalId,this.version,this.draft);
  final String entryId,journalId;
  final int version;
  final MetadataDraft draft;
}

class _CopyAttempt {
  const _CopyAttempt(this.operationId,this.review,this.snapshot,this.expected);
  final String operationId;
  final MetadataConflictVersion review;
  final MetadataDraft snapshot;
  final int expected;
}

/// One host-owned editor session at a time. No active vault switch. The host
/// must keep the same ID through an unknown create acknowledgement.
class MetadataEditorSession {
  final String journalId;
  final DraftAutosaveController _controller;
  final _MetadataCommitPort _port;
  _CopyAttempt? _attempt;
  bool _reviewBusy=false,_separateCopyClosed=false;
  bool get copyAttempted=>_attempt!=null;
  MetadataEditorSession._(this.journalId,this._controller,this._port);
  String get entryId=>_controller.entryId;
  MetadataDraft get draft=>MetadataDraft._(_controller.draft);
  SaveIndicator get indicator=>_controller.indicator;
  bool get isComposing=>_controller.isComposing;
  bool get hasConflict=>_controller.hasUnresolvedConflict;
  bool get requiresReconciliation=>_port.unknownAcknowledgement || _port.worker.requiresReopen;

  static String newEntryId(){
    final random=Random.secure();
    return List.generate(16,(_)=>random.nextInt(256).toRadixString(16).padLeft(2,'0')).join();
  }
  static Future<MetadataEditorSession> open({
    required MetadataStorageWorker worker,required String journalId,
    String? existingEntryId,String? reservedNewId,
    Duration debounce=const Duration(milliseconds:400),
    void Function(SaveIndicator)? onIndicator,
  }) async{
    if(existingEntryId!=null && reservedNewId!=null)throw ArgumentError('Ambiguous entry identity');
    final port=_MetadataCommitPort(worker,journalId);
    var initial=MetadataDraft.blank();
    var version=0;
    final id=existingEntryId??reservedNewId??newEntryId();
    if(existingEntryId!=null){
      final read=await worker.entry(id);
      final entry=read['entry'] as Map;
      if(entry['id']!=id || entry['journalId']!=journalId || entry['deletedAtMs']!=null) {
        throw const MetadataWorkerUnavailable();
      }
      initial=MetadataDraft.fromRead(read);
      version=entry['version'] as int;
    }
    return MetadataEditorSession._(journalId,DraftAutosaveController(
      entryId:id,storage:port,initial:initial.content,committedVersion:version,
      debounce:debounce,onIndicator:onIndicator),port);
  }
  void update(MetadataDraft value){
    if(_attempt!=null||_reviewBusy||_separateCopyClosed)throw StateError('Draft is held for conflict verification');
    // Prevent treating unsaved metadata-only blank drafts as persisted.
    // Existing pages cannot be reduced to blank by this QA interface.
    if(value.content.isBlank && (indicator.databaseVersion>0 ||
       value.content.metadata!=MetadataDraft.blank().content.metadata)){
      throw ArgumentError('A page needs text before saving metadata');
    }
    _controller.updateContent(value.content);
  }
  void startComposition()=>_controller.startComposition();
  void endComposition()=>_controller.endComposition();
  Future<void> flush()=>_controller.flush();
  Future<bool> closeSafely() async{
    if(requiresReconciliation)return false;
    return _controller.closeSafely();
  }
  /// A review is read-only. Refuse moved, trashed or stale records.
  Future<MetadataConflictVersion> readConflict() async {
    if(!hasConflict||isComposing||requiresReconciliation||_reviewBusy||_separateCopyClosed||
       indicator.databaseVersion<1)throw const MetadataWorkerUnavailable();
    if(_attempt!=null)return _attempt!.review;
    final read=await _port.worker.entry(entryId);
    final e=read['entry'] as Map;
    if(e['id']!=entryId||e['journalId']!=journalId||e['deletedAtMs']!=null||
       (e['version'] as int)<=indicator.databaseVersion)throw const MetadataWorkerUnavailable();
    return MetadataConflictVersion._(entryId,journalId,e['version'] as int,MetadataDraft.fromRead(read));
  }

  /// Explicit keep-both decision. After sending a copy request, only readback
  /// is permitted, unless storage reports a definite precommit conflict.
  /// Never marks the original as saved. The draft stays frozen after an
  /// ambiguous acknowledgement; do not issue a second copy request.
  Future<bool> preserveReviewedConflict(MetadataConflictVersion reviewed) async{
    if(!hasConflict||isComposing||requiresReconciliation||_reviewBusy||_separateCopyClosed||
      draft.content.isBlank||reviewed.entryId!=entryId||reviewed.journalId!=journalId||
      reviewed.version<=indicator.databaseVersion)return false;
    _reviewBusy=true;
    try{
      var attempt=_attempt;
      if(attempt==null){
        attempt=_CopyAttempt('edit-'+newEntryId(),reviewed,draft,indicator.databaseVersion);
        _attempt=attempt;
        try{
          await _port.worker.preserveConflict({'operationId':attempt.operationId,'sourceEntryId':entryId,
            'journalId':journalId,'expectedOriginalVersion':attempt.expected,
            'competingVersion':reviewed.version,...attempt.snapshot.fields});
        }on MetadataWorkerConflict{
          // The storage transaction rejected the write; the new operation
          // had no prior receipt. Explicitly refresh review before retry.
          _attempt=null;
          rethrow;
        }
        // For unknown ACK retain the attempt and draft. The poisoned worker
        // cannot safely reconcile until a host-owned reopen is provided.
      }else if(attempt.review.version!=reviewed.version){
        return false;
      }
      final confirmedAttempt=attempt;
      final source=await _port.worker.entry(entryId);
      final receipts=(source['receipts'] as List).where((r)=>
        r['operationId']==confirmedAttempt.operationId&&r['sourceEntryId']==entryId&&
        r['journalId']==journalId&&r['expectedOriginalVersion']==confirmedAttempt.expected&&
        r['competingOriginalVersion']==confirmedAttempt.review.version).toList();
      if(receipts.length!=1)return false;
      final id=receipts.single['copyEntryId'] as String;
      if(id==entryId)return false;
      final copy=await _port.worker.entry(id);
      final e=copy['entry'] as Map;
      if(e['id']!=id||e['journalId']!=journalId||e['deletedAtMs']!=null||e['version']!=1||
        MetadataDraft.fromRead(copy).content!=confirmedAttempt.snapshot.content||
        draft.content!=confirmedAttempt.snapshot.content||isComposing)return false;
      _separateCopyClosed=_controller.closeAfterVerifiedSeparateCopy(confirmedAttempt.snapshot.content);
      return _separateCopyClosed;
    }finally{_reviewBusy=false;}
  }
}
