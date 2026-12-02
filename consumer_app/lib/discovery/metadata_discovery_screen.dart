import 'dart:async';
import 'package:flutter/material.dart';
import 'package:navin_journal_editor/metadata_storage_worker.dart';
import '../design/journal_components.dart';
import '../design/journal_theme.dart';
import '../design/journal_editorial.dart';
import '../design/journal_index.dart';
import '../design/journal_page_detail.dart';
import '../library/metadata_page_reader.dart';

enum MetadataMemoryMode { timeline, calendar, anniversary, favorites }

/// One query at a time; changes coalesce while busy. Older results never
/// replace newer filters. Only the current page of labels is retained.
class MetadataDiscoveryScreen extends StatefulWidget {
  const MetadataDiscoveryScreen({super.key,required this.worker,required this.discover});
  final MetadataStorageWorker worker;
  final bool discover;
  @override State<MetadataDiscoveryScreen> createState()=>_MetadataDiscoveryScreenState();
}
class _MetadataDiscoveryScreenState extends State<MetadataDiscoveryScreen>{
  final _query=TextEditingController();
  MetadataMemoryMode _mode=MetadataMemoryMode.timeline;
  DateTime _day=DateTime.now();
  DateTimeRange? _range;
  String? _journal,_mood,_tag;
  bool _favorites=false,_running=false,_loading=true,_failed=false,_navigating=false;
  int _generation=0,_offset=0;
  Timer? _debounce;
  Map<String,dynamic>? _result;
  static const _limit=30;
  static const _moods=['calm','happy','hopeful','sad','anxious','angry','tired','grateful','neutral'];
  @override void initState(){super.initState();unawaited(_drain());}
  @override void didUpdateWidget(covariant MetadataDiscoveryScreen oldWidget){
    super.didUpdateWidget(oldWidget);
    if(oldWidget.discover!=widget.discover){_invalidate();}
  }
  void _invalidate({bool reset=true,bool typing=false}){
    if(!mounted)return;
    _generation++;
    if(reset)_offset=0;
    setState((){_loading=true;_failed=false;});
    _debounce?.cancel();
    if(typing){_debounce=Timer(const Duration(milliseconds:300),(){_debounce=null;unawaited(_drain());});}
    else{_debounce=null;unawaited(_drain());}
  }
  Map<String,Object?> _filters(){
    final today=DateTime.now();
    final day=DateTime(_day.year,_day.month,_day.day);
    return {'offset':_offset,'limit':_limit,
      if(widget.discover)...{
        'query':_query.text,'journalId':_journal,'mood':_mood,'tag':_tag,'favoritesOnly':_favorites,
        if(_range!=null)'fromMs':DateTime(_range!.start.year,_range!.start.month,_range!.start.day).millisecondsSinceEpoch,
        if(_range!=null)'beforeMs':DateTime(_range!.end.year,_range!.end.month,_range!.end.day+1).millisecondsSinceEpoch,
      }else...{
        'favoritesOnly':_mode==MetadataMemoryMode.favorites,
        if(_mode==MetadataMemoryMode.calendar)...{
          'fromMs':day.millisecondsSinceEpoch,
          'beforeMs':DateTime(day.year,day.month,day.day+1).millisecondsSinceEpoch,
        },
        if(_mode==MetadataMemoryMode.anniversary)...{
          'anniversaryMonth':today.month,'anniversaryDay':today.day,'beforeYear':today.year,
        },
      }};
  }
  Future<void> _drain() async{
    if(_running||_navigating||!mounted||_debounce!=null)return;
    _running=true;
    try{
      while(mounted){
        final revision=_generation;
        final filters=_filters();
        if(widget.discover&&_query.text.runes.length>256){
          if(mounted)setState((){_loading=false;_failed=true;_result=null;});
          break;
        }
        try{
          final next=await widget.worker.discover(filters);
          if(!mounted)return;
          if(revision==_generation){
            setState((){_result=next;_loading=false;_failed=false;});
            break;
          }
        }catch(_){
          if(!mounted)return;
          if(revision==_generation||widget.worker.requiresReopen){
            setState((){_loading=false;_failed=true;_result=null;});
            break;
          }
        }
        if(_debounce!=null)break;
      }
    }finally{_running=false;}
  }
  Future<void> _open(Map row,Map result) async{
    if(_loading||_running||_navigating||widget.worker.requiresReopen)return;
    final journals=result['journals'] as List;
    final journal=journals.singleWhere((j)=>j['id']==row['journalId']);
    _navigating=true;
    try{
      await Navigator.push(context,MaterialPageRoute(builder:(_)=>MetadataPageReader(
        worker:widget.worker,entryId:row['id'] as String,journalId:journal['id'] as String,
        journalName:journal['name'] as String,writable:true)));
    }finally{_navigating=false;if(mounted)_invalidate();}
  }
  Future<void> _dates() async{
    final now=DateTime.now();
    final chosen=await showDateRangePicker(context:context,firstDate:DateTime(1),lastDate:DateTime(9999,12,31),
      initialDateRange:_range??DateTimeRange(start:DateTime(now.year,now.month,1),end:now));
    if(chosen!=null&&mounted){_range=chosen;_invalidate();}
  }
  @override void dispose(){_debounce?.cancel();_query.dispose();super.dispose();}

