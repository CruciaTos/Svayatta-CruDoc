import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/joint_photos_switch.dart';
import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_assess_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/joint_photo_screen.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Bottom sheet listing the regions; opens the chosen region's screen.
Future<void> pickRomRegion(BuildContext context, Patient patient) async {
  final region = await showPhysioForm<RomRegion>(
    context,
    Builder(
      builder: (ctx) => PhysioFormSheet(
        title: 'Which part?',
        children: physioRows([
          for (final r in kRomRegions)
            PhysioLinkRow(
              label: r.label,
              onTap: () => Navigator.of(ctx).pop(r),
            ),
        ]),
      ),
    ),
    tone: PhysioTone.body,
  );
  if (region == null || !context.mounted) return;
  openRomRegion(context, patient, region);
}

void openRomRegion(BuildContext context, Patient patient, RomRegion region) =>
    Navigator.of(context, rootNavigator: true).push(
      CruPageRoute<void>(
        builder: (_) => RomRegionScreen(patient: patient, region: region),
      ),
    );

/// New assessment for one region on top, earlier assessments below.
class RomRegionScreen extends ConsumerStatefulWidget {
  const RomRegionScreen({
    super.key,
    required this.patient,
    required this.region,
  });

  final Patient patient;
  final RomRegion region;

  @override
  ConsumerState<RomRegionScreen> createState() => _RomRegionScreenState();
}

class _RomRegionScreenState extends ConsumerState<RomRegionScreen> {
  // Keyed '<move>|<field>' where field is lDeg, rDeg, lMmt or rMmt.
  final Map<String, TextEditingController> _ctl = {};
  final Map<String, FocusNode> _focus = {};
  final _note = TextEditingController();

  /// Degrees that were estimated from photos, by the same keys: the number
  /// of photos. Typing over them makes them the physio's own.
  final Map<String, int> _photos = {};
  bool _busy = false;
  bool _strength = false;

  /// The saved assessment being edited, or null for a new one.
  DentalRecord? _editing;

  void _load(RomAssessment a) {
    for (final c in _ctl.values) {
      c.clear();
    }
    _photos.clear();
    for (final r in a.rows) {
      if (r.lPhotos case final n?) _photos['${r.move}|lDeg'] = n;
      if (r.rPhotos case final n?) _photos['${r.move}|rDeg'] = n;
      _c(r.move, 'lDeg').text = r.lDeg?.toString() ?? '';
      _c(r.move, 'rDeg').text = r.rDeg?.toString() ?? '';
      _c(r.move, 'lMmt').text = r.lMmt?.toString() ?? '';
      _c(r.move, 'rMmt').text = r.rMmt?.toString() ?? '';
    }
    _note.text = a.note;
    setState(() => _editing = a.record);
  }

  void _stopEditing() {
    for (final c in _ctl.values) {
      c.clear();
    }
    _photos.clear();
    _note.clear();
    setState(() => _editing = null);
  }

  Future<void> _fromPhotos(JointMove joint, String move, String field) async {
    FocusScope.of(context).unfocus();
    final left = field == 'lDeg';
    final found = await measureFromPhotos(
      context,
      move: joint,
      left: left,
      title:
          '${left ? 'Left' : 'Right'} ${widget.region.label.toLowerCase()}, '
          '${move.toLowerCase()}',
    );
    if (found == null || !mounted) return;
    setState(() {
      _c(move, field).text = '${found.degrees}';
      _photos['$move|$field'] = found.photos;
    });
  }

  TextEditingController _c(String move, String field) =>
      _ctl.putIfAbsent('$move|$field', () => TextEditingController());
  FocusNode _f(String move, String field) =>
      _focus.putIfAbsent('$move|$field', () => FocusNode());

