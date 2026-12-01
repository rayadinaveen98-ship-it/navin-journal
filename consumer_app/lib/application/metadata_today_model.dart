import '../library/metadata_library_model.dart';

/// Projection of the current catalog. No sample cards or persisted UI cache.
class MetadataTodayModel {
  MetadataTodayModel(this.library);
  final MetadataLibraryModel library;
  String get displayName=>library.profile['displayName'] as String;
  List<Map<String,dynamic>> get writable=>library.shelf(trash:false)
    .where(MetadataLibraryModel.writable).toList();
  Map<String,dynamic>? get preferred {
    final id=library.profile['defaultJournalId'];
    for(final j in writable){if(j['id']==id)return j;}
    return null;
  }
  List<Map<String,dynamic>> get recent {
    final ids=writable.map((j)=>j['id']).toSet();
    final rows=library.entries.where((e)=>e['deletedAtMs']==null&&ids.contains(e['journalId'])).toList();
    rows.sort((a,b){
      final c=(b['updatedAtMs'] as int).compareTo(a['updatedAtMs'] as int);
      return c!=0?c:(a['id'] as String).compareTo(b['id'] as String);
    });
    return rows.take(8).toList();
  }
  int writtenOn(DateTime today){
    final ids=writable.map((j)=>j['id']).toSet();
    return library.entries.where((e){
      if(e['deletedAtMs']!=null||!ids.contains(e['journalId']))return false;
      final d=DateTime.fromMillisecondsSinceEpoch(e['createdAtMs'] as int);
      return d.year==today.year&&d.month==today.month&&d.day==today.day;
    }).length;
  }
  static String greeting(DateTime time)=>time.hour<12?'Good morning':time.hour<17?'Good afternoon':'Good evening';
}
