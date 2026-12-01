/// Read-only projection of the authoritative metadata worker catalog.
class MetadataLibraryModel {
  MetadataLibraryModel(Map<String,dynamic> catalog):
    journals=_rows(catalog['journals']),entries=_rows(catalog['entries']),
    presentation=_rows(catalog['journalPresentation']),
    annotations=_rows(catalog['annotations']),
    profile=Map<String,dynamic>.unmodifiable(catalog['profile'] as Map);
  final List<Map<String,dynamic>> journals,entries,presentation,annotations;
  final Map<String,dynamic> profile;
  static List<Map<String,dynamic>> _rows(dynamic value)=>List.unmodifiable([
    for(final row in value as List) Map<String,dynamic>.unmodifiable(row as Map),
  ]);
  Map<String,dynamic> journal(String id)=>journals.singleWhere((j)=>j['id']==id);
  Map<String,dynamic> appearance(String id)=>presentation.singleWhere((p)=>p['journalId']==id);
  static bool writable(Map<String,dynamic> j)=>j['archived']==false&&j['deletedAtMs']==null;
  List<String> get order {
    final sorted=presentation.toList()..sort((a,b)=>(a['order'] as int).compareTo(b['order'] as int));
    return sorted.map((p)=>p['journalId'] as String).toList();
  }
  List<Map<String,dynamic>> shelf({required bool trash})=>[
    for(final id in order)if((journal(id)['deletedAtMs']!=null)==trash)journal(id),
  ];
  List<Map<String,dynamic>> pages(String id,{required bool trash}){
    final result=entries.where((e)=>e['journalId']==id&&(e['deletedAtMs']!=null)==trash).toList();
    result.sort((a,b){
      final date=(b['updatedAtMs'] as int).compareTo(a['updatedAtMs'] as int);
      return date!=0?date:(a['id'] as String).compareTo(b['id'] as String);
    });
    return result;
  }
  Map<String,dynamic>? annotation(Map<String,dynamic> entry){
    for(final a in annotations){
      if(a['entryId']==entry['id']&&a['version']==entry['version'])return a;
    }
    return null;
  }
  /// Swap visible neighbors inside the *complete* order, retaining positions
  /// of hidden trash records. The engine checks the original complete order.
  List<String>? moveVisible(String id,int delta){
    if(delta!=1&&delta!=-1)return null;
    final visible=shelf(trash:false).map((j)=>j['id'] as String).toList();
    final at=visible.indexOf(id),next=at+delta;
    if(at<0||next<0||next>=visible.length)return null;
    final all=order,i=all.indexOf(id),k=all.indexOf(visible[next]);
    all[i]=visible[next];all[k]=id;
    return all;
  }
  static String title(Map<String,dynamic> e){
    final text=(e['title'] as String).trim();
    return text.isEmpty?'Untitled page':text;
  }
}
