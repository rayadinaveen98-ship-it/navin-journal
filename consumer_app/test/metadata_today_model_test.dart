import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/application/metadata_today_model.dart';
import 'package:navin_journal_consumer/library/metadata_library_model.dart';

void main(){
  final today=DateTime(2026,12,1,9),stamp=today.millisecondsSinceEpoch;
  MetadataTodayModel model({String? preferred='a'})=>MetadataTodayModel(MetadataLibraryModel({
    'journals':[
      {'id':'a','name':'Personal','archived':false,'deletedAtMs':null},
      {'id':'b','name':'Archived','archived':true,'deletedAtMs':null},
      {'id':'t','name':'Trash','archived':false,'deletedAtMs':1},
    ],
    'journalPresentation':[
      {'journalId':'a','order':0,'cover':'sage'},{'journalId':'b','order':1,'cover':'clay'},
      {'journalId':'t','order':2,'cover':'linen'},
    ],
    'entries':[
      {'id':'x','journalId':'a','title':'Page','createdAtMs':stamp,'updatedAtMs':stamp,'version':1,'deletedAtMs':null},
      {'id':'y','journalId':'a','title':'Earlier','createdAtMs':stamp-86400000,'updatedAtMs':stamp+1,'version':1,'deletedAtMs':null},
      {'id':'hidden','journalId':'b','title':'Hidden','createdAtMs':stamp,'updatedAtMs':stamp,'version':1,'deletedAtMs':null},
      {'id':'trash','journalId':'t','title':'Trash','createdAtMs':stamp,'updatedAtMs':stamp,'version':1,'deletedAtMs':null},
    ],
    'annotations':[],'profile':{'displayName':'Fictional','defaultJournalId':preferred},
  }));
  test('preferred writable journal only; no invented fallback',(){
    expect(model().preferred!['id'],'a');
    expect(model(preferred:null).preferred,isNull);
    expect(model(preferred:'b').preferred,isNull);
    expect(model().displayName,'Fictional');
  });
  test('recent and today exclude archived and trashed journals',(){
    expect(model().recent.map((e)=>e['id']).toList(),['y','x']);
    expect(model().writtenOn(today),1);
    expect(MetadataTodayModel.greeting(today),'Good morning');
  });
}
