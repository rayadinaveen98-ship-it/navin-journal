import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_core/account_binding_store.dart';
import '../design/journal_components.dart';
import '../design/journal_editorial.dart';
import 'google_account_controller.dart';

/// Authentication does not unlock or create a vault. Fresh entry continues
/// to normal setup only on explicit action. Linking is separate consent.
class GoogleAccountScreen extends StatefulWidget{
  const GoogleAccountScreen({super.key,required this.port,this.readBinding,this.link});
  final GoogleAccountPort port;
  final Future<VaultAccountBinding?> Function()? readBinding;
  final Future<void> Function(GoogleAccount,GoogleAccountPort)? link;
  @override State<GoogleAccountScreen> createState()=>_GoogleAccountScreenState();
}
class _GoogleAccountScreenState extends State<GoogleAccountScreen>{
  late final GoogleAccountController _controller=GoogleAccountController(widget.port);
  VaultAccountBinding? _binding;
  bool _reading=true,_failed=false,_linking=false;
  String? _notice;
  bool get _fresh=>widget.readBinding==null;
  bool get _busy=>_reading||_linking||_controller.busy;
  @override void initState(){super.initState();unawaited(_load());}
  Future<void> _load()async{
    try{
      _binding=await widget.readBinding?.call();
      await _controller.confirm();
    }catch(_){_failed=true;}
    finally{if(mounted)setState(()=>_reading=false);}
  }
  Future<void> _bind(GoogleAccount account)async{
    if(_busy||_failed||_binding!=null||widget.link==null)return;
    setState(()=>_linking=true);
    try{
      final approved=await showDialog<bool>(context:context,builder:(ctx)=>AlertDialog(
        title:const Text('Link this journal?'),
        content:Text('Link the local journal to '+account.email+
          '. Nothing will be uploaded. Signing out will keep your pages and this account binding. Switching the linked account requires a separate future disconnect process.'),
        actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Cancel')),
          FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Link journal'))]));
      if(approved!=true||!mounted)return;
      await widget.link!(account,widget.port);
      final current=await widget.readBinding!();
      if(current==null||!current.matches(account.binding))throw StateError('Link unconfirmed');
      _binding=current;_notice='Journal linked. Cloud storage is not enabled.';
    }catch(_){_failed=true;_notice='Link not confirmed. Your local pages remain available. Reopen this screen to check the saved binding.';}
    finally{if(mounted)setState(()=>_linking=false);}
  }
  Future<void> _act(Future<void> Function() call)async{
    try{await call();}
    catch(_){if(mounted)setState(()=>_notice='Account operation unavailable.');}
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:_controller,builder:(context,_){
    final account=_controller.account;
    final matched=account!=null&&(_binding?.matches(account.binding)??false);
    final wrong=account!=null&&_binding!=null&&!matched;
    return PopScope(canPop:!_busy,child:Scaffold(appBar:AppBar(title:const Text('Google account')),
      body:JournalPage(maxWidth:440,child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          const Icon(Icons.account_circle_outlined,size:48),
          const SizedBox(height:16),
          const EditorialHeading(kicker:'YOUR ACCOUNT',title:'Your journal, your choice.',
            description:'Your pages stay on this device. Google identity is optional; it does not enable cloud storage.'),
          const SizedBox(height:16),
          if(account!=null)...[
            Text(account.name.isEmpty?'Google account':account.name,style:Theme.of(context).textTheme.titleLarge),
            Text(account.email),
            Text(wrong?'A different account is linked. Sign out and choose the linked account.':
              matched?'Linked to this journal.':account.created?'Google account created.':'Google identity confirmed.'),
          ]else Text(_binding!=null?'Journal linked. Sign in to confirm the linked identity.':'No confirmed account.'),
        ])),
        if(_busy)const Padding(padding:EdgeInsets.all(16),child:LinearProgressIndicator()),
        if(_failed)const Text('The local binding could not be verified. Account linking is blocked.'),
        if(_controller.state==AccountState.unavailable)const Text('Google sign-in is not configured in this build.'),
        if(_controller.state==AccountState.uncertain)const Text('Identity not confirmed. Check again or sign out. Your local journal is unaffected.'),
        if(_notice!=null)Text(_notice!),
        const SizedBox(height:20),
        if(account==null&&_controller.state==AccountState.local)
          JournalAction(label:'Continue with Google',onPressed:_busy||_failed?null:()=>_act(_controller.signIn)),
        if(_controller.state==AccountState.uncertain||_controller.state==AccountState.unavailable)
          JournalAction(label:'Check account again',secondary:true,onPressed:_busy?null:()=>_act(_controller.confirm)),
        if(account!=null||_controller.state==AccountState.uncertain)
          JournalAction(label:'Sign out',secondary:true,onPressed:_busy?null:()=>_act(_controller.signOut)),
        if(!_fresh&&account!=null&&!wrong&&_binding==null&&!_failed)
          JournalAction(label:'Link this journal',onPressed:_busy?null:()=>_bind(account)),
        if(_fresh&&account!=null)
          JournalAction(label:'Continue to journal setup',onPressed:_busy?null:()=>Navigator.pop(context,true)),
        if(!_fresh)...[
          const SizedBox(height:24),
          JournalSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('Account and data',style:Theme.of(context).textTheme.titleLarge),
            const SizedBox(height:8),
            const Text('Signing out retains your local journal and existing cloud copies. It does not delete your account.'),
            const SizedBox(height:12),
            const Text('Cloud disconnect and cloud or app-account deletion are not enabled in this QA build. Erase local data separately using the privacy controls. Previously exported archives remain unchanged.'),
          ])),
        ],
        if(_fresh)TextButton(onPressed:_busy?null:()=>Navigator.pop(context,false),child:const Text('Return to local setup')),
      ]))));
  });
  @override void dispose(){_controller.dispose();super.dispose();}
}
