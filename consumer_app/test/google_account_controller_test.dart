import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/account/google_account_controller.dart';
const identity=GoogleAccount(project:'fixture-project',uid:'fixture',subject:'google-fixture',email:'fictional@example.test',name:'Writer',created:true);
class FakePort implements GoogleAccountPort{
  bool configured=true,fail=false;
  GoogleAccount? current;
  Completer<GoogleAccount?>? pending;
  @override Future<bool> available()async=>configured;
  @override Future<GoogleAccount?> confirm()async{if(fail)throw StateError('offline');return current;}
  @override Future<GoogleAccount?> signIn()async=>current=pending==null?identity:await pending!.future;
  @override Future<bool> signOut()async{if(fail)return false;current=null;return true;}
}
void main(){
  test('unconfigured and local use never show confirmed account',()async{
    final p=FakePort()..configured=false;final c=GoogleAccountController(p);
    expect(c.state,AccountState.local);await c.signIn();
    expect(c.state,AccountState.unavailable);expect(c.account,isNull);c.dispose();
  });
  test('confirmed identity and sign-out, no automatic switch',()async{
    final p=FakePort(),c=GoogleAccountController(p);
    await c.signIn();expect(c.account?.subject,identity.subject);
    await expectLater(c.signIn(),throwsStateError);
    await c.signOut();expect(c.state,AccountState.local);expect(p.current,isNull);c.dispose();
  });
  test('network failure hides stale identity until re-confirmed',()async{
    final p=FakePort(),c=GoogleAccountController(p);
    await c.signIn();p.fail=true;await c.confirm();
    expect(c.state,AccountState.uncertain);expect(c.account,isNull);
    p.fail=false;await c.confirm();expect(c.account?.subject,identity.subject);c.dispose();
  });
  test('overlapping operation blocked while result pending',()async{
    final p=FakePort()..pending=Completer<GoogleAccount?>();final c=GoogleAccountController(p);
    final result=c.signIn();await expectLater(c.signOut(),throwsStateError);
    p.pending!.complete(identity);await result;expect(c.busy,isFalse);c.dispose();
  });
}
