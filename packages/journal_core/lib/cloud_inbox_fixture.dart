/// R07-D3a: isolated encrypted transactional inbox for fictional text
/// fixtures only. Never open an existing journal database with this class.
/// No actual journal schema migration, media, echo acknowledgement, or
/// conflict resolution. The host must own an exclusive private-root lease.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:sqlite3/sqlite3.dart';
import 'package:navin_journal_encrypted_spike/encrypted_journal_spike.dart';
import 'cloud_inbound.dart';
import 'cloud_object_codec.dart';
import 'cloud_operation_codec.dart';

class CloudInboxFixture implements CloudInboundStore {
  CloudInboxFixture({required this.path,required this.namespace,
    required this.key,this.injectFailure});
  final String path;
  final CloudNamespace namespace;
  /// Independent fixture database key, never a portable cloud secret.
  final TestVaultKey key;
  final void Function(String)? injectFailure;
  static const _marker='NJR-CLOUD-INBOX-FIXTURE-1';
  static const _maxHistory=16*1024*1024;
  static const _maxText=64*1024;
  static const _ddl=[
    'CREATE TABLE identity(marker TEXT NOT NULL,vault TEXT NOT NULL,epoch INTEGER NOT NULL) STRICT',
    'CREATE TABLE checkpoint(id INTEGER PRIMARY KEY CHECK(id=1),cursor INTEGER NOT NULL,head INTEGER NOT NULL) STRICT',
    'CREATE TABLE target(id TEXT PRIMARY KEY NOT NULL,revision INTEGER NOT NULL,body TEXT NOT NULL,draft TEXT) STRICT',
    'CREATE TABLE receipt(sequence INTEGER PRIMARY KEY,head INTEGER NOT NULL,operation_id TEXT NOT NULL UNIQUE,digest TEXT NOT NULL,target_id TEXT NOT NULL,revision INTEGER NOT NULL,wire TEXT NOT NULL) STRICT',
    'CREATE TABLE blocked(id INTEGER PRIMARY KEY CHECK(id=1),sequence INTEGER NOT NULL,head INTEGER NOT NULL,operation_id TEXT NOT NULL,digest TEXT NOT NULL,wire TEXT NOT NULL) STRICT',
  ];

