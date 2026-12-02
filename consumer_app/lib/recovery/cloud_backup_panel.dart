import 'package:flutter/material.dart';
import 'package:navin_journal_core/cloud_backup_schedule.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';

/// Host-provided verified projection. No keys, account details, token,
/// path or recovery material can enter this UI. A missing port means
/// unavailable, not a pretend settings demo.
@immutable
class CloudBackupView {
  const CloudBackupView({required this.frequency,required this.wifiOnly,
    required this.pending,required this.available,required this.lastVerifiedAt,
    required this.nextDueAt});
  final BackupFrequency frequency;
  final bool wifiOnly,pending,available;
  final DateTime? lastVerifiedAt,nextDueAt;
}
abstract interface class CloudBackupSettingsPort {
  Future<CloudBackupView> read();
  Future<void> configure(BackupFrequency frequency,bool wifiOnly);
  Future<void> runOrReconcile();
}
class CloudBackupPanel extends StatefulWidget {
  const CloudBackupPanel({super.key,this.port,this.enabled=true,this.localStatus});
  final String? localStatus;
  final CloudBackupSettingsPort? port;
  final bool enabled;
  @override State<CloudBackupPanel> createState()=>_CloudBackupPanelState();
}
class _CloudBackupPanelState extends State<CloudBackupPanel> {
  CloudBackupView? _view;
  bool _busy=false;
  String? _message;
  int _generation=0;
  @override void initState(){super.initState();_reload();}
  @override void didUpdateWidget(covariant CloudBackupPanel old){
    super.didUpdateWidget(old);
    if(!identical(old.port,widget.port)||old.enabled!=widget.enabled){
      _generation++;_view=null;_busy=false;_message=null;
      if(widget.enabled)_reload();
    }
  }
  Future<void> _reload()async{
    final port=widget.port;
    if(port==null||!widget.enabled||_busy)return;
    await _perform(port,()async{});
  }
  Future<void> _perform(CloudBackupSettingsPort port,Future<void> Function() work,
    {BackupFrequency? expectedFrequency,bool? expectedWifi})async{
    if(_busy||!widget.enabled||!identical(port,widget.port))return;
    final generation=++_generation;
    setState((){_busy=true;_message=null;});
    try{
      await work();
      final result=await port.read();
      if(!mounted||generation!=_generation)return;
      if((expectedFrequency!=null&&result.frequency!=expectedFrequency)||
        (expectedWifi!=null&&result.wifiOnly!=expectedWifi)){
        throw StateError('Settings readback mismatch');
      }
      setState(()=>_view=result);
    }catch(_){
      if(mounted&&generation==_generation)setState((){
        _view=null;_message='Cloud status not confirmed. Check again before retrying.';
      });
    }finally{
      if(mounted&&generation==_generation)setState(()=>_busy=false);
    }
  }
  String _date(BuildContext context,DateTime? value){
    if(value==null)return 'Not yet';
    final d=value.toLocal(),l=MaterialLocalizations.of(context);
    return l.formatMediumDate(d)+' · '+l.formatTimeOfDay(TimeOfDay.fromDateTime(d));
  }
  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context),port=widget.port,v=_view;
    final available=port!=null&&v!=null&&v.available&&widget.enabled;
    final controls=available&&!_busy;
    final preferences=controls&&v?.pending==false;
    return JournalSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      ExcludeSemantics(child:Icon(Icons.cloud_outlined,color:p.action,size:30)),
      const SizedBox(height:12),
      Text('Cloud backup',style:Theme.of(context).textTheme.titleLarge),
      const SizedBox(height:8),
      Text(port==null?'Cloud backup is not enabled in this build. Your manual archives remain available.':
        v?.pending==true?'An unfinished backup must be checked before starting another.':
        'Encrypted recovery points. Your recovery key is required to open them.',
        style:Theme.of(context).textTheme.bodyMedium),
      if(port==null&&widget.localStatus!=null)...[
        const SizedBox(height:12),
        Text(widget.localStatus!,style:Theme.of(context).textTheme.bodyMedium?.copyWith(color:p.secondary)),
      ],
      if(port!=null)...[
        const SizedBox(height:16),
        Semantics(liveRegion:true,child:Text(_message??(!available?
          'Cloud status unavailable':v!.pending?'Backup confirmation pending':'Last verified backup: '+_date(context,v.lastVerifiedAt)),
          style:TextStyle(color:p.secondary))),
        if(_busy)const Padding(padding:EdgeInsets.symmetric(vertical:12),child:LinearProgressIndicator()),
        if(v!=null&&available)...[
          const SizedBox(height:16),
          Text('Automatic backup',style:Theme.of(context).textTheme.labelLarge),
          for(final frequency in BackupFrequency.values)
            RadioListTile<BackupFrequency>(contentPadding:EdgeInsets.zero,value:frequency,
              groupValue:v.frequency,title:Text(switch(frequency){
                BackupFrequency.off=>'Off',BackupFrequency.daily=>'Daily',BackupFrequency.weekly=>'Weekly'}),
              subtitle:Text(switch(frequency){BackupFrequency.off=>'Manual backups only',
                BackupFrequency.daily=>'Every 24 hours when unlocked and connected',
                BackupFrequency.weekly=>'Every seven days when unlocked and connected'}),
              onChanged:preferences?(next){
                if(next!=null)_perform(port!,()=>port.configure(next,v.wifiOnly),expectedFrequency:next,expectedWifi:v.wifiOnly);
              }:null),
          SwitchListTile(contentPadding:EdgeInsets.zero,value:v.wifiOnly,title:const Text('Wi-Fi only'),
            onChanged:preferences?(next)=>_perform(port!,()=>port.configure(v.frequency,next),
              expectedFrequency:v.frequency,expectedWifi:next):null),
          if(v.nextDueAt!=null&&!v.pending)Text('Next eligible: '+_date(context,v.nextDueAt)),
          const SizedBox(height:12),
          JournalAction(label:v.pending?'Check unfinished backup':'Back up now',
            onPressed:controls?()=>_perform(port!,port.runOrReconcile):null),
        ],
        if(!available&&!_busy)JournalAction(label:'Check cloud status',secondary:true,
          onPressed:widget.enabled?_reload:null),
      ],
      const SizedBox(height:12),
      Text('Keep your recovery key separately. Google sign-in alone cannot recover encrypted content.',
        style:Theme.of(context).textTheme.bodyMedium?.copyWith(color:p.secondary)),
    ]));
  }
}
