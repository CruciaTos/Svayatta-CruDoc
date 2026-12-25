import 'package:flutter/widgets.dart';

/// Lifts [child] clear of the keyboard. Only this padding rebuilds while the
/// keyboard slides, never the form inside it.
class KeyboardInset extends StatelessWidget {
  const KeyboardInset({super.key, required this.child, this.extra = 0});

  final Widget child;

  /// Space kept below [child] as well as the keyboard's height.
  final double extra;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(
      bottom: MediaQuery.viewInsetsOf(context).bottom + extra,
    ),
    child: child,
  );
}
