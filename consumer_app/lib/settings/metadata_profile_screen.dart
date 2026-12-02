import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../design/journal_editorial.dart';
import '../first_run/onboarding_screen.dart';
import '../library/metadata_library_model.dart';
import 'metadata_profile_model.dart';
import 'local_preferences.dart';

/// Profile and settings for the schema-3 QA shell. A recovery route is only
/// displayed when the host provides a real V4 consumer service. Never route
/// a metadata vault through the older schema-2 backup screen.
class MetadataProfileScreen extends StatefulWidget{
  const MetadataProfileScreen({super.key,required this.worker,required this.preferences,this.openBackup,this.openAccount,this.embedded=false});
  final MetadataStorageWorker worker;
  final bool embedded;
  final PreferencesController preferences;
  final Future<void> Function(BuildContext)? openBackup,openAccount;
  @override State<MetadataProfileScreen> createState()=>_MetadataProfileScreenState();
}
class _MetadataProfileScreenState extends State<MetadataProfileScreen>{
  late Future<MetadataProfileModel> _profile;
  bool _busy=false;
  String? _notice;
  @override void initState(){super.initState();_profile=_load();}
  Future<MetadataProfileModel> _load() async=>MetadataProfileModel(MetadataLibraryModel(await widget.worker.catalog()));
  bool get _enabled=>!_busy&&!widget.worker.requiresReopen;
  void _reload(){if(mounted)setState(()=>_profile=_load());}
  Future<void> _update(MetadataProfileModel old,String name,String? id) async{
    if(!_enabled)return;
    setState((){_busy=true;_notice=null;});
    try{
      await widget.worker.updateProfile(expectedName:old.name,expectedDefault:old.defaultId,
        name:name,defaultJournalId:id);
      final confirmed=await _load();
      if(confirmed.name!=name||confirmed.defaultId!=id)throw StateError('Profile not confirmed');
      if(mounted)setState(()=>_profile=Future.value(confirmed));
    }on MetadataWorkerConflict{
      if(mounted)setState(()=>_notice='Your profile changed. Review the saved values.');
    }catch(_){
      if(mounted)setState(()=>_notice=widget.worker.requiresReopen?
        'Change unconfirmed. Reopen the vault before retrying.':'Could not confirm the profile change.');
    }finally{
      if(mounted){
        setState(()=>_busy=false);
        if(!widget.worker.requiresReopen&&_notice!=null)_reload();
      }
    }
  }
  Future<void> _editName(MetadataProfileModel model) async{
    if(!_enabled)return;
    final name=await showDialog<String>(context:context,builder:(_)=>_NameDialog(initial:model.name));
    if(name==null||!mounted||name==model.name)return;
    await _update(model,name,model.defaultId);
  }
  Future<void> _chooseDefault(MetadataProfileModel model) async{
    if(!_enabled)return;
    final chosen=await showDialog<String>(context:context,builder:(ctx)=>SimpleDialog(
      title:const Text('Default journal'),
      children:[
        SimpleDialogOption(onPressed:()=>Navigator.pop(ctx,''),child:const Text('No default')),
        for(final j in model.writable)SimpleDialogOption(
          onPressed:()=>Navigator.pop(ctx,j['id'] as String),
          child:Row(children:[Expanded(child:Text(j['name'] as String)),
            if(j['id']==model.defaultId)const Icon(Icons.check)])),
      ]));
    if(chosen==null||!mounted)return;
    final id=chosen.isEmpty?null:chosen;
    if(id!=model.defaultId)await _update(model,model.name,id);
  }
  Future<void> _settings() async{
    if(!_enabled)return;
    await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataSettingsScreen(
      preferences:widget.preferences,openBackup:widget.openBackup)));
    if(mounted&&!widget.worker.requiresReopen)_reload();
  }
  @override Widget build(BuildContext context)=>Scaffold(appBar:widget.embedded?null:AppBar(title:const Text('Your space'),
    actions:[IconButton(tooltip:'Settings',onPressed:_enabled?_settings:null,icon:const Icon(Icons.settings_outlined))]),
    body:FutureBuilder<MetadataProfileModel>(future:_profile,builder:(context,s){
      if(s.connectionState!=ConnectionState.done)return const Center(child:CircularProgressIndicator());
      if(!s.hasData||s.hasError)return JournalPage(child:JournalMessage(icon:Icons.error_outline,title:'Profile unavailable',
        description:widget.worker.requiresReopen?'Reopen the vault before continuing.':'Could not read the saved profile.',
        actionLabel:'Reload',onAction:_enabled?_reload:null,isError:true));
      final m=s.data!,p=JournalPalette.of(context);
      return JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Row(children:[
            CircleAvatar(radius:34,backgroundColor:p.subtle,foregroundColor:p.action,
              child:m.initial==null?const Icon(Icons.person_outline,size:30):
                Padding(padding:const EdgeInsets.all(8),child:FittedBox(fit:BoxFit.scaleDown,
                  child:Text(m.initial!,style:const TextStyle(fontFamily:'serif',fontSize:28))))),
            const Spacer(),IconButton(tooltip:'Edit display name',onPressed:_enabled?()=>_editName(m):null,icon:const Icon(Icons.edit_outlined)),
          ]),
          const SizedBox(height:16),EditorialHeading(kicker:'THE AUTHOR',title:m.displayTitle,
            description:'Your local author profile'),
        ])),
        if(_notice!=null)Padding(padding:const EdgeInsets.only(top:16),child:Text(_notice!,style:TextStyle(color:p.error))),
        if(_busy)const LinearProgressIndicator(),
        const SizedBox(height:24),
        Semantics(header:true,child:Text('Your journey',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
        const SizedBox(height:12),
        BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          for(final item in [('Journals',m.journalCount),('Saved pages',m.entryCount),('Days written',m.dayCount),('Favorites',m.favoriteCount)])
            Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Row(children:[
              Expanded(child:Text(item.$1)),const SizedBox(width:12),
              Text(item.$2.toString(),style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif')),
            ])),
          const SizedBox(height:8),
          Text('Includes archived journals; excludes Trash. Days count original writing dates.',
            style:Theme.of(context).textTheme.bodySmall),
        ])),
        const SizedBox(height:24),
        Semantics(header:true,child:Text('Personalization',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.bookmark_outline),
          title:const Text('Default journal'),subtitle:Text(m.defaultName??'Choose a journal each time'),
          trailing:const Icon(Icons.chevron_right),onTap:_enabled?()=>_chooseDefault(m):null),
        const SizedBox(height:16),
        if(widget.openAccount!=null)JournalAction(label:'Google account',secondary:true,
          onPressed:_enabled&&!widget.worker.busy?()=>widget.openAccount!(context):null),
        JournalAction(label:'Settings',secondary:true,onPressed:_enabled?_settings:null),
      ]));
    }));
}
class _NameDialog extends StatefulWidget{
  const _NameDialog({required this.initial});
  final String initial;
  @override State<_NameDialog> createState()=>_NameDialogState();
}
class _NameDialogState extends State<_NameDialog>{
  late final TextEditingController _field=TextEditingController(text:widget.initial);
  final _form=GlobalKey<FormState>();
  @override void dispose(){_field.dispose();super.dispose();}
  @override Widget build(BuildContext context)=>AlertDialog(title:const Text('Your display name'),
    content:Form(key:_form,child:TextFormField(controller:_field,autofocus:true,maxLength:80,
      decoration:const InputDecoration(labelText:'Name (optional)'),
      validator:(v)=>MetadataProfileModel.validateName(v??''))),
    actions:[
      TextButton(onPressed:()=>Navigator.pop(context),child:const Text('Cancel')),
      FilledButton(onPressed:(){if(_form.currentState!.validate())Navigator.pop(context,_field.text.trim());},child:const Text('Save')),
    ]);
}

