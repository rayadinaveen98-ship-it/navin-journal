import 'package:flutter/material.dart';
import 'journal_theme.dart';

const journalCoverColors={'sage':Color(0xFF475A43),'clay':Color(0xFFA45E42),
  'linen':Color(0xFFEFE8DE),'slate':Color(0xFF46515C)};

class JournalCoverTile extends StatelessWidget{
  const JournalCoverTile({super.key,required this.cover,required this.name});
  final String cover,name;
  @override Widget build(BuildContext context){
    final bg=journalCoverColors[cover]??journalCoverColors['sage']!;
    final ink=cover=='linen'?const Color(0xFF282923):const Color(0xFFFFFCF7);
    return ExcludeSemantics(child:Container(width:76,height:96,decoration:BoxDecoration(color:bg,
      borderRadius:BorderRadius.circular(8),border:Border.all(color:JournalPalette.of(context).stroke)),
      child:Row(children:[
        Container(width:7,decoration:BoxDecoration(color:ink.withValues(alpha:.12),
          borderRadius:const BorderRadius.horizontal(left:Radius.circular(7)))),
        Expanded(child:Padding(padding:const EdgeInsets.all(8),child:Column(
          crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.center,children:[
            Icon(Icons.bookmark_outline,color:ink,size:18),const SizedBox(height:5),
            // Decorative miniature only. Full journal name remains visible
            // in the adjacent text or choice label at system text scale.
            Flexible(child:Text(name,maxLines:2,overflow:TextOverflow.ellipsis,
              textScaler:TextScaler.noScaling,style:TextStyle(color:ink,fontFamily:'serif',fontSize:12))),
          ]))),
      ]))));
  }
}

class JournalCoverOption extends StatelessWidget{
  const JournalCoverOption({super.key,required this.cover,required this.selected,required this.onTap});
  final String cover;
  final bool selected;
  final VoidCallback onTap;
  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context),name=cover[0].toUpperCase()+cover.substring(1);
    return Semantics(button:true,selected:selected,label:name+' cover',onTap:onTap,
      child:ExcludeSemantics(child:Material(color:selected?p.subtle:p.paper,
        shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(12),
          side:BorderSide(color:selected?p.action:JournalTheme.controlOutline(Theme.of(context).brightness),width:selected?2:1)),
        child:InkWell(borderRadius:BorderRadius.circular(12),onTap:onTap,
          child:Padding(padding:const EdgeInsets.all(10),child:Column(mainAxisSize:MainAxisSize.min,children:[
            JournalCoverTile(cover:cover,name:'Journal'),
            const SizedBox(height:8),
            Text(name,textAlign:TextAlign.center),
            Icon(selected?Icons.check_circle_outline:Icons.circle_outlined,size:18,color:selected?p.action:p.secondary),
          ]))))));
  }
}
