import 'dart:async';
import 'package:flutter/material.dart';
import '../data/metadata_consumer_vault.dart';
import '../design/journal_theme.dart';
import '../design/living_book_launch.dart';
import '../first_run/first_run_controller.dart';
import '../first_run/first_run_gate.dart';
import '../settings/local_preferences.dart';
import '../settings/metadata_privacy.dart';
import '../settings/deletion_confirmation.dart';
import '../recovery/backup_service.dart';
import '../recovery/backup_screen.dart';
import '../recovery/fresh_restore_screen.dart';
import '../recovery/metadata_backup_service.dart';
import '../recovery/archive_spool_fixture.dart';
import 'metadata_consumer_home.dart';
import '../account/google_account_screen.dart';
import '../account/google_account_controller.dart';

/// Explicit QA-only app host. Never selected in a release build or switched
/// at runtime. The normal main.dart path remains schema 2 without the define.
class MetadataConsumerApp extends StatefulWidget{
  const MetadataConsumerApp({super.key});
  @override State<MetadataConsumerApp> createState()=>_MetadataConsumerAppState();
}
class _MetadataConsumerAppState extends State<MetadataConsumerApp>{
  late final _vault=MetadataConsumerVault.android(mediaQa:const bool.fromEnvironment('NAVIN_MEDIA_QA'));
  late final _controller=FirstRunController(_vault);
  final _preferences=PreferencesController(AndroidPreferencesPort());
  final _privacy=StartupPrivacy(AndroidPrivacyPort());
  bool _transition=false,_privacyDialogOpen=false,_backupOpening=false;
  static const _authQa=bool.fromEnvironment('NAVIN_AUTH_QA');
  Future<void> _openAccount(BuildContext context)async{
    if(_transition||_vault.worker.busy||_vault.worker.requiresReopen)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>GoogleAccountScreen(
      port:AndroidGoogleAccountPort(),readBinding:_vault.readAccountBinding,link:_vault.linkConfirmedAccount)));
  }
  Future<void> _openBackup(BuildContext context)async{
    if(_transition||_backupOpening||!_privacy.allowed||_privacy.busy||
      _vault.worker.busy||_vault.worker.requiresReopen||_vault.worker.recoveryPending||
      ModalRoute.of(context)?.isCurrent!=true)return;
    _backupOpening=true;
    try{
      final status=_authQa?await _vault.readLocalCloudReadiness():null;
      if(!mounted||!context.mounted||_transition||!_privacy.allowed||
        _vault.worker.busy||_vault.worker.requiresReopen||_vault.worker.recoveryPending||
        ModalRoute.of(context)?.isCurrent!=true)return;
      final message=switch(status){
        LocalCloudReadiness.unlinked=>'No local account binding. You can use manual encrypted archives without an account.',
        LocalCloudReadiness.legacyJournal=>'Your linked journal uses the earlier storage format. Its existing pages are preserved.',
        LocalCloudReadiness.linkedNotActivated=>'Local journal linked. Cloud enrollment and service verification are still required.',
        LocalCloudReadiness.localRecoveryPending=>'Resolve the local recovery operation before cloud activation.',
        LocalCloudReadiness.uncertain=>'Local account readiness could not be verified.',
        null=>null,
      };
      final worker=_vault.worker;
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>BackupScreen(
        localCloudStatus:message,
        service:worker.mediaFixture?MediaQaBackupService(worker,
          ArchiveSpoolFixture(privateRoot:AndroidBackupDocuments().privateRoot),AndroidBackupDocuments()):
          MetadataBackupService(worker,AndroidBackupDocuments()))));
    }finally{_backupOpening=false;}
  }
  final _messenger=GlobalKey<ScaffoldMessengerState>();
  void _report(String text){
    WidgetsBinding.instance.addPostFrameCallback((_){
      if(mounted)_messenger.currentState?.showSnackBar(SnackBar(content:Text(text)));
    });
  }
  @override void initState(){super.initState();unawaited(_preferences.reload());unawaited(_privacy.load());}

  Future<void> _openPrivacy(BuildContext context) async {
    if(_transition||_privacyDialogOpen||_privacy.busy||_vault.worker.busy||_vault.worker.requiresReopen||
      ModalRoute.of(context)?.isCurrent!=true)return;
    _privacyDialogOpen=true;
    try{await _privacyFlow(context);}finally{_privacyDialogOpen=false;}
  }
  Future<void> _privacyFlow(BuildContext context) async {
    final action=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('Privacy and local data'),children:[
        SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'toggle'),
          child:Text(_privacy.enabled==true?'Turn off startup lock':'Enable startup lock')),
        if(_privacy.enabled==true)SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'lock'),child:const Text('Lock now')),
        SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,'erase'),child:const Text('Erase local journal data')),
      ]));
    if(!mounted||!context.mounted||action==null||_transition)return;
    if(action=='toggle'){
      final ok=await _privacy.change(_privacy.enabled!=true);
      if(mounted&&context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content:Text(ok?'Startup lock setting saved.':_privacy.notice??'No confirmed change.')));
      return;
    }
    if(action=='erase'){
      final ok=await confirmPermanentDeletion(context,subject:'all local journal data',
        detail:'All journals, pages, versions, attachments and local profile will be removed from this device, along with the recorded wrapping keys. Display preferences and separately exported backups remain.');
      if(!ok||!mounted||!context.mounted)return;
      try{if(!await _privacy.port.authenticate('erase'))return;}
      catch(_){if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Device confirmation unavailable. No erase started.')));return;}
    }
    if(!mounted)return;
    setState(()=>_transition=true);
    // Unmount root destinations before closing the storage worker.
    await WidgetsBinding.instance.endOfFrame;
    try{
      if(action=='lock'){
        await _vault.suspend();
        _privacy.lock();
      }else if(action=='erase'){
        await _vault.eraseLocalVault(_privacy.port.retireKeys);
        _report('Local journal records removed. Exported backups were not changed.');
      }
    }catch(_){
      // FirstRunGate reinspects durable state, including incomplete erase.
      // Do not report success. Durable state decides the next screen.
      _report('Privacy operation not confirmed. Check the journal state before retrying.');
    }finally{
      if(action=='erase'){try{await _privacy.port.cancelErase();}catch(_){}}
      if(mounted)setState(()=>_transition=false);
    }
  }
  @override void dispose(){
    _controller.dispose();_preferences.dispose();_privacy.dispose();
    // Android process owns the vault/lease. Do not force-close a pending
    // mutation from widget disposal. Explicit session and lock lifecycle
    // remains a release gate.
    super.dispose();
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:Listenable.merge([_preferences,_privacy]),builder:(context,_)=>
    MaterialApp(title:'Navin Journal',debugShowCheckedModeBanner:false,scaffoldMessengerKey:_messenger,
      theme:JournalTheme.light(readingSize:_preferences.value.textSize),
      darkTheme:JournalTheme.dark(readingSize:_preferences.value.textSize),
      themeMode:_preferences.value.appearance,
      builder:(context,child){
        final media=MediaQuery.of(context);
        return MediaQuery(data:media.copyWith(disableAnimations:media.disableAnimations||_preferences.value.reduceMotion),child:child!);
      },
      home:LivingBookLaunchGate(preferencesReady:!_preferences.busy,
        destination:(_)=>_transition?const Scaffold(body:Center(child:CircularProgressIndicator())):
        !_privacy.allowed?MetadataLockedScreen(privacy:_privacy):
        FirstRunGate(controller:_controller,allowPersonalization:true,allowAppearance:false,animateWelcomeMark:false,
        accountPage:_authQa?(_)=>GoogleAccountScreen(port:AndroidGoogleAccountPort()):null,
        restorePage:(_)=>FreshRestoreScreen(restore:_vault.restoreFresh,documents:AndroidBackupDocuments(),
          spool:_vault.mediaQa?ArchiveSpoolFixture(privateRoot:AndroidBackupDocuments().privateRoot):null,
          restoreSpool:_vault.mediaQa?_vault.restoreMediaSpool:null),
        home:(context)=>MetadataConsumerHome(worker:_vault.worker,preferences:_preferences,openPrivacy:_openPrivacy,openAccount:_authQa?_openAccount:null,
          openBackup:_openBackup)))));
}
