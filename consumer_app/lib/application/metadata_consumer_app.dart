import 'dart:async';
import 'package:flutter/material.dart';
import '../data/metadata_consumer_vault.dart';
import '../design/journal_theme.dart';
import '../first_run/first_run_controller.dart';
import '../first_run/first_run_gate.dart';
import '../settings/local_preferences.dart';
import '../recovery/backup_service.dart';
import '../recovery/backup_screen.dart';
import '../recovery/fresh_restore_screen.dart';
import '../recovery/metadata_backup_service.dart';
import 'metadata_consumer_home.dart';

/// Explicit QA-only app host. Never selected in a release build or switched
/// at runtime. The normal main.dart path remains schema 2 without the define.
class MetadataConsumerApp extends StatefulWidget{
  const MetadataConsumerApp({super.key});
  @override State<MetadataConsumerApp> createState()=>_MetadataConsumerAppState();
}
class _MetadataConsumerAppState extends State<MetadataConsumerApp>{
  late final _vault=MetadataConsumerVault.android();
  late final _controller=FirstRunController(_vault);
  final _preferences=PreferencesController(AndroidPreferencesPort());
  @override void initState(){super.initState();unawaited(_preferences.reload());}
  @override void dispose(){
    _controller.dispose();_preferences.dispose();
    // Android process owns the vault/lease. Do not force-close a pending
    // mutation from widget disposal. Explicit session and lock lifecycle
    // remains a release gate.
    super.dispose();
  }
  @override Widget build(BuildContext context)=>ListenableBuilder(listenable:_preferences,builder:(context,_)=>
    MaterialApp(title:'Navin Journal',debugShowCheckedModeBanner:false,
      theme:JournalTheme.light(readingSize:_preferences.value.textSize),
      darkTheme:JournalTheme.dark(readingSize:_preferences.value.textSize),
      themeMode:_preferences.value.appearance,
      builder:(context,child){
        final media=MediaQuery.of(context);
        return MediaQuery(data:media.copyWith(disableAnimations:media.disableAnimations||_preferences.value.reduceMotion),child:child!);
      },
      home:FirstRunGate(controller:_controller,allowPersonalization:true,allowAppearance:false,
        restorePage:(_)=>FreshRestoreScreen(restore:_vault.restoreFresh,documents:AndroidBackupDocuments()),
        home:(context)=>MetadataConsumerHome(worker:_vault.worker,preferences:_preferences,
          openBackup:(ctx) async {await Navigator.push(ctx,MaterialPageRoute(builder:(_)=>BackupScreen(
            service:MetadataBackupService(_vault.worker,AndroidBackupDocuments()))));}))));
}