  @override
  void dispose() {
    for (final c in _ctl.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _note.dispose();
    super.dispose();
  }

  int? _val(String move, String field) =>
      int.tryParse(_c(move, field).text.trim());

  Future<void> _save() async {
    final rows = [
      for (final m in widget.region.moves)
        RomRow(
          move: m.name,
          lDeg: _val(m.name, 'lDeg'),
          rDeg: _val(m.name, 'rDeg'),
          lMmt: _val(m.name, 'lMmt'),
          rMmt: _val(m.name, 'rMmt'),
          lPhotos: _photos['${m.name}|lDeg'],
          rPhotos: _photos['${m.name}|rDeg'],
        ),
    ].where((r) => !r.isEmpty).toList();
    if (rows.isEmpty) {
      recToast(context, 'Enter at least one value');
      return;
    }
    setState(() => _busy = true);
    final data = {
      'region': widget.region.id,
      'rows': [for (final r in rows) r.toJson()],
      'note': _note.text.trim(),
    };
    final editing = _editing;
    await saveDentalRecord(
      ref,
      editing != null
          ? editing.copyWith(data: data)
          : DentalRecord.create(widget.patient.id, RecKind.physioRom, data),
    );
    if (!mounted) return;
    recToast(
      context,
      '${widget.region.label} ${editing != null ? 'updated' : 'saved'}',
    );
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final photosOn = ref.watch(jointPhotosOnProvider).value ?? false;
    final recs = ref.watch(
      patientRecordsProvider((
        patientId: widget.patient.id,
        kind: RecKind.physioRom,
      )),
    );
    final history = romAssessments(recs.value ?? const <DentalRecord>[])
        .where((a) => a.regionId == widget.region.id)
        .toList();
    // The assessment before the one being edited (or the latest, for a new one).
    final editDate = history
        .where((a) => a.record.id == _editing?.id)
        .firstOrNull
        ?.date;
    final prev = history
        .where((a) => editDate == null || a.date.isBefore(editDate))
        .firstOrNull;
    final moves = widget.region.moves;

    String? delta(String move, String field, String unit) {
      final old = prev?.row(move);
      final oldV = old == null
          ? null
          : switch (field) {
              'lDeg' => old.lDeg,
              'rDeg' => old.rDeg,
              'lMmt' => old.lMmt,
              _ => old.rMmt,
            };
      final now = _val(move, field);
      if (oldV == null || now == null) return null;
      final d = now - oldV;
      // That close, it is the photo and not the patient.
      if (d.abs() < 10 &&
          (_photos.containsKey('$move|$field') ||
              (field == 'lDeg' ? old?.lPhotos : old?.rPhotos) != null)) {
        return 'About same';
      }
      return d == 0 ? 'Same' : '${d > 0 ? '+' : ''}$d$unit';
    }

    // One thing at a time: how far first, then how strong.
    Widget degrees(String move, String field, String side) => SizedBox(
      width: 84,
      child: Column(
        children: [
          Semantics(
            label: '$move, $side, degrees',
            child: TextField(
              controller: _c(move, field),
              focusNode: _f(move, field),
              keyboardType: TextInputType.number,
              textAlign: TextAlign.center,
              textInputAction: field == 'rDeg' && move == moves.last.name
                  ? TextInputAction.done
                  : TextInputAction.next,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(3),
              ],
              onChanged: (_) => setState(() => _photos.remove('$move|$field')),
              style: CruType.headline.tabular.tint(c.label),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: c.inset,
                hintText: '–',
                hintStyle: CruType.headline.tint(c.label3),
                suffixText: _val(move, field) == null ? null : '°',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: CruSpace.s8,
                  vertical: CruSpace.s12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(CruRadius.control),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          if (delta(move, field, '°') case final d?)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s4),
              child: Text(d, style: CruType.caption.tabular.tint(c.label2)),
            ),
          if (_photos.containsKey('$move|$field'))
            Text('From photos', style: CruType.caption.tint(c.label2)),
          if (JointMove.of(widget.region.id, move) case final joint?
              when photosOn)
            IconButton(
              tooltip: 'Measure from photos',
              icon: Icon(
                PhosphorIconsRegular.camera,
                size: 20,
                color: c.label2,
                semanticLabel: '$move, $side, measure from photos',
              ),
              onPressed: () => _fromPhotos(joint, move, field),
            ),
        ],
      ),
    );

    Widget grades(String move, String field, String side) => Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(side, style: CruType.text.tint(c.label2)),
        ),
        for (var g = 0; g <= 5; g++)
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(left: CruSpace.s4),
              child: Semantics(
                selected: _val(move, field) == g,
                child: CruPressable(
                  semanticLabel: '$move, $side, strength $g of 5',
                  // Tapping the grade again clears it back to not tested.
                  onTap: () => setState(
                    () => _c(move, field).text = _val(move, field) == g
                        ? ''
                        : '$g',
                  ),
                  builder: (context, _) => AnimatedContainer(
                    duration: CruMotion.of(context, CruMotion.fast),
                    curve: CruMotion.curve,
                    height: CruSize.control,
                    alignment: Alignment.center,
                    decoration: ShapeDecoration(
                      color: _val(move, field) == g ? c.label : c.inset,
                      shape: cruShape(CruRadius.control),
                    ),
                    child: Text(
                      '$g',
                      style: CruType.row.tabular.tint(
                        _val(move, field) == g ? c.surface : c.label2,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    final head = CruType.caption.w600.tint(c.label2);
    return PhysioPageFrame(
      tone: PhysioTone.body,
      title: widget.region.label,
      line: _editing == null
          ? widget.patient.fullName
          : 'Changing ${DentalFormat.date(_editing!.recordedAt)}',
      pinned: Padding(
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s16),
        child: CruSegmentedControl<bool>(
          expand: true,
          segments: const [
            CruSegment(false, 'Range'),
            CruSegment(true, 'Strength'),
          ],
          selected: _strength,
          onChanged: (v) {
            FocusScope.of(context).unfocus();
            setState(() => _strength = v);
          },
        ),
      ),
      action: _busy ? 'Saving…' : 'Save',
      onAction: _busy ? null : _save,
      children: [
        CruCard(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s16,
            vertical: CruSpace.s4,
          ),
          child: AnimatedSwitcher(
            duration: CruMotion.of(context),
            switchInCurve: CruMotion.curve,
            switchOutCurve: CruMotion.curve,
            layoutBuilder: (now, before) => Stack(children: [?now]),
            child: Column(
              key: ValueKey(_strength),
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (!_strength)
                  Padding(
                    padding: const EdgeInsets.only(top: CruSpace.s12),
                    child: Row(
                      children: [
                        const Spacer(),
                        SizedBox(
                          width: 84,
                          child: Text(
                            'Left',
                            textAlign: TextAlign.center,
                            style: head,
                          ),
                        ),
                        const SizedBox(width: CruSpace.s8),
                        SizedBox(
                          width: 84,
                          child: Text(
                            'Right',
                            textAlign: TextAlign.center,
                            style: head,
                          ),
                        ),
                      ],
                    ),
                  ),
                ...physioRows([
                  for (final m in moves)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: CruSpace.s12,
                      ),
                      child: _strength
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  m.name,
                                  style: CruType.body.w600.tint(c.label),
                                ),
                                const SizedBox(height: CruSpace.s8),
                                grades(m.name, 'lMmt', 'Left'),
                                const SizedBox(height: CruSpace.s6),
                                grades(m.name, 'rMmt', 'Right'),
                              ],
                            )
                          : Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        m.name,
                                        style: CruType.body.w600.tint(c.label),
                                      ),
                                      Text(
                                        'Normal ${m.normal}°',
                                        style: CruType.caption.tabular.tint(
                                          c.label2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                degrees(m.name, 'lDeg', 'left'),
                                const SizedBox(width: CruSpace.s8),
                                degrees(m.name, 'rDeg', 'right'),
                              ],
                            ),
                    ),
                ]),
              ],
            ),
          ),
        ),
        const SizedBox(height: CruSpace.s16),
        CruMoreFields(
          label: 'Note',
          open: _note.text.isNotEmpty,
          children: [
            CruTextField(label: 'Note', controller: _note, optional: true),
          ],
        ),
        if (_editing != null)
          Align(
            alignment: Alignment.centerLeft,
            child: CruLink(
              label: 'Start a new one instead',
              onPressed: _stopEditing,
            ),
          ),
        if (history.isNotEmpty) ...[
          const PhysioHeading('Earlier'),
          CruCard(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s16,
              CruSpace.s4,
              CruSpace.s4,
              CruSpace.s4,
            ),
            child: Column(
              children: physioRows([
                for (final a in history)
                  Row(
                    children: [
                      Expanded(
                        child: CruPressable(
                          semanticLabel: 'Change ${DentalFormat.date(a.date)}',
                          onTap: () => _load(a),
                          builder: (context, _) => Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: CruSpace.s12,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  DentalFormat.date(a.date),
                                  style: CruType.body.w600.tabular.tint(
                                    c.label,
                                  ),
                                ),
                                for (final t in [
                                  for (final r in a.rows) _rowText(r),
                                  if (a.note.isNotEmpty) a.note,
                                ])
                                  Text(
                                    t,
                                    style: CruType.text.tabular.tint(c.label2),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Delete',
                        icon: Icon(
                          PhosphorIconsRegular.trash,
                          size: 20,
                          color: c.label2,
                        ),
                        onPressed: () async {
                          final ok = await confirmDental(
                            context,
                            title: 'Delete this assessment?',
                            body:
                                'The ${widget.region.label.toLowerCase()} assessment from ${DentalFormat.date(a.date)} will be removed.',
                            action: 'Delete',
                          );
                          if (!ok) return;
                          if (_editing?.id == a.record.id) _stopEditing();
                          await deleteDentalRecord(
                            ref,
                            a.record,
                            done: 'Assessment deleted',
                          );
                        },
                      ),
                    ],
                  ),
              ]),
            ),
          ),
        ],
      ],
    );
  }
}

/// "Flexion: left 120° 4/5, right 135° 5/5".
String _rowText(RomRow r) {
  String side(String name, int? deg, int? mmt, int? photos) =>
      deg == null && mmt == null
      ? ''
      : [
          name,
          if (deg != null) photos == null ? '$deg°' : '$deg° (from photos)',
          if (mmt != null) '$mmt/5',
        ].join(' ');
  return '${r.move}: '
      '${[side('left', r.lDeg, r.lMmt, r.lPhotos), side('right', r.rDeg, r.rMmt, r.rPhotos)].where((t) => t.isNotEmpty).join(', ')}';
}
