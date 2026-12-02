/// R08-B1: encrypted, write-once in-flight editor save checkpoint.
/// Lives beside the encrypted database, never in an exported archive.
/// Caller owns exclusive vault and storage isolate. Not a keystroke journal.
library;
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'package:navin_journal_core/journal_vault.dart';
import 'package:navin_journal_core/native_restore_publisher.dart';

class EditorSaveCheckpoint {
  EditorSaveCheckpoint(this.root,this._key);
  final Directory root;
  final Uint8List _key;
  static const filename='editor-save-v1.enc',stageName='editor-save-v1.stage';
  static const maxBytes=2*1024*1024;
  File get _file=>File(root.path+'/'+filename);
  File get _stage=>File(root.path+'/'+stageName);
  static Future<EditorSaveCheckpoint> open(Directory root,Uint8List dek)async{
    if(dek.length!=32||await FileSystemEntity.type(root.path,followLinks:false)!=FileSystemEntityType.directory){
      throw const JournalUnavailable();
    }
    final key=await Hkdf(hmac:Hmac.sha256(),outputLength:32).deriveKey(secretKey:SecretKey(dek),
      nonce:utf8.encode('navin-journal-editor-save-v1'),info:utf8.encode('device-local-pending-save'));
    return EditorSaveCheckpoint(root,Uint8List.fromList(await key.extractBytes()));
  }
  static Future<FileSystemEntityType> _type(File f)=>FileSystemEntity.type(f.path,followLinks:false);
  Future<bool> pending()async=>await _type(_file)!=FileSystemEntityType.notFound||
    await _type(_stage)!=FileSystemEntityType.notFound;
  static const _fields={'entryId','journalId','expectedVersion','title','body','eventAtMs','mood','tags','favorite','spans'};
  static Map<String,Object?> validate(Map<String,Object?> value){
    if(value.length!=_fields.length||!value.keys.toSet().containsAll(_fields))throw const JournalUnavailable();
    for(final field in ['entryId','journalId']){
      final id=value[field];if(id is! String||!RegExp(r'^[a-f0-9]{32}$').hasMatch(id))throw const JournalUnavailable();
    }
    final version=value['expectedVersion'],title=value['title'],body=value['body'];
    if(version is! int||version<0||version>=2147483647||title is! String||body is! String||
      title.runes.length>100000||body.runes.length>100000||(title.trim().isEmpty&&body.trim().isEmpty)||
      (value['eventAtMs']!=null&&value['eventAtMs'] is! int)||(value['mood']!=null&&value['mood'] is! String)||
      value['tags'] is! List||value['favorite'] is! bool||value['spans'] is! List)throw const JournalUnavailable();
    return {for(final k in _fields)k:value[k]};
  }
  static final _aad=utf8.encode('NJR-EDITOR-SAVE-1');
  Future<Map<String,Object?>?> read()async{
    final stageKind=await _type(_stage),kind=await _type(_file);
    if(stageKind!=FileSystemEntityType.notFound&&kind!=FileSystemEntityType.notFound)throw const JournalUnavailable();
    if(stageKind==FileSystemEntityType.notFound&&kind==FileSystemEntityType.notFound)return null;
    return _readFile(stageKind==FileSystemEntityType.notFound?_file:_stage);
  }
  Future<Map<String,Object?>> _readFile(File file)async{
    if(await _type(file)!=FileSystemEntityType.file||await file.length()<29||await file.length()>maxBytes)throw const JournalUnavailable();
    final wire=await file.readAsBytes();
    List<int>? clear;
    try{
      if(wire.length<29||wire.length>maxBytes)throw const JournalUnavailable();
      clear=await AesGcm.with256bits().decrypt(SecretBox(wire.sublist(12,wire.length-16),
        nonce:wire.sublist(0,12),mac:Mac(wire.sublist(wire.length-16))),
        secretKey:SecretKey(_key),aad:_aad);
      final value=jsonDecode(utf8.decode(clear));
      if(value is! Map<String,dynamic>)throw const JournalUnavailable();
      return validate(Map<String,Object?>.from(value));
    }finally{if(clear!=null){try{clear.fillRange(0,clear.length,0);}on UnsupportedError{/* best effort */}}}
  }
  Future<void> prepare(Map<String,Object?> value)async{
    final canonical=validate(value);
    if(await pending())throw const JournalUnavailable();
    final clear=Uint8List.fromList(utf8.encode(jsonEncode(canonical)));
    try{
      if(clear.length+28>maxBytes)throw const JournalUnavailable();
      final box=await AesGcm.with256bits().encrypt(clear,secretKey:SecretKey(_key),aad:_aad);
      await _stage.create(exclusive:true);
      await _stage.writeAsBytes([...box.nonce,...box.cipherText,...box.mac.bytes],flush:true);
      await NativeRestorePublisher().publishMediaFile(staging:_stage,destination:_file);
      if(jsonEncode(await read())!=jsonEncode(canonical))throw const JournalUnavailable();
    }finally{clear.fillRange(0,clear.length,0);}
  }
  /// Explicit recovery can publish a fully authenticated stage left by
  /// interrupted rename. A corrupt/partial stage or double record blocks.
  Future<void> promotePendingStage(Map<String,Object?> expected)async{
    if(jsonEncode(await read())!=jsonEncode(validate(expected)))throw const JournalUnavailable();
    if(await _type(_stage)!=FileSystemEntityType.notFound){
      await NativeRestorePublisher().publishMediaFile(staging:_stage,destination:_file);
      if(jsonEncode(await read())!=jsonEncode(validate(expected)))throw const JournalUnavailable();
    }
  }
  /// Only after independently verified exact DB content. No discard action.
  Future<void> clearVerified(Map<String,Object?> expected)async{
    if(jsonEncode(await read())!=jsonEncode(validate(expected)))throw const JournalUnavailable();
    await NativeRestorePublisher().removeVerifiedEditorCheckpoint(_file);
  }
  void close(){_key.fillRange(0,_key.length,0);}
}
