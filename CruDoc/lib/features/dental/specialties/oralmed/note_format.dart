import 'package:flutter/material.dart';

/// Bold, italic and underline for the patient note, without markers in the
/// text: each character carries flags, saved as runs of [start, end, flags].
class NoteController extends TextEditingController {
  NoteController({super.text, Object? runs}) {
    _flags = List<int>.filled(text.length, 0, growable: true);
    if (runs is! List) return;
    for (final r in runs) {
      if (r is! List || r.length != 3 || r.any((v) => v is! int)) continue;
      final end = (r[1] as int).clamp(0, _flags.length);
      for (var i = (r[0] as int).clamp(0, end); i < end; i++) {
        _flags[i] = r[2] as int;
      }
    }
  }

  static const bold = 1, italic = 2, underline = 4;

  late final List<int> _flags;

  /// Style for the next typed characters; null follows the one before.
  int? _typing;

  @override
  set value(TextEditingValue next) {
    final old = value;
    if (next.text != old.text) {
      final a = old.text, b = next.text;
      final shortest = a.length < b.length ? a.length : b.length;
      // The cursor sits after the edit, which settles repeated letters.
      final after = next.selection.isValid ? b.length - next.selection.end : 0;
      var tail = 0;
      while (tail < after &&
          tail < shortest &&
          a[a.length - 1 - tail] == b[b.length - 1 - tail]) {
        tail++;
      }
      var head = 0;
      while (head < shortest - tail && a[head] == b[head]) {
        head++;
      }
      final style = _typing ?? (head > 0 ? _flags[head - 1] : 0);
      _flags.replaceRange(
        head,
        a.length - tail,
        List<int>.filled(b.length - tail - head, style),
      );
    } else if (next.selection != old.selection) {
      _typing = null;
    }
    super.value = next;
  }

  /// Whether the selection (or what is typed next) has [flag].
  bool has(int flag) {
    final s = selection;
    if (s.isValid && !s.isCollapsed) {
      return _flags.sublist(s.start, s.end).every((f) => f & flag != 0);
    }
    final at = s.isValid ? s.start : _flags.length;
    return (_typing ?? (at > 0 ? _flags[at - 1] : 0)) & flag != 0;
  }

  void toggle(int flag) {
    final s = selection;
    final on = !has(flag);
    int apply(int f) => on ? f | flag : f & ~flag;
    if (s.isValid && !s.isCollapsed) {
      for (var i = s.start; i < s.end; i++) {
        _flags[i] = apply(_flags[i]);
      }
    } else {
      final at = s.isValid ? s.start : _flags.length;
      _typing = apply(_typing ?? (at > 0 ? _flags[at - 1] : 0));
    }
    notifyListeners();
  }

  /// The styled runs within the first [length] characters.
  List<List<int>> runs([int? length]) {
    final end = length ?? _flags.length;
    final out = <List<int>>[];
    var i = 0;
    while (i < end) {
      var j = i + 1;
      while (j < end && _flags[j] == _flags[i]) {
        j++;
      }
      if (_flags[i] != 0) out.add([i, j, _flags[i]]);
      i = j;
    }
    return out;
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <TextSpan>[];
    var i = 0;
    while (i < _flags.length) {
      var j = i + 1;
      while (j < _flags.length && _flags[j] == _flags[i]) {
        j++;
      }
      final f = _flags[i];
      spans.add(
        TextSpan(
          text: text.substring(i, j),
          style: TextStyle(
            fontWeight: f & bold != 0 ? FontWeight.w700 : null,
            fontStyle: f & italic != 0 ? FontStyle.italic : null,
            decoration: f & underline != 0 ? TextDecoration.underline : null,
          ),
        ),
      );
      i = j;
    }
    return TextSpan(style: style, children: spans);
  }
}
