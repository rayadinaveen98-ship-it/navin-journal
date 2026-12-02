/// R07-D5c: trusted host authorization contract, not an active lease issuer.
/// Account link alone is insufficient. Never use UI booleans as durable
/// proof. Host must authenticate the encrypted binding and explicit consent,
/// validate recovery key custody, and check native unlock and account state.
/// This gate does not create an Android lease or enable cloud access.
library;
import 'account_binding_store.dart';
import 'cloud_object_codec.dart';

enum CloudHostBlock {
  disabled,background,locked,unbound,mismatched,consentMissing,
  recoveryUnavailable,maintenance,uncertain
}

class CloudHostEvidence {
  const CloudHostEvidence({required this.qaEnabled,required this.foreground,
    required this.unlocked,required this.binding,required this.confirmedAccount,
    required this.consentedScope,required this.vaultScope,
    required this.recoveryConfirmed,required this.maintenance,required this.uncertain});
  final bool qaEnabled,foreground,unlocked,recoveryConfirmed,maintenance,uncertain;
  final VaultAccountBinding? binding,confirmedAccount;
  final CloudNamespace? consentedScope,vaultScope;
  List<CloudHostBlock> get blockers {
    final reasons=<CloudHostBlock>[];
    if(!qaEnabled)reasons.add(CloudHostBlock.disabled);
    if(!foreground)reasons.add(CloudHostBlock.background);
    if(!unlocked)reasons.add(CloudHostBlock.locked);
    if(binding==null||confirmedAccount==null)reasons.add(CloudHostBlock.unbound);
    else if(!binding!.matches(confirmedAccount!))reasons.add(CloudHostBlock.mismatched);
    final c=consentedScope,v=vaultScope;
    if(c==null||v==null||c.vaultId!=v.vaultId||c.epoch!=v.epoch){
      reasons.add(CloudHostBlock.consentMissing);
    }
    if(!recoveryConfirmed)reasons.add(CloudHostBlock.recoveryUnavailable);
    if(maintenance)reasons.add(CloudHostBlock.maintenance);
    if(uncertain)reasons.add(CloudHostBlock.uncertain);
    return List.unmodifiable(reasons);
  }
}

class CloudHostGeneration {
  CloudHostGeneration._(this._owner,this._generation,this.scope,this.binding);
  final CloudHostGate _owner;
  final int _generation;
  final CloudNamespace scope;
  final VaultAccountBinding binding;
}

/// Session-only fence. Every transition invalidates prior generations,
/// including background -> foreground and same-account re-confirmation.
/// Never persist a generation. Native transport must independently check
/// its own expiring lease and revoke network work on lifecycle transitions.
class CloudHostGate {
  int _generation=0;
  CloudHostEvidence? _evidence;
  bool _closed=false;
  void update(CloudHostEvidence evidence){
    if(_closed)throw StateError('Cloud host closed');
    _generation++;_evidence=evidence;
  }
  void revoke(){_generation++;_evidence=null;}
  CloudHostGeneration? authorize(){
    final e=_evidence;
    if(_closed||e==null||e.blockers.isNotEmpty)return null;
    return CloudHostGeneration._(this,_generation,e.vaultScope!,e.binding!);
  }
  bool isCurrent(CloudHostGeneration permission){
    final e=_evidence;
    return !_closed&&identical(permission._owner,this)&&permission._generation==_generation&&
      e!=null&&e.blockers.isEmpty;
  }
  void close(){revoke();_closed=true;}
}
