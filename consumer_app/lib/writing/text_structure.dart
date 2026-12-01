import 'package:flutter/services.dart';

enum TextStructure { bullet, numbered, quote }

/// Literal plain-text prefixes; never interprets old entries as markup.
TextEditingValue? structureLines(TextEditingValue value, TextStructure kind) {
  if (value.composing.isValid && !value.composing.isCollapsed) return null;
  final text = value.text;
  final selection = value.selection;
  if (!selection.isValid || selection.start < 0 || selection.end > text.length) return null;
  final start = selection.start == 0 ? 0 : text.lastIndexOf('\n', selection.start - 1) + 1;
  final last = !selection.isCollapsed && selection.end > 0 && text[selection.end - 1] == '\n'
    ? selection.end - 1 : selection.end;
  final newline = text.indexOf('\n', last);
  final end = newline < 0 ? text.length : newline;
  final lines = text.substring(start, end).split('\n');
  String prefix(int i) => switch(kind) {
    TextStructure.bullet => '• ',
    TextStructure.numbered => (i + 1).toString() + '. ',
    TextStructure.quote => '│ ',
  };
  final remove = List.generate(lines.length, (i) => lines[i].startsWith(prefix(i))).every((v) => v);
  final replacement = List.generate(lines.length, (i) => remove
    ? lines[i].substring(prefix(i).length) : prefix(i) + lines[i]).join('\n');
  final next = text.replaceRange(start, end, replacement);
  final delta = replacement.length - (end - start);
  final nextSelection = selection.isCollapsed
    ? TextSelection.collapsed(offset: (selection.extentOffset + delta).clamp(start, start + replacement.length).toInt())
    : TextSelection(baseOffset: start, extentOffset: start + replacement.length);
  return TextEditingValue(text: next, selection: nextSelection, composing: TextRange.empty);
}