  Widget _filtersUi(Map<String,dynamic>? data){
    final journals=data?['journals'] as List? ?? const [];
    final tags=List<String>.from(data?['availableTags'] as List? ?? const []);
    final selectedJournal=journals.any((j)=>j['id']==_journal)?_journal:null;
    final selectedTag=tags.contains(_tag)?_tag:null;
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      TextField(controller:_query,maxLength:256,onChanged:(_)=>_invalidate(typing:true),
        textInputAction:TextInputAction.search,onSubmitted:(_)=>_invalidate(),
        decoration:InputDecoration(labelText:'Search words or tags',prefixIcon:const Icon(Icons.search),
          suffixIcon:IconButton(tooltip:'Clear search',onPressed:(){_query.clear();_invalidate();},icon:const Icon(Icons.close)))),
      const SizedBox(height:8),
      DropdownButtonFormField<String>(key:ValueKey('journal:'+ (selectedJournal??'')),initialValue:selectedJournal,
        isExpanded:true,decoration:const InputDecoration(labelText:'Journal'),
        items:[const DropdownMenuItem<String>(value:null,child:Text('All journals')),
          for(final j in journals)DropdownMenuItem<String>(value:j['id'] as String,child:Text(j['name'] as String,overflow:TextOverflow.ellipsis))],
        onChanged:(value){_journal=value;_invalidate();}),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(key:ValueKey('mood:'+(_mood??'')),initialValue:_mood,
        isExpanded:true,decoration:const InputDecoration(labelText:'Mood'),
        items:[const DropdownMenuItem<String>(value:null,child:Text('All moods')),
          for(final m in _moods)DropdownMenuItem<String>(value:m,child:Text(m))],
        onChanged:(value){_mood=value;_invalidate();}),
      const SizedBox(height:12),
      DropdownButtonFormField<String>(key:ValueKey('tag:'+(selectedTag??'')),initialValue:selectedTag,
        isExpanded:true,decoration:const InputDecoration(labelText:'Tag'),
        items:[const DropdownMenuItem<String>(value:null,child:Text('All tags')),
          for(final t in tags)DropdownMenuItem<String>(value:t,child:Text(t,overflow:TextOverflow.ellipsis))],
        onChanged:(value){_tag=value;_invalidate();}),
      const SizedBox(height:8),
      Wrap(spacing:8,runSpacing:8,children:[
        FilterChip(label:const Text('Favorites only'),selected:_favorites,onSelected:(v){_favorites=v;_invalidate();}),
        OutlinedButton.icon(onPressed:_dates,icon:const Icon(Icons.date_range_outlined),label:Text(_range==null?'Date range':
          MaterialLocalizations.of(context).formatShortDate(_range!.start)+' – '+MaterialLocalizations.of(context).formatShortDate(_range!.end))),
        if(_range!=null||_journal!=null||_mood!=null||_tag!=null||_favorites)
          TextButton(onPressed:(){_range=null;_journal=null;_mood=null;_tag=null;_favorites=false;_invalidate();},child:const Text('Clear filters')),
      ]),
    ]);
  }
  Widget _memoryControls()=>Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    Wrap(spacing:8,runSpacing:8,children:[
      for(final mode in MetadataMemoryMode.values)ChoiceChip(
        label:Text(switch(mode){MetadataMemoryMode.timeline=>'Timeline',MetadataMemoryMode.calendar=>'Calendar',
          MetadataMemoryMode.anniversary=>'On this day',MetadataMemoryMode.favorites=>'Favorites'}),
        selected:_mode==mode,onSelected:(_){_mode=mode;_invalidate();}),
    ]),
    if(_mode==MetadataMemoryMode.calendar)...[
      const SizedBox(height:12),JournalSurface(padding:EdgeInsets.zero,child:CalendarDatePicker(
        initialDate:_day,firstDate:DateTime(1),lastDate:DateTime(9999,12,31),
        onDateChanged:(value){_day=value;_invalidate();})),
    ],
    if(_mode==MetadataMemoryMode.anniversary)const Padding(padding:EdgeInsets.only(top:12),
      child:Text('Memories from this date in earlier years.')),
  ]);
  Widget _results(Map<String,dynamic> data){
    final rows=data['rows'] as List,total=data['total'] as int;
    final names={for(final j in data['journals'] as List)j['id']:j['name'] as String};
    final local=MaterialLocalizations.of(context);
    final children=<Widget>[];
    String? previous;
    for(final row in rows){
      final date=local.formatFullDate(DateTime.fromMillisecondsSinceEpoch(row['dateMs'] as int));
      if(date!=previous){children.add(Padding(padding:const EdgeInsets.only(top:24,bottom:12),
        child:Semantics(header:true,child:PageImprint(label:date))));previous=date;}
      children.add(Padding(padding:const EdgeInsets.only(bottom:8),child:JournalIndexRow(
        title:row['label'] as String,date:DateTime.fromMillisecondsSinceEpoch(row['dateMs'] as int),
        showDate:false,journalName:names[row['journalId']]??'Journal',
        metadata:[if(row['mood']!=null)row['mood'] as String,...List<String>.from(row['tags'] as List)].join(' · '),
        favorite:row['favorite']==true,onOpen:()=>_open(row as Map,data))));
    }
    return Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Semantics(liveRegion:true,child:Text(total.toString()+(total==1?' entry':' entries'),
        style:Theme.of(context).textTheme.labelLarge?.copyWith(color:JournalPalette.of(context).secondary))),
      if(rows.isEmpty)const Padding(padding:EdgeInsets.only(top:12),child:JournalMessage(
        icon:Icons.book_outlined,title:'No matching memories',description:'Saved entries will appear when they match this view.')),
      ...children,
      if(total>_limit||_offset>0)Wrap(alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,children:[
        TextButton(onPressed:_offset>0?(){_offset-= _limit;_invalidate(reset:false);}:null,child:const Text('Previous')),
        Text(rows.isEmpty?'0 on this page':(_offset+1).toString()+'–'+(_offset+rows.length).toString()),
        TextButton(onPressed:_offset+rows.length<total?(){_offset+=_limit;_invalidate(reset:false);}:null,child:const Text('Next')),
      ]),
    ]);
  }
  @override Widget build(BuildContext context)=>JournalPage(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
    EditorialHeading(kicker:widget.discover?'THE ARCHIVAL INDEX':'THE MEMORY ARCHIVE',
      title:widget.discover?'Find a memory':'A life in pages',
      description:widget.discover?'Search the words you have saved.':'Return to the moments you have written down.'),
    const SizedBox(height:24),
    if(widget.discover)BoundPaper(child:_filtersUi(_result))else _memoryControls(),
    const SizedBox(height:20),
    if(_loading)const Center(child:CircularProgressIndicator())
    else if(_failed)JournalMessage(icon:Icons.error_outline,title:'Could not read memories',
      description:widget.discover&&_query.text.runes.length>256?'Shorten the search to 256 Unicode characters.':widget.worker.requiresReopen?'Reopen the vault before continuing.':'No journal data was changed.',
      isError:true,actionLabel:'Retry',onAction:widget.worker.requiresReopen?null:()=>_invalidate())
    else if(_result!=null)_results(_result!),
  ]));
}
