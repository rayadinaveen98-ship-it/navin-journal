import 'package:flutter/material.dart';
import 'journal_theme.dart';

/// Shared editorial header. Real labels and headings remain accessible.
class EditorialHeading extends StatelessWidget {
  const EditorialHeading({super.key, required this.kicker, required this.title,
    this.description});
  final String kicker, title;
  final String? description;
  @override Widget build(BuildContext context) {
    final p=JournalPalette.of(context);
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[
        ExcludeSemantics(child:CustomPaint(size:const Size(9,18),
          painter:_RibbonPainter(p.clay))),
        const SizedBox(width:9),
        Expanded(child:Text(kicker,style:Theme.of(context).textTheme.labelMedium
          ?.copyWith(color:p.secondary,fontWeight:FontWeight.w600))),
      ]),
      const SizedBox(height:12),
      Semantics(header:true,child:Text(title,style:Theme.of(context).textTheme.headlineLarge)),
      if(description!=null)...[
        const SizedBox(height:12),
        Text(description!,style:JournalTheme.reading(context)),
      ],
    ]);
  }
}

class _RibbonPainter extends CustomPainter {
  const _RibbonPainter(this.color);
  final Color color;
  @override void paint(Canvas canvas,Size s) {
    canvas.drawPath(Path()..moveTo(0,0)..lineTo(s.width,0)
      ..lineTo(s.width,s.height)..lineTo(s.width/2,s.height-4)
      ..lineTo(0,s.height)..close(),Paint()..color=color);
  }
  @override bool shouldRepaint(covariant _RibbonPainter old)=>old.color!=color;
}

/// A quiet half-title / bound-page surface; no grain behind text.
class BoundPaper extends StatelessWidget {
  const BoundPaper({super.key,required this.child});
  final Widget child;
  @override Widget build(BuildContext context) {
    final p=JournalPalette.of(context);
    return DecoratedBox(decoration:BoxDecoration(
      color:p.paper,borderRadius:BorderRadius.circular(12),
      border:Border.all(color:p.stroke),
      boxShadow:[BoxShadow(color:p.ink.withValues(alpha:.06),
        offset:const Offset(0,3),blurRadius:8)]),
      child:Padding(padding:const EdgeInsets.fromLTRB(18,20,18,22),
        child:child));
  }
}

/// Three purpose-built editorial illustrations, not personal data or remote
/// artwork. All information is conveyed by the adjacent real text.
class JournalTourArt extends StatelessWidget {
  const JournalTourArt({super.key,required this.chapter});
  final int chapter;
  @override Widget build(BuildContext context) {
    final p=JournalPalette.of(context);
    return ExcludeSemantics(child:ClipRRect(borderRadius:BorderRadius.circular(12),
      child:ColoredBox(color:p.subtle,child:SizedBox(height:172,width:double.infinity,
        child:Center(child:RepaintBoundary(child:CustomPaint(
          size:const Size(240,156),painter:_TourPainter(p,chapter))))))));
  }
}
class _TourPainter extends CustomPainter {
  const _TourPainter(this.p,this.chapter);
  final JournalPalette p;
  final int chapter;
  @override void paint(Canvas canvas,Size s){
    canvas.save();
    canvas.scale(s.width/240,s.height/156);
    Paint fill(Color c)=>Paint()..color=c;
    Paint line(Color c,double w)=>Paint()..color=c..strokeWidth=w
      ..style=PaintingStyle.stroke..strokeCap=StrokeCap.round;
    void rect(double x,double y,double w,double h,Color c,double r){
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x,y,w,h),
        Radius.circular(r)),fill(c));
    }
    const cloth=Color(0xFF475A43),paper=Color(0xFFFFFCF7),
      edge=Color(0xFFD6CFBD),clay=Color(0xFFA45E42),slate=Color(0xFF46515C);
    canvas.drawOval(const Rect.fromLTWH(30,129,180,12),fill(p.ink.withValues(alpha:.09)));
    if(chapter==0){
      // Open writing desk, paper curvature and a pen.
      rect(31,29,171,102,cloth,5);
      final left=Path()..moveTo(36,30)..quadraticBezierTo(78,21,116,34)
        ..lineTo(116,125)..quadraticBezierTo(76,112,36,122)..close();
      final right=Path()..moveTo(119,34)..quadraticBezierTo(158,21,198,30)
        ..lineTo(198,122)..quadraticBezierTo(158,112,119,125)..close();
      canvas.drawPath(left,fill(paper));canvas.drawPath(right,fill(paper));
      canvas.drawLine(const Offset(117,34),const Offset(117,125),line(edge,2));
      for(var i=0;i<5;i++){
        final y=49.0+i*12;
        canvas.drawPath(Path()..moveTo(47,y)..quadraticBezierTo(74,y-4,105,y+2),line(edge,1));
        canvas.drawPath(Path()..moveTo(130,y+2)..quadraticBezierTo(158,y-4,187,y),line(edge,1));
      }
      canvas.drawLine(const Offset(165,100),const Offset(206,48),line(slate,5));
      canvas.drawLine(const Offset(165,100),const Offset(160,106),line(clay,2));
    }else if(chapter==1){
      // Three closed volumes with differing bindings, no simulated memories.
      for(final book in [(36.0,54.0,cloth),(91.0,39.0,clay),(146.0,48.0,slate)]){
        final x=book.$1,y=book.$2,c=book.$3;
        rect(x+3,y+5,49,130-y,paper,3);
        rect(x,y,49,129-y,c,4);
        canvas.drawLine(Offset(x+7,y+4),Offset(x+7,124),line(paper.withValues(alpha:.26),1));
        canvas.drawLine(Offset(x+15,y+23),Offset(x+37,y+23),line(paper.withValues(alpha:.65),1.5));
        canvas.drawLine(Offset(x+15,y+29),Offset(x+30,y+29),line(paper.withValues(alpha:.42),1));
      }
    }else{
      // Closed book and a lock motif: symbolic, not a certification claim.
      rect(70,24,101,111,edge,6);
      rect(65,19,103,111,cloth,6);
      canvas.drawLine(const Offset(76,23),const Offset(76,125),line(paper.withValues(alpha:.3),2));
      rect(142,18,12,36,clay,1);
      canvas.drawArc(const Rect.fromLTWH(105,52,24,30),3.14,3.14,false,line(paper,3));
      rect(99,66,36,29,paper,4);
      canvas.drawCircle(const Offset(117,77),3,fill(cloth));
      canvas.drawLine(const Offset(117,77),const Offset(117,84),line(cloth,2));
    }
    canvas.restore();
  }
  @override bool shouldRepaint(covariant _TourPainter old)=>old.p!=p||old.chapter!=chapter;
}
