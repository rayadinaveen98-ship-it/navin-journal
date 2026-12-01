import 'package:characters/characters.dart';
import 'package:flutter/material.dart';

/// Unicode scalar offsets on disk; Flutter uses UTF-16 offsets. Format only
/// whole graphemes. Text replacement keeps unaffected spans and deliberately
/// does not infer styles for new/replaced text.
class RichBodyController extends TextEditingController {
  RichBodyController(String text,List<Map<String,dynamic>> spans)
    : _last=text,_spans=_copy(spans),super(text:text);
  String _last;
  List<Map<String,dynamic>> _spans;
  static List<Map<String,dynamic>> _copy(List<Map<String,dynamic>> source)=>[
    for(final s in source){'start':s['start'],'end':s['end'],'marks':List<String>.from(s['marks'] as List)},
  ];
  List<Map<String,dynamic>> get spans=>_copy(_spans);

  static Map<String,dynamic> _span(int start,int end,List<String> marks)=>
    {'start':start,'end':end,'marks':marks};
  static Set<int> _boundaries(String text){
    var n=0;
    return {0,for(final c in text.characters)(n+=c.runes.length)};
  }

  static List<Map<String,dynamic>> _normalize(List<Map<String,dynamic>> source){
    final out=<Map<String,dynamic>>[];
    for(final item in source){
      final s=item['start'] as int,e=item['end'] as int;
      final marks=List<String>.from(item['marks'] as List)..sort();
      if(s>=e||marks.isEmpty)continue;
      if(out.isNotEmpty&&out.last['end']==s&&
        (out.last['marks'] as List).join(',')==marks.join(',')){
        out.last['end']=e;
      }else{out.add(_span(s,e,marks));}
    }
    return out;
  }

  /// Call synchronously after each text change, before taking save snapshot.
  void reconcile(){
    if(text==_last)return;
    final a=_last.characters.toList(),b=text.characters.toList();
    var prefix=0,suffix=0;
    while(prefix<a.length&&prefix<b.length&&a[prefix]==b[prefix]){prefix++;}
    while(suffix<a.length-prefix&&suffix<b.length-prefix&&
      a[a.length-1-suffix]==b[b.length-1-suffix]){suffix++;}
    final left=a.take(prefix).join().runes.length;
    final oldEnd=a.take(a.length-suffix).join().runes.length;
    final newEnd=b.take(b.length-suffix).join().runes.length;
    final delta=newEnd-oldEnd;
    final next=<Map<String,dynamic>>[];
    for(final row in _spans){
      final s=row['start'] as int,e=row['end'] as int;
      final marks=List<String>.from(row['marks'] as List);
      if(s<left)next.add(_span(s,e<left?e:left,marks));
      if(e>oldEnd)next.add(_span((s>oldEnd?s:oldEnd)+delta,e+delta,marks));
    }
    _spans=_normalize(next);_last=text;
  }

  bool toggle(String mark){
    if(!{'bold','italic','heading','quote'}.contains(mark)||
      (value.composing.isValid&&!value.composing.isCollapsed)||
      !selection.isValid||selection.isCollapsed||selection.start<0||selection.end>text.length)return false;
    final utf16Boundaries=<int>{0};
    var offset=0;
    for(final c in text.characters){offset+=c.length;utf16Boundaries.add(offset);}
    if(!utf16Boundaries.contains(selection.start)||!utf16Boundaries.contains(selection.end))return false;
    var start=text.substring(0,selection.start).runes.length;
    var end=text.substring(0,selection.end).runes.length;
    final runes=text.runes.toList();
    if(mark=='heading'||mark=='quote'){
      while(start>0&&runes[start-1]!=10){start--;}
      while(end<runes.length&&runes[end]!=10){end++;}
    }
    final boundaries=_boundaries(text);
    if(!boundaries.contains(start)||!boundaries.contains(end))return false;
    final points=<int>{0,runes.length,start,end};
    for(final s in _spans){points.add(s['start'] as int);points.add(s['end'] as int);}
    final sorted=points.toList()..sort();
    List<String> at(int i){
      for(final row in _spans){
        if((row['start'] as int)<=i&&i<(row['end'] as int))return List<String>.from(row['marks'] as List);
      }
      return [];
    }
    final selected=sorted.where((i)=>i>=start&&i<end);
    final remove=selected.every((i)=>at(i).contains(mark));
    final out=<Map<String,dynamic>>[];
    for(var i=0;i<sorted.length-1;i++){
      final s=sorted[i],e=sorted[i+1],marks=at(s);
      if(s>=start&&e<=end){
        if(remove){marks.remove(mark);}
        else if(!marks.contains(mark)){marks.add(mark);}
      }
      out.add(_span(s,e,marks));
    }
    final merged=_normalize(out);
    if(merged.length>2048)return false;
    _spans=merged;
    notifyListeners();
    return true;
  }

  /// Restore an explicit complete undo snapshot, not only plain text.
  void restore(String body,List<Map<String,dynamic>> spans,TextSelection selected){
    _last=body;_spans=_copy(spans);
    value=TextEditingValue(text:body,selection:selected);
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({required BuildContext context,TextStyle? style,required bool withComposing}){
    // Native IME rendering takes precedence while composing.
    if(withComposing&&value.composing.isValid&&!value.composing.isCollapsed){
      return super.buildTextSpan(context:context,style:style,withComposing:withComposing);
    }
    final runes=text.runes.toList();
    final children=<TextSpan>[];
    var cursor=0;
    for(final row in _spans){
      final s=row['start'] as int,e=row['end'] as int;
      if(s<cursor||e>runes.length||e<=s)continue;
      if(s>cursor)children.add(TextSpan(text:String.fromCharCodes(runes.sublist(cursor,s))));
      final marks=row['marks'] as List;
      children.add(TextSpan(text:String.fromCharCodes(runes.sublist(s,e)),style:TextStyle(
        fontWeight:marks.contains('bold')||marks.contains('heading')?FontWeight.w700:null,
        fontStyle:marks.contains('italic')||marks.contains('quote')?FontStyle.italic:null,
        fontSize:marks.contains('heading')?(style?.fontSize??18)*1.3:null,
        color:marks.contains('quote')?Theme.of(context).colorScheme.onSurfaceVariant:null,
      )));
      cursor=e;
    }
    if(cursor<runes.length)children.add(TextSpan(text:String.fromCharCodes(runes.sublist(cursor))));
    return TextSpan(style:style,children:children);
  }
}
