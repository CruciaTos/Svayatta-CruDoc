import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/special_tests.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Opens the detail page of one special test for [patient].
void openSpecialTest(BuildContext context, Patient patient, SpecialTest t) =>
    Navigator.of(context, rootNavigator: true).push(
      CruPageRoute<void>(
        builder: (_) => SpecialTestDetailScreen(patient: patient, test: t),
      ),
    );

/// Special tests library: search, region chips, tap for the detail page.
class SpecialTestsScreen extends ConsumerStatefulWidget {
  const SpecialTestsScreen({super.key, required this.patient});

  final Patient patient;

  @override
  ConsumerState<SpecialTestsScreen> createState() => _SpecialTestsScreenState();
}

class _SpecialTestsScreenState extends ConsumerState<SpecialTestsScreen> {
  final _search = TextEditingController();
  TestRegion? _region;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final q = _search.text.trim().toLowerCase();
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: widget.patient.id,
        kind: RecKind.physioTestResult,
      )),
    );
    final done = <String>{
      for (final r in testResults(recs.value ?? const <DentalRecord>[]))
        r.testId,
    };
    final shown = [
      for (final t in kSpecialTests)
        if ((_region == null || t.region == _region) &&
            (q.isEmpty ||
                t.name.toLowerCase().contains(q) ||
                t.assesses.toLowerCase().contains(q)))
          t,
    ];

    return PhysioPageFrame(
      tone: PhysioTone.body,
      title: 'Special tests',
      pinned: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
            child: CruTextField(
              label: 'Search',
              controller: _search,
              hint: 'Test or what it checks',
              icon: CruIcons.search,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(height: CruSpace.s12),
          SizedBox(
            height: CruSize.actionButton,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
              children: [
                for (final r in [null, ...TestRegion.values])
                  Padding(
                    padding: const EdgeInsets.only(right: CruSpace.s8),
                    child: PhysioChip(
                      label: r?.label ?? 'All',
                      selected: _region == r,
                      floating: true,
                      onTap: () => setState(() => _region = r),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      children: [
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: CruSpace.s32),
            child: Text(
              'No tests match.',
              textAlign: TextAlign.center,
              style: CruType.body.tint(c.label2),
            ),
          )
        else
          CruCard(
            padding: const EdgeInsets.symmetric(
              horizontal: CruSpace.s16,
              vertical: CruSpace.s4,
            ),
            child: Column(
              children: physioRows([
                for (final t in shown)
                  PhysioLinkRow(
                    label: t.name,
                    line: _region == null ? t.region.label : null,
                    value: done.contains(t.id) ? 'Done' : null,
                    valueColor: c.greenText,
                    onTap: () => openSpecialTest(context, widget.patient, t),
                  ),
              ]),
            ),
          ),
      ],
    );
  }
}

/// One test: what it checks, steps, what counts as positive, and this
/// patient's earlier results.
class SpecialTestDetailScreen extends ConsumerWidget {
  const SpecialTestDetailScreen({
    super.key,
    required this.patient,
    required this.test,
  });

  final Patient patient;
  final SpecialTest test;

  Future<void> _record(BuildContext context, WidgetRef ref) async {
    final data = await showPhysioForm<Map<String, dynamic>>(
      context,
      _ResultSheet(test: test),
      tone: PhysioTone.body,
    );
    if (data == null) return;
    await saveDentalRecord(
      ref,
      DentalRecord.create(patient.id, RecKind.physioTestResult, data),
    );
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    TestResult r,
  ) async {
    final ok = await confirmDental(
      context,
      title: 'Delete this result?',
      body:
          '${test.name}, ${TestResult.resultLabel(r.result).toLowerCase()} on ${DentalFormat.date(r.date)}, will be removed.',
      action: 'Delete',
    );
    if (ok) await deleteDentalRecord(ref, r.record, done: 'Result deleted');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: patient.id,
        kind: RecKind.physioTestResult,
      )),
    );
    final history = testResults(
      recs.value ?? const <DentalRecord>[],
    ).where((r) => r.testId == test.id).toList();

    Widget words(String text) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s4),
      child: Text(text, style: CruType.body.tint(c.label)),
    );

    return PhysioPageFrame(
      tone: PhysioTone.body,
      title: test.name,
      line: test.region.label,
      action: 'Record result',
      onAction: () => _record(context, ref),
      children: [
        words(test.assesses),
        if (history.isNotEmpty) ...[
          const PhysioHeading('This patient'),
          CruCard(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s4,
              CruSpace.s4,
              CruSpace.s4,
            ),
            child: Column(
              children: physioRows([
                for (final r in history)
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${TestResult.resultLabel(r.result)}, ${TestResult.sideLabel(r.side).toLowerCase()}',
                              style: CruType.body.w600.tint(c.label),
                            ),
                            Text(
                              [
                                DentalFormat.date(r.date),
                                if (r.note.isNotEmpty) r.note,
                              ].join('. '),
                              style: CruType.text.tabular.tint(c.label2),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Delete',
                        icon: Icon(
                          PhosphorIconsRegular.trash,
                          size: 20,
                          color: c.label2,
                        ),
                        onPressed: () => _delete(context, ref, r),
                      ),
                    ],
                  ),
              ]),
            ),
          ),
        ],
        const PhysioHeading('How to do it'),
        CruCard(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s4,
          ),
          child: Column(
            children: physioRows([
              for (final (i, step) in test.steps.indexed)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      SizedBox(
                        width: CruSpace.s24,
                        child: Text(
                          '${i + 1}',
                          style: CruType.headline.tabular.tint(c.label2),
                        ),
                      ),
                      Expanded(
                        child: Text(step, style: CruType.body.tint(c.label)),
                      ),
                    ],
                  ),
                ),
            ]),
          ),
        ),
        const PhysioHeading('Positive when'),
        words(test.positive),
        const PhysioHeading('What it may suggest'),
        words(test.suggests),
      ],
    );
  }
}

