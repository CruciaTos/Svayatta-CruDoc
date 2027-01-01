import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The 3D pages' top bar, `--topbar-h` in cbct_viewer/src/styles/tokens.css.
const _webBarHeight = 44.0;

const _room = CruSize.control + CruSpace.s16;

/// Keeps the right end of the 3D page's top bar clear for [WebBarButton].
void reserveWebBarRoom(
  BuildContext context,
  InAppWebViewController controller,
) {
  if (!MoveToScreenButton.shownIn(context)) return;
  controller.evaluateJavascript(
    source:
        '''
const room = document.createElement('style');
room.textContent =
    '.bar, .topbar { border-right: ${_room.round()}px solid transparent; }';
document.head.append(room);
''',
  );
}

/// A button over the right end of the 3D page's top bar, which is drawn by
/// the web page and always dark.
class WebBarButton extends StatelessWidget {
  const WebBarButton({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    right: CruSpace.s8,
    height: _webBarHeight,
    child: Center(
      child: Theme(data: CruTheme.evening(), child: child),
    ),
  );
}
