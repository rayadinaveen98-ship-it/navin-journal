/// Pure projection of a validated current snapshot, used in the storage
/// isolate. No persistent search index, history, media bytes or body export.
library;

Map<String,dynamic> queryMetadataDiscovery(Map<String,dynamic> snapshot,{
  String query='',String? journalId,String? mood,String? tag,bool favoritesOnly=false,
  int? fromMs,int? beforeMs,int? anniversaryMonth,int? anniversaryDay,int? beforeYear,
  int offset=0,int limit=30,
}){
  if(query.runes.length>256||offset<0||offset>1000||limit<1||limit>50||
    (fromMs!=null&&beforeMs!=null&&fromMs>=beforeMs)||
    ((anniversaryMonth==null||anniversaryDay==null||beforeYear==null)&&
     (anniversaryMonth!=null||anniversaryDay!=null||beforeYear!=null))||
    (anniversaryMonth!=null&&(anniversaryMonth<1||anniversaryMonth>12||anniversaryDay!<1||anniversaryDay>31))) {
    throw ArgumentError('Invalid discovery query');
  }
  final journals={for(final j in snapshot['journals'] as List)
    if(j['deletedAtMs']==null&&j['archived']==false)j['id']:j};
  final annotations={for(final a in snapshot['annotations'] as List)
    (a['entryId'],a['version']):a};
  final terms=query.trim().toLowerCase().split(RegExp(r'\s+')).where((w)=>w.isNotEmpty).toList();
  final rows=<Map<String,dynamic>>[];
  final availableTags=<String,String>{};
  final counts=<String,int>{};
  var favorites=0;
  for(final e in snapshot['entries'] as List){
    if(e['deletedAtMs']!=null||!journals.containsKey(e['journalId']))continue;
    final a=annotations[(e['id'],e['version'])] as Map?;
    final tags=List<String>.from(a?['tags'] as List? ?? const []);
    for(final t in tags){availableTags.putIfAbsent(t.toLowerCase(),()=>t);}
    final savedMood=a?['mood'] as String?;
    if(savedMood!=null)counts.update(savedMood,(v)=>v+1,ifAbsent:()=>1);
    final favorite=a?['favorite']==true;
    if(favorite)favorites++;
    if(journalId!=null&&e['journalId']!=journalId)continue;
    if(mood!=null&&savedMood!=mood)continue;
    if(tag!=null&&!tags.any((t)=>t.toLowerCase()==tag.toLowerCase()))continue;
    if(favoritesOnly&&!favorite)continue;
    final stamp=(e['eventAtMs']??e['createdAtMs']) as int;
    if((fromMs!=null&&stamp<fromMs)||(beforeMs!=null&&stamp>=beforeMs))continue;
    if(anniversaryMonth!=null){
      final day=DateTime.fromMillisecondsSinceEpoch(stamp);
      if(day.month!=anniversaryMonth||day.day!=anniversaryDay||day.year>=beforeYear!)continue;
    }
    final title=(e['title'] as String).trim();
    final body=e['body'] as String;
    final searchable=(title+'\n'+body+'\n'+tags.join(' ')).toLowerCase();
    if(!terms.every(searchable.contains))continue;
    // Bounded display label, no full body/history crosses isolate boundary.
    final first=title.isNotEmpty?title:body.trim().split('\n').first;
    final label=String.fromCharCodes(first.runes.take(100));
    rows.add({'id':e['id'],'journalId':e['journalId'],'version':e['version'],
      'label':label.isEmpty?'Untitled page':label,'dateMs':stamp,
      'mood':savedMood,'tags':tags,'favorite':favorite});
  }
  rows.sort((a,b){
    final c=(b['dateMs'] as int).compareTo(a['dateMs'] as int);
    return c!=0?c:(a['id'] as String).compareTo(b['id'] as String);
  });
  final sortedTags=availableTags.values.toList()..sort((a,b)=>a.toLowerCase().compareTo(b.toLowerCase()));
  return {'total':rows.length,'offset':offset,'rows':rows.skip(offset).take(limit).toList(),
    'journals':[for(final j in journals.values){'id':j['id'],'name':j['name']}],
    'availableTags':sortedTags,'moodCounts':counts,'favoriteCount':favorites};
}
