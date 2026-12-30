import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/inventory/data/repo/inventory_repository.dart';
import 'package:doctor_management_app/features/inventory/presentation/desktop_add_edit_medicine_dialog.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
import 'package:doctor_management_app/features/voice/services/speech_engine.dart';
import 'package:doctor_management_app/features/voice/voice_controller.dart';

import '../../patients/patients_fixtures.dart';

class _Stock implements InventoryRepository {
  var saved = 0;
  @override
  dynamic noSuchMethod(Invocation i) {
    saved++;
    return super.noSuchMethod(i);
  }
}

/// The real Add item form, filled by voice while Gemini can't be reached.
void main() {
  testWidgets('fills while the doctor is still talking, and never saves', (
    t,
  ) async {
    t.view.physicalSize = const Size(1400, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    final stock = _Stock();
    late WidgetRef ref;
    late BuildContext context;
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          ...patientsOverrides(patients: fixturePatients, visits: const []),
          clinicAccessProvider.overrideWith(
            (_) => Stream.value(ClinicAccess.owner('d', clinical: true)),
          ),
          activeClinicProvider.overrideWith((_) => Stream.value(null)),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (c, r, _) {
              ref = r;
              context = c;
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    final voice = VoiceController(ref, () => context);
    addTearDown(voice.dispose);
    showDialog<void>(
      context: context,
      builder: (_) => DesktopAddEditMedicineDialog(repository: stock),
    ).ignore();
    await t.pumpAndSettle();
    expect(VoiceBus.openKind.value, 'item');

    bool shows(String text) => t
        .widgetList<EditableText>(find.byType(EditableText))
        .any((e) => e.controller.text == text);
    Future<void> hear(String text, {bool isFinal = false}) async {
      await voice.onTranscript(
        VoiceTranscript(text, isFinal: isFinal, source: 'accurate'),
      );
      await t.pump(const Duration(milliseconds: 20));
    }

    await hear('paracetamol 500 mg');
    await hear('paracetamol 500 mg 100 tablets price');
    expect(shows('Paracetamol 500mg'), isTrue);
    expect(shows('100'), isTrue);
    await hear(
      'paracetamol 500 mg, 100 tablets, price 2 rupees, batch b12 and confirm.',
      isFinal: true,
    );
    // At once: nothing here waited for Gemini.
    expect(shows('2'), isTrue);
    expect(shows('B12'), isTrue);

    await t.pump(const Duration(seconds: 5));
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(DesktopAddEditMedicineDialog), findsOneWidget);
    expect(shows('Paracetamol 500mg'), isTrue);
    expect(stock.saved, 0);
  });
}
