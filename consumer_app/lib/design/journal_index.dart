import 'package:flutter/material.dart';
import 'journal_theme.dart';
import 'journal_editorial.dart';
import 'journal_components.dart';

/// Shared date-led page index. Receives only actual projected entry data.
/// The caller owns read, mutation and availability decisions.
class JournalIndexRow extends StatelessWidget {
  const JournalIndexRow({super.key,required this.title,required this.date,
    this.journalName,this.favorite=false,this.onOpen,this.trailing,this.showDate=true,this.metadata});
  final String title;
  final DateTime date;
  final String? journalName,metadata;
  final bool favorite,showDate;
  final VoidCallback? onOpen;
  final Widget? trailing;

  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context),theme=Theme.of(context);
    final stamp=MaterialLocalizations.of(context).formatMediumDate(date);
    return Material(color:p.paper,borderRadius:BorderRadius.circular(12),
      child:InkWell(borderRadius:BorderRadius.circular(12),onTap:onOpen,
        child:Padding(padding:const EdgeInsets.fromLTRB(16,14,8,14),
          child:Row(crossAxisAlignment:CrossAxisAlignment.center,children:[
            Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              if(showDate||favorite)Row(children:[
                if(favorite)...[
                  Icon(Icons.bookmark,color:p.clay,size:18,semanticLabel:'Favorite'),
                  const SizedBox(width:6),
                ],
                if(showDate)Expanded(child:Text(stamp,style:theme.textTheme.labelMedium?.copyWith(color:p.secondary))),
              ]),
              if(showDate||favorite)const SizedBox(height:6),
              Text(title,style:theme.textTheme.titleLarge?.copyWith(fontFamily:'serif')),
              if(journalName!=null)...[
                const SizedBox(height:4),
                Text(journalName!,style:theme.textTheme.bodyMedium?.copyWith(color:p.secondary)),
              ],
              if(metadata!=null&&metadata!.isNotEmpty)...[
                const SizedBox(height:4),Text(metadata!,maxLines:3,overflow:TextOverflow.ellipsis,
                  style:theme.textTheme.bodySmall?.copyWith(color:p.secondary)),
              ],
            ])),
            if(trailing!=null)trailing!
            else if(onOpen!=null)Icon(Icons.chevron_right,color:p.secondary),
          ]))));
  }
}

/// One dominant invitation to write. Counts are informational, never a
/// streak, target, score or fabricated prompt. No extra storage call.
class WritingDeskPage extends StatelessWidget {
  const WritingDeskPage({super.key,required this.journalName,
    required this.writtenToday,required this.onWrite});
  final String? journalName;
  final int writtenToday;
  final VoidCallback? onWrite;
  @override Widget build(BuildContext context){
    final p=JournalPalette.of(context),theme=Theme.of(context);
    return BoundPaper(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      const JournalTourArt(chapter:0),
      const SizedBox(height:18),
      Semantics(header:true,child:Text('Begin a page',style:theme.textTheme.headlineMedium)),
      const SizedBox(height:8),
      Text(journalName==null?'Choose a journal for your next thought.':'Writing in '+journalName!,
        style:theme.textTheme.bodyMedium?.copyWith(color:p.secondary)),
      const SizedBox(height:18),
      JournalAction(label:'Write an entry',onPressed:onWrite),
      const SizedBox(height:14),
      Divider(color:p.stroke),
      Text(writtenToday==0?'A new page awaits.':writtenToday==1?'1 page written today.':
        writtenToday.toString()+' pages written today.',
        style:theme.textTheme.bodyMedium?.copyWith(color:p.secondary)),
    ]));
  }
}
