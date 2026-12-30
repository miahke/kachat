// SPDX-License-Identifier: AGPL-3.0-only
import 'package:flutter/services.dart';

/// Inserts at the current caret, preserving existing text including selections.
/// Selection end is used rather than replacing selected draft material.
TextEditingValue insertDictationDraft(TextEditingValue current, String speech) {
  final text = speech.trim();
  if (text.isEmpty) return current;
  final original = current.text;
  final at = current.selection.isValid
      ? current.selection.end.clamp(0, original.length).toInt()
      : original.length;
  final before = original.substring(0, at);
  final after = original.substring(at);
  final leading = before.isNotEmpty && !RegExp(r'\s$').hasMatch(before)
      ? ' '
      : '';
  final trailing = after.isNotEmpty && !RegExp(r'^\s').hasMatch(after)
      ? ' '
      : '';
  final inserted = '$leading$text$trailing';
  return TextEditingValue(
    text: '$before$inserted$after',
    selection: TextSelection.collapsed(offset: at + inserted.length),
  );
}
