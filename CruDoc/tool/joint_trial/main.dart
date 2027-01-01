/// The trial of joint angles from photos against a goniometer, as an app of
/// its own: no login, no clinic, no patient's name. See README.md.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';
import 'package:doctor_management_app/features/therapy/presentation/joint_photo_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import 'trial.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final file = File(
    p.join(
      (await getApplicationDocumentsDirectory()).path,
      'crudoc_joint_trial.json',
    ),
  );
  runApp(JointTrialApp(file: file));
}

class JointTrialApp extends StatelessWidget {
  const JointTrialApp({super.key, required this.file});

  final File file;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'CruDoc joint angle trial',
    debugShowCheckedModeBanner: false,
    theme: CruTheme.day(),
    darkTheme: CruTheme.evening(),
    home: TrialScreen(file: file),
  );
}

class TrialScreen extends StatefulWidget {
  const TrialScreen({super.key, required this.file});

  final File file;

  @override
  State<TrialScreen> createState() => _TrialScreenState();
}

class _TrialScreenState extends State<TrialScreen> {
  List<TrialReading>? _readings;
  int _person = 1;
  bool _left = true;
  String? _trouble;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    var readings = <TrialReading>[];
    try {
      if (await widget.file.exists()) {
        readings = [
          for (final r in jsonDecode(await widget.file.readAsString()) as List)
            TrialReading.fromJson(r as Map<String, dynamic>),
        ];
      }
    } catch (e) {
      // Put aside, so that a new reading does not write over it.
      await widget.file.rename(
        '${widget.file.path}.${DateTime.now().millisecondsSinceEpoch}',
      );
      _trouble = "The earlier readings couldn't be opened and were put aside.";
    }
    if (!mounted) return;
    setState(() {
      _readings = readings;
      _person = readings.isEmpty ? 1 : readings.last.person;
    });
  }

  Future<void> _keep(List<TrialReading> readings) async {
    setState(() => _readings = readings);
    try {
      await widget.file.writeAsString(
        jsonEncode([for (final r in readings) r.toJson()]),
        flush: true,
      );
      if (mounted) setState(() => _trouble = null);
    } catch (e) {
      if (mounted) {
        setState(
          () => _trouble = "Couldn't save on this phone. Copy the results now.",
        );
      }
    }
  }

  Future<void> _measure(JointMove move) async {
    final found = await measureFromPhotos(
      context,
      move: move,
      left: _left,
      title:
          '${_left ? 'Left' : 'Right'} ${move.region}, '
          '${move.move.toLowerCase()}',
    );
    if (!mounted) return;
    final real = await showPhysioForm<({int? degrees})>(
      context,
      _Goniometer(found: found),
      tone: PhysioTone.body,
    );
    if (real == null || !mounted) return;
    await _keep([
      ...?_readings,
      TrialReading(
        person: _person,
        move: move,
        left: _left,
        at: DateTime.now(),
        one: found == null
            ? null
            : found.photos == 1
            ? found.degrees
            : found.alone,
        two: found?.photos == 2 ? found!.degrees : null,
        goniometer: real.degrees,
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final readings = _readings;
    if (readings == null) return const Scaffold(body: SizedBox());
    final people = {for (final r in readings) r.person}.length;
    final one = trialScore(readings, (r) => r.one);
    final two = trialScore(readings, (r) => r.two);

    Widget score(String label, TrialScore s) {
      final passes = trialPasses(s, people);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
        child: Row(
          children: [
            Expanded(child: Text(label, style: CruType.body.tint(c.label))),
            Text(
              s.all == 0
                  ? 'None yet'
                  : '${s.close} of ${s.all} within $kClose°'
                        '${switch (passes) {
                          true => ', passes',
                          false => ', does not pass',
                          null => '',
                        }}',
              style: CruType.body.w600.tabular.tint(
                passes == false ? c.amberText : c.label,
              ),
            ),
          ],
        ),
      );
    }

    return PhysioPageFrame(
      tone: PhysioTone.body,
      title: 'Person $_person',
      line: '$people of $kPeople people measured',
      action: 'Next person',
      onAction: readings.any((r) => r.person == _person)
          ? () => setState(() => _person++)
          : null,
      children: [
        if (_trouble != null) ...[
          Text(_trouble!, style: CruType.body.tint(c.amberText)),
          const SizedBox(height: CruSpace.s12),
        ],
        Text(
          'Measure with the goniometer first and write it down. Then take the '
          'photos without looking at it, and type it in at the end. Twice for '
          'each movement.',
          style: CruType.body.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s16),
        CruSegmentedControl<bool>(
          expand: true,
          segments: const [
            CruSegment(true, 'Left'),
            CruSegment(false, 'Right'),
          ],
          selected: _left,
          onChanged: (v) => setState(() => _left = v),
        ),
        const SizedBox(height: CruSpace.s16),
        CruCard(
          padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
          child: Column(
            children: physioRows([
              for (final m in JointMove.values)
                PhysioLinkRow(
                  label:
                      '${m.region[0].toUpperCase()}${m.region.substring(1)} '
                      '${m.move.toLowerCase()}',
                  value: switch (readings
                      .where(
                        (r) =>
                            r.person == _person &&
                            r.move == m &&
                            r.left == _left,
                      )
                      .length) {
                    0 => null,
                    final n => '$n done',
                  },
                  onTap: () => _measure(m),
                ),
            ]),
          ),
        ),
        const PhysioHeading('So far'),
        CruCard(
          padding: const EdgeInsets.all(CruSpace.s16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              score('One photo', one),
              score('Two photos', two),
              if (one.refused > 0)
                Text(
                  'No angle from the app: ${one.refused}',
                  style: CruType.callout.tabular.tint(c.label2),
                ),
              const SizedBox(height: CruSpace.s8),
              Text(
                'It passes with $kNeeded in 10 within $kClose°, on at least '
                '$kPeople people.',
                style: CruType.callout.tint(c.label2),
              ),
            ],
          ),
        ),
        if (readings.isNotEmpty) ...[
          const SizedBox(height: CruSpace.s16),
          Wrap(
            spacing: CruSpace.s24,
            runSpacing: CruSpace.s12,
            children: [
              CruLink(
                label: 'Copy the results',
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: trialTable(readings)),
                  );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Copied. Paste into a spreadsheet.'),
                      ),
                    );
                  }
                },
              ),
              CruLink(
                label: 'Remove the last one',
                onPressed: () =>
                    _keep(readings.sublist(0, readings.length - 1)),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// What the goniometer said, asked once the app has given its own.
class _Goniometer extends StatefulWidget {
  const _Goniometer({required this.found});

  final JointPhotoAngle? found;

  @override
  State<_Goniometer> createState() => _GoniometerState();
}

class _GoniometerState extends State<_Goniometer> {
  final _degrees = TextEditingController();

  @override
  void dispose() {
    _degrees.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final degrees = int.tryParse(_degrees.text);
    if (widget.found == null) {
      return PhysioFormSheet(
        title: 'No angle',
        action: 'The app could not give one',
        onAction: () => Navigator.of(context).pop((degrees: null)),
        children: [
          Text(
            'If you only went back, close this. Nothing is written down then.',
            style: CruType.body.tint(context.cru.label2),
          ),
        ],
      );
    }
    return PhysioFormSheet(
      title: 'What did the goniometer say?',
      action: 'Save',
      onAction: degrees == null || degrees > 200
          ? null
          : () => Navigator.of(context).pop((degrees: degrees)),
      children: [
        CruTextField(
          label: 'Degrees',
          controller: _degrees,
          autofocus: true,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(3),
          ],
          onChanged: (_) => setState(() {}),
        ),
      ],
    );
  }
}
