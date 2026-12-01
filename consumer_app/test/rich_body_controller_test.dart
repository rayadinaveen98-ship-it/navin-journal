import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/writing/rich_body_controller.dart';

void main(){
  test('bold selection stores scalar offsets across emoji and Telugu',(){
    final c=RichBodyController('🌿 తెలుగు text',[]);
    try{
      c.selection=const TextSelection(baseOffset:0,extentOffset:2);
      expect(c.toggle('bold'),isTrue);
      expect(c.spans,[{'start':0,'end':1,'marks':['bold']}]);
      expect(c.toggle('bold'),isTrue);
      expect(c.spans,isEmpty);
    }finally{c.dispose();}
  });
  test('insertion before existing text shifts its formatting',(){
    final c=RichBodyController('hello',[{'start':0,'end':5,'marks':['italic']}]);
    try{
      c.text='🌿 hello';c.reconcile();
      expect(c.spans,[{'start':2,'end':7,'marks':['italic']}]);
      c.text='🌿 hllo';c.reconcile();
      expect(c.spans,[{'start':2,'end':6,'marks':['italic']}]);
    }finally{c.dispose();}
  });
  test('partial surrogate or composing text cannot be formatted',(){
    final c=RichBodyController('🌿 text',[]);
    try{
      c.selection=const TextSelection(baseOffset:0,extentOffset:1);
      expect(c.toggle('bold'),isFalse);
      c.value=const TextEditingValue(text:'🌿 text',selection:TextSelection(baseOffset:3,extentOffset:7),
        composing:TextRange(start:3,end:7));
      expect(c.toggle('italic'),isFalse);
    }finally{c.dispose();}
  });
  test('paragraph formatting and full snapshot undo',(){
    final c=RichBodyController('One\nTwo',[]);
    try{
      c.selection=const TextSelection(baseOffset:1,extentOffset:2);
      expect(c.toggle('heading'),isTrue);
      expect(c.spans,[{'start':0,'end':3,'marks':['heading']}]);
      c.restore('One\nTwo',[],const TextSelection.collapsed(offset:3));
      expect(c.spans,isEmpty);
    }finally{c.dispose();}
  });
}
