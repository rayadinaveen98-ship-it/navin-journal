import 'package:test/test.dart';
import 'package:navin_journal_core/cloud_host_gate.dart';
import 'package:navin_journal_core/cloud_object_codec.dart';
import 'package:navin_journal_core/account_binding_store.dart';

final ns=CloudNamespace('11111111111111111111111111111111',1);
final binding=VaultAccountBinding(project:'navin-journal',uid:'fixture',subject:'google-fixture');
CloudHostEvidence evidence({bool enabled=true,bool foreground=true,bool unlocked=true,
  bool linked=true,bool wrong=false,bool consent=true,bool wrongEpoch=false,
  bool recovery=true,bool maintenance=false,bool uncertain=false})=>CloudHostEvidence(
    qaEnabled:enabled,foreground:foreground,unlocked:unlocked,binding:linked?binding:null,
    confirmedAccount:wrong?VaultAccountBinding(project:'navin-journal',uid:'other',subject:'other'):binding,
    consentedScope:consent?CloudNamespace(ns.vaultId,wrongEpoch?2:1):null,vaultScope:ns,
    recoveryConfirmed:recovery,maintenance:maintenance,uncertain:uncertain);
void main(){
  test('each missing prerequisite denies authorization',(){
    final gate=CloudHostGate();
    for(final e in [evidence(enabled:false),evidence(foreground:false),
      evidence(unlocked:false),evidence(linked:false),evidence(wrong:true),
      evidence(consent:false),evidence(wrongEpoch:true),evidence(recovery:false),
      evidence(maintenance:true),evidence(uncertain:true)]){
      gate.update(e);expect(gate.authorize(),isNull);expect(e.blockers,isNotEmpty);
    }
  });
  test('background and same-account resume cannot resurrect permission',(){
    final gate=CloudHostGate()..update(evidence());
    final first=gate.authorize()!;
    expect(gate.isCurrent(first),true);
    gate.update(evidence(foreground:false));expect(gate.isCurrent(first),false);
    gate.update(evidence());expect(gate.isCurrent(first),false);
    final second=gate.authorize()!;
    expect(gate.isCurrent(second),true);
    gate.revoke();expect(gate.isCurrent(second),false);
  });
  test('generations cannot cross hosts or survive destruction',(){
    final a=CloudHostGate()..update(evidence()),b=CloudHostGate()..update(evidence());
    final p=a.authorize()!;
    expect(b.isCurrent(p),false);
    a.close();expect(a.isCurrent(p),false);expect(a.authorize(),isNull);
  });
}
