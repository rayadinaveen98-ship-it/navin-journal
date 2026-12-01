import 'package:flutter/material.dart';

/// Deliberate second step for irreversible logical record removal.
Future<bool> confirmPermanentDeletion(BuildContext context,{required String subject,required String detail}) async =>
  await showDialog<bool>(context:context,barrierDismissible:false,
    builder:(_)=>_DeleteDialog(subject:subject,detail:detail))==true;

class _DeleteDialog extends StatefulWidget{
  const _DeleteDialog({required this.subject,required this.detail});
  final String subject,detail;
  @override State<_DeleteDialog> createState()=>_DeleteDialogState();
}
class _DeleteDialogState extends State<_DeleteDialog>{
  bool _approved=false;
  @override Widget build(BuildContext context)=>AlertDialog(
    title:Text('Permanently delete '+widget.subject+'?'),
    content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,
      crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(widget.detail),
        const SizedBox(height:12),
        const Text('This removes records from the current journal and future backups. Existing exported archives remain unchanged. Physical storage erasure is not guaranteed.'),
        CheckboxListTile(contentPadding:EdgeInsets.zero,value:_approved,
          onChanged:(v)=>setState(()=>_approved=v==true),
          title:const Text('I understand this cannot be undone in the journal.')),
      ])),
    actions:[TextButton(onPressed:()=>Navigator.pop(context,false),child:const Text('Cancel')),
      FilledButton(style:FilledButton.styleFrom(backgroundColor:Theme.of(context).colorScheme.error,
        foregroundColor:Theme.of(context).colorScheme.onError),
        onPressed:_approved?()=>Navigator.pop(context,true):null,child:const Text('Delete permanently'))]);
}
