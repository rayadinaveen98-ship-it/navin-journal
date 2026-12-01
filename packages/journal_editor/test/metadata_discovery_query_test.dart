import 'package:test/test.dart';
import 'package:navin_journal_editor/metadata_discovery_query.dart';

void main(){
  final day=DateTime(2024,12,1,12).millisecondsSinceEpoch;
  Map<String,dynamic> entry(String id,String j,String body,{int? deleted})=>{'id':id,'journalId':j,
    'version':2,'title':'','body':body,'createdAtMs':day,'eventAtMs':null,'deletedAtMs':deleted};
  final snapshot=<String,dynamic>{
    'journals':[{'id':'j','name':'Personal','archived':false,'deletedAtMs':null},
      {'id':'a','name':'Archive','archived':true,'deletedAtMs':null},
      {'id':'t','name':'Trash','archived':false,'deletedAtMs':1}],
    'entries':[entry('one','j','Cinema తెలుగు page'),entry('two','j','Other words'),
      entry('hidden','a','Cinema తెలుగు'),entry('trashedJournal','t','Cinema తెలుగు'),
      entry('trashedPage','j','Cinema తెలుగు',deleted:1)],
    'annotations':[
      {'entryId':'one','version':1,'mood':'sad','favorite':false,'tags':['Old']},
      {'entryId':'one','version':2,'mood':'happy','favorite':true,'tags':['Cinema']},
      {'entryId':'hidden','version':2,'mood':'angry','favorite':true,'tags':['Hidden']},
    ],
  };
  test('English Telugu and tags search only active current records',(){
    final r=queryMetadataDiscovery(snapshot,query:'CINEMA తెలుగు',tag:'cinema',mood:'happy',favoritesOnly:true);
    expect(r['total'],1);expect(r['rows'][0]['id'],'one');
    expect(r['rows'][0].containsKey('body'),isFalse);
    expect(r['availableTags'],['Cinema']);expect(r['favoriteCount'],1);
    expect(queryMetadataDiscovery(snapshot,mood:'sad')['total'],0);
  });
  test('calendar and anniversary match effective local dates',(){
    expect(queryMetadataDiscovery(snapshot,fromMs:DateTime(2024,12,1).millisecondsSinceEpoch,
      beforeMs:DateTime(2024,12,2).millisecondsSinceEpoch)['total'],2);
    expect(queryMetadataDiscovery(snapshot,anniversaryMonth:12,anniversaryDay:1,beforeYear:2026)['total'],2);
    expect(queryMetadataDiscovery(snapshot,anniversaryMonth:12,anniversaryDay:1,beforeYear:2024)['total'],0);
  });
  test('paging stable and no archived/private data in result',(){
    final first=queryMetadataDiscovery(snapshot,limit:1);
    final second=queryMetadataDiscovery(snapshot,limit:1,offset:1);
    expect(first['total'],2);expect(first['rows'][0]['id'],'one');expect(second['rows'][0]['id'],'two');
    expect(first['journals'],[{'id':'j','name':'Personal'}]);
    expect(()=>queryMetadataDiscovery(snapshot,limit:51),throwsArgumentError);
  });
}
