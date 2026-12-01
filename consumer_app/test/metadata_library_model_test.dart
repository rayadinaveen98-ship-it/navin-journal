import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/library/metadata_library_model.dart';

void main(){
  MetadataLibraryModel model()=>MetadataLibraryModel({
    'journals':[
      {'id':'a','archived':false,'deletedAtMs':null},
      {'id':'b','archived':true,'deletedAtMs':null},
      {'id':'t','archived':false,'deletedAtMs':1},
    ],
    'journalPresentation':[
      {'journalId':'b','order':2,'cover':'clay'},
      {'journalId':'t','order':1,'cover':'linen'},
      {'journalId':'a','order':0,'cover':'sage'},
    ],
    'entries':[
      {'id':'x','journalId':'a','version':2,'title':'','deletedAtMs':null,'updatedAtMs':1},
      {'id':'y','journalId':'a','version':1,'title':'Other','deletedAtMs':3,'updatedAtMs':3},
    ],
    'annotations':[{'entryId':'x','version':1,'favorite':true},{'entryId':'x','version':2,'favorite':false}],
    'profile':{'displayName':'Fictional','defaultJournalId':'a'},
  });
  test('visible ordering keeps hidden trash positions',(){
    final m=model();
    expect(m.order,['a','t','b']);
    expect(m.moveVisible('a',1),['b','t','a']);
    expect(m.moveVisible('b',1),isNull);
    expect(m.shelf(trash:true).single['id'],'t');
    expect(m.order,['a','t','b']);
  });
  test('entries separate Trash and use exact current annotation',(){
    final m=model(),e=m.pages('a',trash:false).single;
    expect(e['id'],'x');expect(m.annotation(e)!['favorite'],isFalse);
    expect(m.pages('a',trash:true).single['id'],'y');
    expect(MetadataLibraryModel.title(e),'Untitled page');
    expect(MetadataLibraryModel.writable(m.journal('b')),isFalse);
  });
}