/// Existing verified-readback preference contract, shared by the app theme.
/// Personal identity is not stored in preferences.
class MetadataSettingsScreen extends StatelessWidget{
  const MetadataSettingsScreen({super.key,required this.preferences,this.openBackup});
  final PreferencesController preferences;
  final Future<void> Function(BuildContext)? openBackup;
  @override Widget build(BuildContext context)=>Scaffold(appBar:AppBar(title:const Text('Settings')),
    body:ListenableBuilder(listenable:preferences,builder:(context,_){
      final p=preferences.value,enabled=preferences.available&&!preferences.busy;
      return JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
        const EditorialHeading(kicker:'YOUR PREFERENCES',title:'Make it yours',
          description:'Your journal, in your own style.'),
        const SizedBox(height:24),
        Semantics(header:true,child:Text('Appearance',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
        const SizedBox(height:12),
        JournalSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          Wrap(spacing:8,runSpacing:8,children:[
            for(final mode in ThemeMode.values)ChoiceChip(
              label:Text(switch(mode){ThemeMode.system=>'System',ThemeMode.light=>'Still Pages',ThemeMode.dark=>'Midnight Archive'}),
              selected:p.appearance==mode,onSelected:enabled?(_){preferences.update(p.copyWith(appearance:mode));}:null),
          ]),
          const SizedBox(height:20),
          Text('Reading and writing size',style:Theme.of(context).textTheme.titleLarge),
          const SizedBox(height:8),
          Wrap(spacing:8,runSpacing:8,children:[
            for(final size in LocalPreferences.allowedSizes)ChoiceChip(label:Text(size.toInt().toString()),
              selected:p.textSize==size,onSelected:enabled?(_){preferences.update(p.copyWith(textSize:size));}:null),
          ]),
          const SizedBox(height:12),
          BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text('Reading preview',style:Theme.of(context).textTheme.labelMedium),const SizedBox(height:8),
            Text('A little room for your thoughts.',style:JournalTheme.reading(context,size:p.textSize)),
          ])),
          const Divider(),
          SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Reduce motion'),
            subtitle:const Text('System accessibility preferences are always respected.'),
            value:p.reduceMotion,onChanged:enabled?(v){preferences.update(p.copyWith(reduceMotion:v));}:null),
          if(preferences.busy)const LinearProgressIndicator(),
          if(preferences.error!=null)...[
            Text(preferences.error!,style:TextStyle(color:JournalPalette.of(context).error)),
            TextButton(onPressed:preferences.busy?null:preferences.reload,child:const Text('Check saved preferences')),
          ],
        ])),
        const SizedBox(height:24),
        Semantics(header:true,child:Text('Privacy and recovery',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
        const SizedBox(height:12),
        JournalSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
          const Row(children:[Icon(Icons.shield_outlined),SizedBox(width:12),Expanded(child:Text('Local encrypted storage'))]),
          const SizedBox(height:8),
          const Text('This QA version stores journal records locally. It is not yet approved for sensitive personal writing. Local saves are not a separate backup.'),
          if(openBackup!=null)ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.save_alt),
            title:const Text('Backup and verification'),trailing:const Icon(Icons.chevron_right),
            onTap:()=>openBackup!(context))
          else const Padding(padding:EdgeInsets.only(top:12),child:Text('V4 backup and restoration interface is not connected yet.')),
          const SizedBox(height:8),
          const Text('Cloud sync and account access are not enabled.'),
          const Divider(),
          const Text('Manage deletion in Journals → Trash. Permanent deletion removes eligible records from the current journal, not previously exported archives. Attachments can be removed from a saved page.'),
          const SizedBox(height:8),
          const Text('Screen capture protection is configured on Android. Use the shield in the main app bar to enable device-credential startup lock, lock now or erase local journal data. These QA controls are not biometric-bound and do not lock automatically in the background.'),
        ])),
        const SizedBox(height:24),
        Semantics(header:true,child:Text('Help and about',style:Theme.of(context).textTheme.titleLarge?.copyWith(fontFamily:'serif'))),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.auto_stories_outlined),title:const Text('Show app tour'),
          trailing:const Icon(Icons.chevron_right),onTap:()=>Navigator.push(context,MaterialPageRoute(
            builder:(ctx)=>OnboardingScreen(replay:true,onFinish:()=>Navigator.pop(ctx))))),
        ListTile(contentPadding:EdgeInsets.zero,leading:const Icon(Icons.info_outline),title:const Text('About Navin Journal'),
          trailing:const Icon(Icons.chevron_right),onTap:()=>showAboutDialog(context:context,
            applicationName:'Navin Journal',applicationVersion:'0.4.0 · QA candidate',
            children:[const Text('A private space for writing and remembering. This candidate is still in development.')])),
      ]));
    }));
}
