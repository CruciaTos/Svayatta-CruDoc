import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/core/ui/phone_page_header.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

void main() {
  for (final subtitle in [
    null,
    '5 files',
    'A long line under the title that needs a second line on a phone',
  ]) {
    testWidgets('Back, title and add share one line ($subtitle)', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: CruTheme.day(),
            home: MobileHostPage(
              backLabel: 'More',
              backBesideTitle: true,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Column(
                  children: [
                    PhonePageHeader(
                      title: 'Files',
                      subtitle: subtitle,
                      actions: [
                        (
                          icon: CruIcons.plus,
                          label: 'Add files',
                          onTap: () {},
                          primary: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final back = t.getRect(find.bySemanticsLabel('Back to More'));
      final title = t.getRect(find.text('Files'));
      final add = t.getRect(find.bySemanticsLabel('Add files'));
      debugDefaultTargetPlatformOverride = null;

      expect(title.left, greaterThan(back.right));
      expect(add.left, greaterThan(title.right));
      expect(add.center.dy, back.center.dy);
      expect(title.top, lessThan(back.center.dy));
      expect(title.bottom, greaterThan(back.top));
    });
  }
}
