import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:doctor_management_app/features/inventory/domain/inventory_models.dart';
import 'package:doctor_management_app/features/inventory/presentation/widgets/inventory_header.dart';
import 'package:doctor_management_app/features/inventory/presentation/widgets/inventory_toolbar.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_view_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

void main() {
  testWidgets('Phone inventory header has a round Add item button beside the title', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    bool added = false;
    bool scanned = false;

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          inventoryControllerProvider.overrideWith(
            () => InventoryController(),
          ),
        ],
        child: MaterialApp(
          theme: CruTheme.day(),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InventoryHeader(
                    view: null,
                    onNewOrder: () {},
                    onAddItem: () => added = true,
                    onScan: () => scanned = true,
                  ),
                  const SizedBox(height: 20),
                  InventoryToolbar(
                    tab: InventoryTab.items,
                    searchFocus: FocusNode(),
                    viewMode: InventoryViewMode.list,
                    sort: InventorySort.name,
                    hasUsage: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // One round button, on the title's line, above the screen switch.
    final addItemFinder = find.bySemanticsLabel('Add item');
    expect(addItemFinder, findsOneWidget);
    final add = tester.getRect(addItemFinder);
    expect(add.width, add.height);
    final title = tester.getRect(find.text('Inventory'));
    expect(add.left, greaterThan(title.right));
    expect(add.top, lessThan(title.bottom));
    final segmentedFinder = find.byType(CruSegmentedControl<InventoryTab>);
    expect(add.bottom, lessThan(tester.getTopLeft(segmentedFinder).dy));

    // Verify tap triggers onAddItem
    await tester.tap(addItemFinder);
    expect(added, isTrue);

    // Verify Scan button is also accessible
    final scanFinder = find.bySemanticsLabel('Scan item or bill');
    expect(scanFinder, findsOneWidget);
    await tester.tap(scanFinder);
    expect(scanned, isTrue);
  });
}