  static bool _id(String value)=>value.length==32&&RegExp(r'^[a-f0-9]{32}$').hasMatch(value);
  Database _open({bool initialize=false,bool readOnly=false}){
    if(FileSystemEntity.typeSync(path,followLinks:false)!=FileSystemEntityType.file){
      throw const CloudInboundRejected();
    }
    final db=sqlite3.open(path,mode:readOnly?OpenMode.readOnly:OpenMode.readWrite);
    try{
      final supported=db.select('PRAGMA cipher');
      if(supported.isEmpty||supported.first.columnAt(0)==null)throw CryptoBackendUnavailable();
      db.execute("PRAGMA cipher = 'chacha20'");
      db.execute("PRAGMA hexkey = '${key.hex}'");
      db.select('SELECT name FROM sqlite_master LIMIT 1');
      db.execute('PRAGMA temp_store = MEMORY');
      db.execute('PRAGMA busy_timeout = 5000');
      if(!initialize)_verify(db);
      if(!readOnly){
        db.execute('PRAGMA journal_mode = WAL');
        db.execute('PRAGMA synchronous = FULL');
      }
      return db;
    }catch(_){db.close();throw const CloudInboundRejected();}
  }
  void _verify(Database db){
    if(db.userVersion!=1)throw const CloudInboundRejected();
    final schema=db.select("SELECT sql FROM sqlite_master WHERE name NOT LIKE 'sqlite_%' ORDER BY sql")
      .map((r)=>r['sql']).toList();
    final expected=_ddl.toList()..sort();
    if(jsonEncode(schema)!=jsonEncode(expected))throw const CloudInboundRejected();
    final rows=db.select('SELECT * FROM identity');
    if(rows.length!=1||rows.single['marker']!=_marker||
      rows.single['vault']!=namespace.vaultId||rows.single['epoch']!=namespace.epoch){
      throw const CloudInboundRejected();
    }
  }
  /// Explicit fresh-only bootstrap. An interrupted initialization is blocked,
  /// never overwritten or silently recreated.
  void create(){
    File(path).createSync(exclusive:true);
    final db=_open(initialize:true);
    try{
      db.execute('BEGIN IMMEDIATE');
      try{
        for(final sql in _ddl){db.execute(sql);}
        db.execute('INSERT INTO identity VALUES(?,?,?)',[_marker,namespace.vaultId,namespace.epoch]);
        db.execute('INSERT INTO checkpoint VALUES(1,0,0)');
        db.userVersion=1;
        _verify(db);
        db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
    }finally{db.close();}
  }

  CloudInboundCheckpoint _checkpoint(Database db){
    final rows=db.select('SELECT * FROM checkpoint');
    if(rows.length!=1||rows.single['id']!=1)throw const CloudInboundRejected();
    final cursor=rows.single['cursor'] as int,head=rows.single['head'] as int;
    final stats=db.select('SELECT COUNT(*) AS n,COALESCE(MIN(sequence),0) AS first,COALESCE(MAX(sequence),0) AS last,COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM receipt').single;
    if(cursor<0||cursor>4096||stats['n']!=cursor||stats['last']!=cursor||
      stats['first']!=(cursor==0?0:1)||(stats['bytes'] as int)>_maxHistory){
      throw const CloudInboundRejected();
    }
    CloudApplyReceipt? last;
    if(cursor>0){
      final row=db.select('SELECT * FROM receipt WHERE sequence=?',[cursor]).single;
      last=CloudApplyReceipt(sequence:cursor,head:row['head'] as int,
        operationId:row['operation_id'] as String,digest:row['digest'] as String,
        targetId:row['target_id'] as String,revision:row['revision'] as int,
        kind:CloudApplyKind.applied);
    }
    final result=CloudInboundCheckpoint(namespace:namespace,cursor:cursor,highWater:head,last:last);
    if(!result.validFor(namespace))throw const CloudInboundRejected();
    return result;
  }
  @override Future<CloudInboundCheckpoint> readCheckpoint()async{
    final db=_open(readOnly:true);
    try{
      db.execute('BEGIN');
      final result=_checkpoint(db);
      db.execute('COMMIT');return result;
    }finally{db.close();}
  }
  bool _same(CloudInboundCheckpoint a,CloudInboundCheckpoint b){
    if(!a.validFor(namespace)||a.cursor!=b.cursor||a.highWater!=b.highWater)return false;
    final x=a.last,y=b.last;
    if(x==null||y==null)return x==null&&y==null;
    return x.operationId==y.operationId&&x.digest==y.digest&&x.targetId==y.targetId&&
      x.revision==y.revision&&x.kind==y.kind;
  }
  String _decodeText(Uint8List payload){
    final text=utf8.decode(payload),m=jsonDecode(text);
    if(m is! Map<String,dynamic>||m.length!=2||m['format']!='NJR-FIXTURE-TEXT-1'||
      m['body'] is! String||jsonEncode(m)!=text)throw const CloudInboundRejected();
    final body=m['body'] as String;
    if(utf8.encode(body).length>_maxText)throw const CloudInboundRejected();
    return body;
  }
  /// Fixture-only dirty draft simulation. Draft and current body are distinct.
  /// No automatic discard or rebase is exposed.
  void markDraft(String targetId,String body){
    if(!_id(targetId)||utf8.encode(body).length>_maxText)throw const CloudInboundRejected();
    final db=_open();
    try{
      db.execute('UPDATE target SET draft=? WHERE id=?',[body,targetId]);
      if(db.updatedRows!=1)throw const CloudInboundRejected();
    }finally{db.close();}
  }
  Map<String,Object?>? inspectTarget(String id){
    final db=_open(readOnly:true);
    try{
      final rows=db.select('SELECT revision,body,draft FROM target WHERE id=?',[id]);
      return rows.isEmpty?null:Map<String,Object?>.from(rows.single);
    }finally{db.close();}
  }
  String? blockedDigest(){
    final db=_open(readOnly:true);
    try{
      final rows=db.select('SELECT digest FROM blocked');
      return rows.isEmpty?null:rows.single['digest'] as String;
    }finally{db.close();}
  }

  @override Future<CloudApplyKind> applyNext({required CloudInboundCheckpoint expected,
    required CloudFeedRow row,required SealedCloudOperation operation,
    required Uint8List payload})async{
    // The coordinator already authenticated payload and routing header.
    // This fixture port is private to that trusted caller, not a public API.
    final h=operation.header;
    if(h.namespace.vaultId!=namespace.vaultId||h.namespace.epoch!=namespace.epoch||
      row.operation?.digest!=operation.digest||row.sequence!=expected.cursor+1||
      row.head<expected.highWater||row.head<row.sequence||row.head>4096){
      throw const CloudInboundRejected();
    }
    final wire=jsonEncode(operation.toMap());
    final wireSize=utf8.encode(wire).length;
    if(wireSize>CloudOperationCodec.maxWireBytes)throw const CloudInboundRejected();
    String? body;
    if(h.objects.isEmpty){
      try{body=_decodeText(payload);}catch(_){/* unsupported: preserve ciphertext and block */}
    }
    final db=_open();
    try{
      db.execute('BEGIN IMMEDIATE');
      late CloudApplyKind kind;
      try{
        final current=_checkpoint(db);
        if(!_same(expected,current)||db.select('SELECT sequence FROM receipt WHERE operation_id=?',
          [h.operationId]).isNotEmpty)throw const CloudInboundRejected();
        final blocked=db.select('SELECT * FROM blocked');
        if(blocked.isNotEmpty){
          final previous=blocked.single;
          if(previous['sequence']!=row.sequence||previous['operation_id']!=h.operationId||
            previous['digest']!=operation.digest||previous['wire']!=wire||
            row.head<(previous['head'] as int))throw const CloudInboundRejected();
          db.execute('UPDATE blocked SET head=? WHERE id=1',[row.head]);
          kind=CloudApplyKind.conflictBlocked;
        }else{
          final records=db.select('SELECT * FROM target WHERE id=?',[h.targetId]);
          final old=records.isEmpty?null:records.single;
          final revision=old==null?0:old['revision'] as int;
          final history=db.select('SELECT COALESCE(SUM(length(CAST(wire AS BLOB))),0) AS bytes FROM receipt').single['bytes'] as int;
          if(history+wireSize>_maxHistory)throw const CloudInboundRejected();
          if(body==null||revision!=h.expectedRevision||old?['draft']!=null){
            // Store the exact remote ciphertext inside the encrypted DB;
            // keep local body/draft and checkpoint completely unchanged.
            db.execute('INSERT INTO blocked VALUES(1,?,?,?,?,?)',
              [row.sequence,row.head,h.operationId,operation.digest,wire]);
            kind=CloudApplyKind.conflictBlocked;
          }else{
            if(old==null){
              db.execute('INSERT INTO target VALUES(?,?,?,NULL)',[h.targetId,1,body]);
            }else{
              db.execute('UPDATE target SET revision=?,body=? WHERE id=? AND revision=? AND draft IS NULL',
                [revision+1,body,h.targetId,revision]);
              if(db.updatedRows!=1)throw const CloudInboundRejected();
            }
            injectFailure?.call('after_target_before_receipt');
            db.execute('INSERT INTO receipt VALUES(?,?,?,?,?,?,?)',
              [row.sequence,row.head,h.operationId,operation.digest,h.targetId,revision+1,wire]);
            db.execute('UPDATE checkpoint SET cursor=?,head=? WHERE id=1 AND cursor=?',
              [row.sequence,row.head,current.cursor]);
            if(db.updatedRows!=1)throw const CloudInboundRejected();
            final after=_checkpoint(db);
            if(after.last?.matches(row,operation)!=true)throw const CloudInboundRejected();
            kind=CloudApplyKind.applied;
          }
        }
        injectFailure?.call('before_inbox_commit');
        db.execute('COMMIT');
      }catch(_){try{db.execute('ROLLBACK');}catch(_){}rethrow;}
      injectFailure?.call('after_inbox_commit');
      return kind;
    }finally{db.close();}
  }
}
