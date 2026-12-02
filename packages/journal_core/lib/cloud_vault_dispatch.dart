part of 'journal_vault.dart';

/// R07-D3b3b: same-vault bounded dispatch bridge for rich-edit QA captures.
/// Unlike the earlier file queue fixture, no dual-write enqueue is required.
/// Caller serializes all fixture operations under the exclusive vault lease.
/// Port MUST bind verified account/epoch and authoritative lookup to exact
/// operation; no live HTTP, credentials, scheduling or media in this class.
class CloudVaultDispatchFixture {
  CloudVaultDispatchFixture({required this.capture,required this.port,this.injectFailure});
  final CloudVaultLocalCaptureFixture capture;
  final CloudDispatchPort port;
  final void Function(String)? injectFailure;
  bool _busy=false;
  static const maxAttempts=5;
  CloudVaultInboundFixture get _helper=>capture._helper;

  Map<String,Object?>? _read(String id){
    final db=_helper._open(true);
    try{
      db.execute('BEGIN');_helper._verify(db);
      final rows=db.select('SELECT * FROM cloud_local_capture WHERE operation_id=?',[id]);
      final result=rows.isEmpty?null:Map<String,Object?>.from(rows.single);
      db.execute('COMMIT');return result;
    }finally{db.close();}
  }

  /// Persist a compare-and-set transition before any remote write. Network
  /// requests never run inside SQLite transactions. A lost local ACK stops
  /// the step; the next call rereads state and performs independent lookup.
  void _transition(Map<String,Object?> before,String state,int attempts,int? sequence){
    final db=_helper._open(false);
    try{
      db.execute('BEGIN IMMEDIATE');
      try{
        _helper._verify(db);
        _helper._unfreeze(db,'cloud_local_capture','UPDATE',true);
        db.execute('UPDATE cloud_local_capture SET dispatch_state=?,attempts=?,remote_sequence=? WHERE operation_id=? AND digest=? AND dispatch_state=? AND attempts=? AND remote_sequence IS ?',
          [state,attempts,sequence,before['operation_id'],before['digest'],before['dispatch_state'],before['attempts'],before['remote_sequence']]);
        if(db.updatedRows!=1)throw const CloudInboundRejected();
        _helper._refreeze(db,'cloud_local_capture','UPDATE',true);
        _helper._verify(db);
        injectFailure?.call('before_dispatch_state_commit');db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_dispatch_state_commit');
    }finally{db.close();}
    final after=_read(before['operation_id'] as String);
    if(after==null||after['digest']!=before['digest']||after['dispatch_state']!=state||
      after['attempts']!=attempts||after['remote_sequence']!=sequence)throw const CloudInboundRejected();
  }

  /// One explicit attempt, with independent authoritative lookup BEFORE
  /// every commit and AFTER every attempted commit. A confirmed capture
  /// stays in the vault until the ordered inbound feed consumes its echo.
  Future<CloudDispatchResult> step(String operationId,Uint8List recoverySecret)async{
    if(_busy)throw const CloudInboundRejected();
    _busy=true;
    try{
      final operation=await capture.readCapture(operationId,recoverySecret);
      if(operation==null)return CloudDispatchResult.idle;
      final before=_read(operationId);
      if(before==null||before['digest']!=operation.digest)throw const CloudInboundRejected();
      // Projected bases are not independently dispatchable. Reopen and
      // require the earliest retained version and exact acknowledged base.
      final db=_helper._open(true);
      try{
        db.execute('BEGIN');_helper._verify(db);
        final h=operation.header;
        final head=db.select('SELECT operation_id FROM cloud_local_capture WHERE target_id=? ORDER BY local_version LIMIT 1',[h.targetId]).single;
        final map=db.select('SELECT remote_revision FROM cloud_entry_map WHERE target_id=?',[h.targetId]).single;
        final eligible=head['operation_id']==operationId&&map['remote_revision']==h.expectedRevision&&
          db.select('SELECT singleton FROM cloud_inbox_blocked').isEmpty;
        db.execute('COMMIT');
        if(!eligible)return CloudDispatchResult.retryDeferred;
      }finally{db.close();}
      final state=before['dispatch_state'],attempts=before['attempts'] as int;
      if(state=='confirmed')return CloudDispatchResult.verified;
      if(state=='conflict')return CloudDispatchResult.conflict;
      if(state=='paused')return CloudDispatchResult.paused;
      final first=await _lookup(operation);
      if(first==null)return CloudDispatchResult.uncertain;
      final result=_settle(operation,before,first);
      if(result!=null)return result;
      if(attempts>=maxAttempts){
        _transition(before,'paused',attempts,null);return CloudDispatchResult.paused;
      }
      _transition(before,'uncertain',attempts+1,null);
      // This fixture supports text only. No external object upload.
      if(operation.header.objects.isNotEmpty)throw const CloudInboundRejected();
      try{await port.commit(operation);}catch(_){/* outcome unknown */}
      final after=_read(operationId);
      if(after==null||after['digest']!=operation.digest||after['dispatch_state']!='uncertain'||
        after['attempts']!=attempts+1)throw const CloudInboundRejected();
      final second=await _lookup(operation);
      if(second==null)return CloudDispatchResult.uncertain;
      final settled=_settle(operation,after,second);
      if(settled!=null)return settled;
      if(attempts+1>=maxAttempts){
        _transition(after,'paused',attempts+1,null);return CloudDispatchResult.paused;
      }
      // Remain uncertain until the next explicit lookup; never loop here.
      return CloudDispatchResult.retryDeferred;
    }finally{_busy=false;}
  }

  Future<CloudLookup?> _lookup(SealedCloudOperation op)async{
    try{
      final result=await port.lookup(op);
      return result.matches(op)?result:null;
    }catch(_){return null;}
  }
  CloudDispatchResult? _settle(SealedCloudOperation op,Map<String,Object?> row,CloudLookup evidence){
    final attempts=row['attempts'] as int;
    if(evidence.confirmed){
      _transition(row,'confirmed',attempts,evidence.sequence);
      return CloudDispatchResult.verified;
    }
    if(evidence.revision>op.header.expectedRevision){
      _transition(row,'conflict',attempts,null);return CloudDispatchResult.conflict;
    }
    if(evidence.revision<op.header.expectedRevision)return CloudDispatchResult.uncertain;
    return null;
  }
}