class _ResultSheet extends StatefulWidget {
  const _ResultSheet({required this.test});

  final SpecialTest test;

  @override
  State<_ResultSheet> createState() => _ResultSheetState();
}

class _ResultSheetState extends State<_ResultSheet> {
  // Nothing is chosen for them: a result saved by habit would be a finding.
  String? _result;
  String? _side;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget group(
      String title,
      List<String> values,
      String? current,
      String Function(String) label,
      ValueChanged<String> onTap,
    ) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: CruType.headline.tint(context.cru.label)),
        const SizedBox(height: CruSpace.s12),
        Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: [
            for (final v in values)
              PhysioChip(
                label: label(v),
                selected: v == current,
                onTap: () => onTap(v),
              ),
          ],
        ),
        const SizedBox(height: CruSpace.s24),
      ],
    );

    return PhysioFormSheet(
      title: widget.test.name,
      line: 'Positive when: ${widget.test.positive}',
      action: 'Save',
      onAction: _result == null || _side == null
          ? null
          : () => Navigator.of(context).pop(
              TestResult.toData(
                testId: widget.test.id,
                side: _side!,
                result: _result!,
                note: _note.text.trim(),
              ),
            ),
      children: [
        group(
          'Result',
          const ['positive', 'negative', 'notDone'],
          _result,
          TestResult.resultLabel,
          (v) => setState(() => _result = v),
        ),
        group(
          'Side',
          const ['left', 'right', 'both'],
          _side,
          TestResult.sideLabel,
          (v) => setState(() => _side = v),
        ),
        CruMoreFields(
          label: 'Note',
          open: _note.text.isNotEmpty,
          children: [
            CruTextField(
              label: 'Note',
              controller: _note,
              optional: true,
              textInputAction: TextInputAction.done,
            ),
          ],
        ),
      ],
    );
  }
}
