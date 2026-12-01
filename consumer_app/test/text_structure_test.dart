import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navin_journal_consumer/writing/text_structure.dart';

void main() {
  test('prefix selected lines without touching surrounding Unicode', () {
    const text = 'తెలుగు 🌿\nfirst\nsecond\nlast';
    final start = text.indexOf('first');
    final end = text.indexOf('last');
    final value = TextEditingValue(text: text, selection: TextSelection(baseOffset: start, extentOffset: end));
    final changed = structureLines(value, TextStructure.numbered)!;
    expect(changed.text, 'తెలుగు 🌿\n1. first\n2. second\nlast');
    expect(structureLines(changed, TextStructure.numbered)!.text, text);
  });
  test('blank line bullet places caret after prefix', () {
    final changed = structureLines(const TextEditingValue(text: '', selection: TextSelection.collapsed(offset: 0)), TextStructure.bullet)!;
    expect(changed.text, '• ');
    expect(changed.selection.extentOffset, 2);
  });
  test('does not touch active IME or invalid selection', () {
    expect(structureLines(const TextEditingValue(text: 'తెలుగు', selection: TextSelection.collapsed(offset: 2), composing: TextRange(start: 0, end: 2)), TextStructure.quote), isNull);
    expect(structureLines(const TextEditingValue(text: 'text'), TextStructure.bullet), isNull);
  });
}
