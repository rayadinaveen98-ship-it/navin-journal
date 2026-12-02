import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/settings/metadata_privacy.dart';

class _FakePrivacy implements PrivacyPort {
  bool enabled=true,approve=false,fail=false;
  Completer<bool>? pendingUnlock;
  @override Future<bool> read() async {if(fail)throw StateError('Unavailable');return enabled;}
  @override Future<bool> authenticate(String action) async {
    if(action=='unlock'&&pendingUnlock!=null)return pendingUnlock!.future;
    if(!approve)return false;
    if(action=='enable')enabled=true;
    if(action=='disable')enabled=false;
    return true;
  }
  @override Future<bool> retireKeys(List<String> aliases) async=>false;
  @override Future<void> cancelErase() async{}
}
void main(){
  test('cold startup requires confirmation, cancellation stays locked',() async{
    final port=_FakePrivacy(),p=StartupPrivacy(port);
    await p.load();expect(p.allowed,isFalse);
    expect(await p.unlock(),isFalse);expect(p.allowed,isFalse);
    port.approve=true;expect(await p.unlock(),isTrue);p.lock();expect(p.allowed,isFalse);
    p.dispose();
  });
  test('setting changes require credential and saved readback',() async{
    final port=_FakePrivacy()..enabled=false;
    final p=StartupPrivacy(port);await p.load();expect(p.allowed,isTrue);
    expect(await p.change(true),isFalse);expect(p.enabled,isFalse);
    port.approve=true;expect(await p.change(true),isTrue);p.lock();expect(p.allowed,isFalse);
    p.dispose();
  });
  test('late unlock acknowledgement cannot reopen after lock',()async{
    final port=_FakePrivacy()..pendingUnlock=Completer<bool>();
    final p=StartupPrivacy(port);await p.load();
    final pending=p.unlock();p.lock();
    port.pendingUnlock!.complete(true);
    expect(await pending,false);expect(p.allowed,false);p.dispose();
  });
  test('disposed privacy controller ignores late authentication',()async{
    final port=_FakePrivacy()..pendingUnlock=Completer<bool>();
    final p=StartupPrivacy(port);await p.load();
    final pending=p.unlock();p.dispose();port.pendingUnlock!.complete(true);
    expect(await pending,false);expect(p.allowed,false);
  });
  test('failed startup read does not open journal',() async{
    final port=_FakePrivacy()..fail=true;
    final p=StartupPrivacy(port);await p.load();expect(p.allowed,isFalse);expect(p.enabled,isNull);p.dispose();
  });
}
