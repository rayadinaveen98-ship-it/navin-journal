/// Identity is separate from local vault ownership and cloud authorization.
library;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:navin_journal_core/account_binding_store.dart';

class GoogleAccount {
  const GoogleAccount({required this.project,required this.uid,required this.subject,required this.email,
    required this.name,required this.created});
  final String project,uid,subject,email,name;
  VaultAccountBinding get binding=>VaultAccountBinding(project:project,uid:uid,subject:subject);
  final bool created;
  factory GoogleAccount.parse(Map<dynamic,dynamic> row){
    String field(String key,int max,{bool empty=false}){
      final value=row[key];
      if(value is! String||value.length>max||(!empty&&value.trim().isEmpty)||
        value.runes.any((r)=>r<32||r==127))throw StateError('Invalid identity');
      return value;
    }
    if(row.length!=6||row['created'] is! bool)throw StateError('Invalid identity');
    return GoogleAccount(project:field('project',30),uid:field('uid',128),subject:field('subject',255),
      email:field('email',320,empty:true),name:field('name',256,empty:true),
      created:row['created'] as bool);
  }
}
abstract interface class GoogleAccountPort{
  Future<bool> available();
  Future<GoogleAccount?> confirm();
  Future<GoogleAccount?> signIn();
  Future<bool> signOut();
}
class AndroidGoogleAccountPort implements GoogleAccountPort{
  static const channel=MethodChannel('navin_journal/google_account_qa_v1');
  @override Future<bool> available()async=>await channel.invokeMethod<bool>('available')==true;
  Future<GoogleAccount?> _identity(String method)async{
    final result=await channel.invokeMapMethod<String,dynamic>(method);
    return result==null?null:GoogleAccount.parse(result);
  }
  @override Future<GoogleAccount?> confirm()=>_identity('confirm');
  @override Future<GoogleAccount?> signIn()=>_identity('signIn');
  @override Future<bool> signOut()async=>await channel.invokeMethod<bool>('signOut')==true;
}
enum AccountState {local,checking,confirmed,unavailable,uncertain}

/// Session-only identity; no durable account link, tokens or journal mutations.
class GoogleAccountController extends ChangeNotifier{
  GoogleAccountController(this.port);
  final GoogleAccountPort port;
  AccountState _state=AccountState.local;
  GoogleAccount? _account;
  bool _busy=false,_disposed=false;
  AccountState get state=>_state;
  GoogleAccount? get account=>!_disposed&&_state==AccountState.confirmed?_account:null;
  bool get busy=>_busy;
  void _notify(){if(!_disposed)notifyListeners();}
  Future<void> _operate(Future<void> Function() operation)async{
    if(_busy||_disposed)throw StateError('Account operation unavailable');
    _busy=true;_state=AccountState.checking;_account=null;_notify();
    try{
      if(!await port.available()){_state=AccountState.unavailable;return;}
      if(_disposed)return;
      await operation();
    }catch(_){_account=null;_state=AccountState.uncertain;}
    finally{_busy=false;if(_disposed)_account=null;_notify();}
  }
  Future<void> confirm()=>_operate(()async{
    _account=await port.confirm();
    _state=_account==null?AccountState.local:AccountState.confirmed;
  });
  Future<void> signIn()async{
    if(_state==AccountState.confirmed||_state==AccountState.uncertain){
      throw StateError('Confirm or sign out before selecting another account');
    }
    await _operate(()async{
      _account=await port.signIn();
      _state=_account==null?AccountState.local:AccountState.confirmed;
    });
  }
  Future<void> signOut()=>_operate(()async{
    if(!await port.signOut()||await port.confirm()!=null)throw StateError('Sign-out not confirmed');
    _state=AccountState.local;
  });
  @override void dispose(){_disposed=true;_account=null;super.dispose();}
}
