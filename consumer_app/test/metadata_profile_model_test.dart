import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/library/metadata_library_model.dart';
import 'package:navin_journal_consumer/settings/metadata_profile_model.dart';

void main(){
  MetadataProfileModel sample({String name='తెలుగు',String? id='a'}){
    final day=DateTime(2026,12,1,8).millisecondsSinceEpoch;
    return MetadataProfileModel(MetadataLibraryModel({
      'journals':[
        {'id':'a','name':'Personal','archived':false,'deletedAtMs':null},
        {'id':'b','name':'Archived','archived':true,'deletedAtMs':null},
        {'id':'t','name':'Trash','archived':false,'deletedAtMs':1},
      ],
      'journalPresentation':[
        {'journalId':'a','order':0,'cover':'sage'},
        {'journalId':'b','order':1,'cover':'clay'},
        {'journalId':'t','order':2,'cover':'linen'},
      ],
      'entries':[
        {'id':'x','journalId':'a','version':2,'createdAtMs':day,'deletedAtMs':null},
        {'id':'y','journalId':'b','version':1,'createdAtMs':day,'deletedAtMs':null},
        {'id':'z','journalId':'t','version':1,'createdAtMs':day,'deletedAtMs':null},
        {'id':'w','journalId':'a','version':1,'createdAtMs':day,'deletedAtMs':2},
      ],
      'annotations':[{'entryId':'x','version':1,'favorite':false},{'entryId':'x','version':2,'favorite':true},
        {'entryId':'z','version':1,'favorite':true}],
      'profile':{'displayName':name,'defaultJournalId':id},
    }));
  }
  test('statistics include archived and exclude trashed journal and page records',(){
    final m=sample();
    expect(m.journalCount,2);expect(m.entryCount,2);expect(m.dayCount,1);expect(m.favoriteCount,1);
  });
  test('default options only contain writable journals',(){
    expect(sample().defaultName,'Personal');
    expect(sample().writable.map((j)=>j['id']).toList(),['a']);
    expect(sample(id:'b').defaultName,isNull);
    expect(sample(id:null).defaultName,isNull);
  });
  test('optional name and Unicode display initial',(){
    expect(sample(name:'').initial,isNull);
    expect(sample(name:'').displayTitle,'Your journal journey');
    expect(sample(name:'🌿').initial,'🌿');
    expect(MetadataProfileModel.validateName(''),isNull);
    expect(MetadataProfileModel.validateName('తెలుగు'),isNull);
    expect(MetadataProfileModel.validateName('a\nb'),isNotNull);
    expect(MetadataProfileModel.validateName(List.filled(81,'a').join()),isNotNull);
  });
}
