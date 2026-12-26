import 'package:flutter/material.dart' hide Dialog, showDialog;

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/domain/drug_groups.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_engine_factory.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/team/presentation/team_widgets.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Reads a prescription or strip on this device and answers with the
/// medicines the dentist ticked; null when they backed out. The picture is
/// not kept and goes nowhere. [say] shows why nothing came of it.
Future<List<String>?> scanMedicines(
  BuildContext context, {
  required void Function(String message) say,
}) async {
  final engine = createOcrEngine();
  if (engine == null) {
    say('This device cannot read pages. Type the medicines.');
    return null;
  }
  try {
    final pages = await ScanCapture.capture(context);
    if (pages.isEmpty) return null;
    final text = StringBuffer();
    for (final p in pages) {
      text.writeln((await engine.read(p.jpeg)).text);
    }
    final found = medicinesInScan('$text');
    if (found.isEmpty) {
      say('No medicine it knows was found on the page. Type them.');
      return null;
    }
    if (!context.mounted) return null;
    return await showDialog<List<String>>(
      context: context,
      builder: (_) => ScannedMedicinesDialog(found: found),
    );
  } on ScanCaptureException catch (e) {
    say(e.message);
  } on OcrUnavailableException catch (e) {
    say(e.message);
  } catch (_) {
    say('Could not read the page. Try again with more light.');
  } finally {
    await engine.close();
  }
  return null;
}

/// Each name read from the paper, for the dentist to tick. Nothing is ticked
/// for a guess.
class ScannedMedicinesDialog extends StatefulWidget {
  const ScannedMedicinesDialog({super.key, required this.found});

  final List<MedicineFound> found;

  @override
  State<ScannedMedicinesDialog> createState() => _ScannedMedicinesDialogState();
}

class _ScannedMedicinesDialogState extends State<ScannedMedicinesDialog> {
  late final _ticked = {
    for (final f in widget.found)
      if (!f.guessed) f,
  };

  @override
  Widget build(BuildContext context) => CruFormDialog(
    title: 'Medicines on the page',
    submitLabel: 'Add ${_ticked.length}',
    onSubmit: () => Navigator.of(context).pop([
      for (final f in widget.found)
        if (_ticked.contains(f)) f.guessed ? f.medicine.name : f.typed,
    ]),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CheckListCard(
          items: [
            for (final f in widget.found)
              CheckItem(
                label: f.medicine.name,
                detail: f.guessed ? 'Read as "${f.typed}". Check it' : f.typed,
                checked: _ticked.contains(f),
                onToggle: () => setState(() {
                  if (!_ticked.remove(f)) _ticked.add(f);
                }),
              ),
          ],
        ),
        const SizedBox(height: CruSpace.s12),
        Text(
          'Only medicines the app knows are listed. Read the page for others.',
          style: CruType.subhead.tint(context.cru.label2),
        ),
      ],
    ),
  );
}
