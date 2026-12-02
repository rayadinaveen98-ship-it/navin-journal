import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../design/journal_components.dart';

abstract interface class PrivacyPort {
  Future<bool> read();
  Future<bool> authenticate(String action);
  Future<bool> retireKeys(List<String> aliases);
  Future<void> cancelErase();
}
class AndroidPrivacyPort implements PrivacyPort {
  static const channel=MethodChannel('navin_journal/consumer_privacy_v1');
  @override Future<bool> read() async =>
    await channel.invokeMethod<bool>('read')??(throw StateError('Lock state unavailable'));
  @override Future<bool> authenticate(String action) async {
    if(!{'unlock','enable','disable','erase'}.contains(action))throw ArgumentError('Invalid action');
    return await channel.invokeMethod<bool>(action)==true;
  }
  @override Future<bool> retireKeys(List<String> aliases) async =>
    await channel.invokeMethod<bool>('retireVaultKeys',aliases)==true;
  @override Future<void> cancelErase()=>channel.invokeMethod<void>('cancelErase');
}

/// Cold-start and explicit manual UI access gate. Not a key-authentication
/// policy; no claim that device credentials cryptographically bind the DEK.
class StartupPrivacy extends ChangeNotifier {
  StartupPrivacy(this.port);
  final PrivacyPort port;
  bool? enabled;
  bool allowed=false,busy=false;
  String? notice;
  Future<void> load() async {
    if(busy)return;
    busy=true;allowed=false;notice=null;notifyListeners();
    try{enabled=await port.read();allowed=enabled==false;}
    catch(_){enabled=null;notice='Could not read lock settings. Access stays blocked.';}
    finally{busy=false;notifyListeners();}
  }
  Future<bool> unlock() async {
    if(busy||enabled!=true)return false;
    busy=true;notice=null;notifyListeners();
    try{allowed=await port.authenticate('unlock');return allowed;}
    catch(_){notice='Device authentication unavailable. Check your device screen lock.';return false;}
    finally{busy=false;notifyListeners();}
  }
  Future<bool> change(bool value) async {
    if(busy||!allowed||enabled==null)return false;
    busy=true;notice=null;notifyListeners();
    try{
      if(!await port.authenticate(value?'enable':'disable'))return false;
      final confirmed=await port.read();
      if(confirmed!=value)throw StateError('Lock setting not confirmed');
      enabled=confirmed;
      return true;
    }catch(_){
      // Unknown persistence outcome: do not guess the saved access policy.
      enabled=null;allowed=false;
      notice='Lock change not confirmed. Check the saved setting before continuing.';return false;
    }
    finally{busy=false;notifyListeners();}
  }
  void lock(){if(enabled==true){allowed=false;notifyListeners();}}
}
class MetadataLockedScreen extends StatelessWidget {
  const MetadataLockedScreen({super.key,required this.privacy});
  final StartupPrivacy privacy;
  @override Widget build(BuildContext context)=>Scaffold(body:JournalPage(child:Column(
    crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const SizedBox(height:48),const Icon(Icons.lock_outline,size:48),const SizedBox(height:24),
      Text('Your private space',style:Theme.of(context).textTheme.headlineLarge),
      const SizedBox(height:12),
      Text(privacy.enabled==null?'Checking your saved access settings.':'Confirm your device screen lock to open your journal.'),
      const SizedBox(height:24),
      if(privacy.notice!=null)Text(privacy.notice!),
      if(privacy.busy)const LinearProgressIndicator()
      else JournalAction(label:privacy.enabled==null?'Check again':'Unlock journal',
        onPressed:privacy.enabled==null?privacy.load:privacy.unlock),
    ])));
}
