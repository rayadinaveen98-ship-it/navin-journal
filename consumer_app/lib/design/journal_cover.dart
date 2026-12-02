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
    return ExcludeSemantics(child:SizedBox(width:76,height:96,
      child:CustomPaint(painter:_ClothBindingPainter(bg,ink),
        child:Padding(padding:const EdgeInsets.fromLTRB(14,14,10,16),
          child:Column(mainAxisAlignment:MainAxisAlignment.center,
            children:[
              Container(width:20,height:1,color:ink.withValues(alpha:.55)),
              const SizedBox(height:7),
              Flexible(child:Text(name,maxLines:2,overflow:TextOverflow.ellipsis,
                textAlign:TextAlign.center,textScaler:TextScaler.noScaling,
                style:TextStyle(color:ink,fontFamily:'serif',fontSize:12,height:1.15))),
              const SizedBox(height:7),
              Container(width:14,height:1,color:ink.withValues(alpha:.45)),
            ])))));
  }
}

class JournalCoverOption extends StatelessWidget{
  const JournalCoverOption({super.key,required this.cover,required this.selected,required this.onTap,this.previewName='Journal'});
  final String cover,previewName;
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
            JournalCoverTile(cover:cover,name:previewName),
            const SizedBox(height:8),
            Text(name,textAlign:TextAlign.center),
            Icon(selected?Icons.check_circle_outline:Icons.circle_outlined,size:18,color:selected?p.action:p.secondary),
          ]))))));
  }
}


/// Deterministic cloth, spine, paper block and clay ribbon, drawn behind a
/// decorative miniature title. Same geometry for every approved cover color.
class _ClothBindingPainter extends CustomPainter {
  const _ClothBindingPainter(this.cloth,this.ink);
  final Color cloth,ink;
  @override void paint(Canvas canvas,Size s){
    canvas.save();canvas.scale(s.width/76,s.height/96);
    Paint fill(Color c)=>Paint()..color=c;
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(3,4,71,90),
      const Radius.circular(5)),fill(const Color(0xFFD6CFBD)));
    final cover=RRect.fromRectAndRadius(const Rect.fromLTWH(0,0,71,91),
      const Radius.circular(5));
    canvas.drawRRect(cover,fill(cloth));
    canvas.save();canvas.clipRRect(cover);
    final weave=Paint()..color=ink.withValues(alpha:.045)..strokeWidth=.5;
    for(var x=0.0;x<71;x+=3){canvas.drawLine(Offset(x,0),Offset(x,91),weave);}
    for(var y=0.0;y<91;y+=3){canvas.drawLine(Offset(0,y),Offset(71,y),weave);}
    canvas.drawRect(const Rect.fromLTWH(0,0,8,91),fill(ink.withValues(alpha:.1)));
    canvas.drawLine(const Offset(9,3),const Offset(9,88),
      Paint()..color=ink.withValues(alpha:.24)..strokeWidth=1);
    canvas.restore();
    canvas.drawPath(Path()..moveTo(54,1)..lineTo(61,1)..lineTo(61,23)
      ..lineTo(57.5,20)..lineTo(54,23)..close(),fill(const Color(0xFFA45E42)));
    canvas.restore();
  }
  @override bool shouldRepaint(covariant _ClothBindingPainter old)=>old.cloth!=cloth||old.ink!=ink;
}
