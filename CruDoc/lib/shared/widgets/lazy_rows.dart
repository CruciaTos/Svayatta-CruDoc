import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';

/// A [Column] of [count] rows for a long list inside a card or a page that
/// scrolls. Only the first rows are there when the screen opens; the rest
/// join a few at a time, just before they are scrolled to. Looks and
/// measures like the whole column down to where the reader has got.
class LazyRows extends StatefulWidget {
  const LazyRows({
    super.key,
    required this.count,
    required this.builder,
    this.first = 14,
    this.step = 12,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
  });

  final int count;
  final IndexedWidgetBuilder builder;

  /// How many are built at once with the screen: enough to fill a phone.
  final int first;

  /// How many join in one frame after that.
  final int step;

  final CrossAxisAlignment crossAxisAlignment;

  @override
  State<LazyRows> createState() => _LazyRowsState();
}

class _LazyRowsState extends State<LazyRows> {
  late int _shown = widget.first;

  /// The rows as last built, so rows that join do not rebuild the others.
  final _rows = <Widget>[];
  ScrollPosition? _scroll;
  bool _asked = false;

  /// The screen has slid in: until then only the first rows.
  bool _arrived = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rows.clear();
    if (!_arrived) {
      unawaited(
        screenArrived(context).then((_) {
          _arrived = true;
          _ask();
        }),
      );
    }
    final scroll = Scrollable.maybeOf(context)?.position;
    if (scroll != _scroll) {
      _scroll?.removeListener(_ask);
      _scroll = scroll?..addListener(_ask);
    }
  }

  @override
  void didUpdateWidget(LazyRows old) {
    super.didUpdateWidget(old);
    _rows.clear();
  }

  @override
  void dispose() {
    _scroll?.removeListener(_ask);
    super.dispose();
  }

  /// Looks, once this frame is laid out, whether more rows are due.
  void _ask() {
    if (_asked || !_arrived || !mounted || _shown >= widget.count) return;
    _asked = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _asked = false;
        if (mounted && _shown < widget.count && _due) {
          setState(() => _shown = math.min(_shown + widget.step, widget.count));
        }
      })
      ..ensureVisualUpdate();
  }

  /// The last row is less than a screen below the edge.
  bool get _due {
    if (_scroll == null) return true;
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize || !box.attached) return false;
    final screen = MediaQuery.sizeOf(context).height;
    return box.localToGlobal(Offset(0, box.size.height)).dy < screen * 2;
  }

  @override
  Widget build(BuildContext context) {
    final n = math.min(_shown, widget.count);
    if (_rows.length > n) _rows.length = n;
    while (_rows.length < n) {
      _rows.add(widget.builder(context, _rows.length));
    }
    _ask();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: widget.crossAxisAlignment,
      children: List.of(_rows),
    );
  }
}
