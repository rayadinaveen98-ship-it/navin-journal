import 'package:characters/characters.dart';
import '../library/metadata_library_model.dart';

/// Derived only from a confirmed encrypted catalog, not preference flags.
class MetadataProfileModel {
  MetadataProfileModel(this.library);
  final MetadataLibraryModel library;
  String get name=>library.profile['displayName'] as String;
  String? get defaultId=>library.profile['defaultJournalId'] as String?;
  List<Map<String,dynamic>> get writable=>library.shelf(trash:false)
    .where(MetadataLibraryModel.writable).toList();
  String get displayTitle=>name.isEmpty?'Your journal journey':name;
  String? get initial=>name.trim().isEmpty?null:name.trim().characters.first.toUpperCase();
  String? get defaultName {
    for(final j in writable){if(j['id']==defaultId)return j['name'] as String;}
    return null;
  }
  List<Map<String,dynamic>> get savedEntries {
    final ids=library.shelf(trash:false).map((j)=>j['id']).toSet();
    return library.entries.where((e)=>e['deletedAtMs']==null&&ids.contains(e['journalId'])).toList();
  }
  int get journalCount=>library.shelf(trash:false).length;
  int get entryCount=>savedEntries.length;
  int get dayCount=>savedEntries.map((e){
    final date=DateTime.fromMillisecondsSinceEpoch(e['createdAtMs'] as int);
    return (date.year,date.month,date.day);
  }).toSet().length;
  int get favoriteCount=>savedEntries.where((e)=>library.annotation(e)?['favorite']==true).length;

  static String? validateName(String value){
    final clean=value.trim();
    if(clean.runes.length>80||clean.runes.any((r)=>r<32||r==127)){
      return 'Use up to 80 characters without control characters.';
    }
    return null; // Empty means no display name, deliberately supported.
  }
}
