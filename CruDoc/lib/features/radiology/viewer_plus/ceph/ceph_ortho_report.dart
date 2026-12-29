import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_kit.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_pdf.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_share.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_analysis.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_front_analysis.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_ortho_pdf.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_patient_page.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_tracing.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/plus_canvas.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One candidate picture assembled for the ortho PDF.
class OrthoPictureItem {
  OrthoPictureItem({
    required this.id,
    required this.caption,
    required this.png,
    this.included = true,
  });

  final String id;
  final String caption;
  final Uint8List png;
  bool included;
}

/// Whether two studies are the same visit's pictures: made from the same 3D scan
/// or taken on the same day. Older pictures never mix into a report unmarked.
bool orthoSameExam(RadStudy a, RadStudy b) {
  if (a.patientId.isEmpty || a.patientId != b.patientId) return false;
  String source(RadStudy s) => s.modality == RadModality.cbct
      ? s.id
      : '${s.extras['fromCbctStudyId'] ?? ''}';
  final from = source(a);
  if (from.isNotEmpty && from == source(b)) return true;
  return DateUtils.isSameDay(a.studyDate, b.studyDate);
}

/// The plain caption of a picture saved in the 3D scan viewer that belongs in an
/// ortho report; null for any other key image.
String? orthoKeyCaption(String imageId) {
  if (imageId.startsWith('cbct.tmj')) return 'Jaw joints (TMJ)';
  if (imageId.startsWith('cbct.ortho-front')) {
    return 'Front teeth, side-on slices';
  }
  if (imageId.startsWith('cbct.ortho-molar')) return 'Molar slices';
  if (imageId.startsWith('cbct.ortho-jaw')) return 'Jaw cross-sections';
  if (!imageId.startsWith('cbct.tooth')) return null;
  final tooth = RegExp(r'\d+').firstMatch(imageId)?.group(0);
  return tooth == null ? 'Tooth slices' : 'Tooth $tooth slices';
}

/// Collects the current study's picture + tracing, plus the other ortho pictures
/// (side/front cephs and the 3D viewer's saved pictures) of the same patient's
/// same exam.
Future<List<OrthoPictureItem>> collectOrthoPictures({
  required WidgetRef ref,
  required RadStudy currentStudy,
  required String currentImageId,
  required Uint8List? currentTracingPng,
  required String currentCaption,
}) async {
  final rad = ref.read(radiologyProvider);
  final out = <OrthoPictureItem>[];
  if (currentTracingPng != null) {
    out.add(
      OrthoPictureItem(
        id: 'cur_${currentStudy.id}_$currentImageId',
        caption: currentCaption,
        png: currentTracingPng,
      ),
    );
  }

  final allStudies = ref.read(radStudiesProvider).value ?? const <RadStudy>[];
  bool sameExam(RadStudy s) => orthoSameExam(currentStudy, s);
  final sourceCbctId = '${currentStudy.extras['fromCbctStudyId'] ?? ''}';

  final added = <OrthoPictureItem>[]; // all but TMJ: un-ticked in a long list
  Future<void> addKeys(RadStudy s) async {
    for (final k in s.keyImages) {
      final caption = orthoKeyCaption(k.imageId);
      if (caption == null) continue;
      final png = await _readKeyPng(rad, s, k);
      if (png == null) continue;
      final item = OrthoPictureItem(
        id: 'key_${k.id}',
        caption: k.caption.isEmpty ? caption : k.caption,
        png: png,
      );
      out.add(item);
      if (!k.imageId.startsWith('cbct.tmj')) added.add(item);
    }
  }

  for (final s in allStudies) {
    if (s.id == currentStudy.id) {
      await addKeys(s);
      continue;
    }

    if (s.modality == RadModality.ceph && sameExam(s)) {
      for (final imgRef in s.images) {
        final png = await _renderSiblingCeph(rad, s, imgRef.id);
        if (png != null) {
          final isFront =
              s.extras['orthoView'] == 'front' ||
              imgRef.seriesDescription.toLowerCase().contains('front');
          out.add(
            OrthoPictureItem(
              id: 'sib_${s.id}_${imgRef.id}',
              caption: isFront ? 'Front ceph' : 'Side ceph',
              png: png,
            ),
          );
        }
      }
    }

    if (s.id == sourceCbctId ||
        (sameExam(s) && s.modality == RadModality.cbct)) {
      await addKeys(s);
    }
  }
  if (out.length > 6) {
    for (final item in added) {
      item.included = false;
    }
  }
  return out;
}

Future<Uint8List?> _readKeyPng(
  RadiologyController rad,
  RadStudy s,
  RadKeyImage k,
) async {
  try {
    final f = await rad.fileOf(s, k.pngPath);
    if (await f.exists()) return await f.readAsBytes();
  } catch (_) {}
  return null;
}

Future<Uint8List?> _renderSiblingCeph(
  RadiologyController rad,
  RadStudy s,
  String imageId,
) async {
  try {
    final px = await plusLoadPixels(rad, s, imageId);
    final (wc, ww) = px.defaultWindow;
    final raster = await PlusRaster.of(px);
    final ui.Image img = await raster.render(wc, ww);
    try {
      final cephMap = s.extras['ceph'];
      final mine = cephMap is Map ? cephMap[imageId] : null;
      final points = <String, Offset>{};
      String analysis = cephAnalyses.first.key;
      String mode = s.extras['orthoView'] == 'front' ? 'front' : 'side';
      if (mine is Map) {
        if (mine['mode'] == 'front' || mine['mode'] == 'side') {
          mode = '${mine['mode']}';
        }
        if (mine['analysis'] is String) {
          analysis = cephAnalysis('${mine['analysis']}').key;
        }
        final lm = mine['landmarks'];
        if (lm is Map) {
          for (final e in lm.entries) {
            final v = e.value;
            if (v is List && v.length >= 2 && v[0] is num && v[1] is num) {
              points['${e.key}'] = Offset(
                (v[0] as num).toDouble(),
                (v[1] as num).toDouble(),
              );
            }
          }
        }
      }
      final unit = math.max(1.0, math.max(img.width, img.height) / 900);
      return await plusRenderPng(img.width, img.height, (canvas) {
        canvas.drawImage(
          img,
          Offset.zero,
          Paint()..filterQuality = FilterQuality.medium,
        );
        if (points.isNotEmpty) {
          if (mode == 'front') {
            paintFrontCephTracing(
              canvas,
              points: points,
              toScreen: (p) => p,
              unit: unit,
            );
          } else {
            paintCephTracing(
              canvas,
              points: points,
              analysis: analysis,
              toScreen: (p) => p,
              unit: unit,
            );
          }
        }
      });
    } finally {
      img.dispose();
    }
  } catch (_) {
    return null;
  }
}

/// Opens the Ortho PDF review & send dialog. The dentist must check the
/// report before it can be saved or sent.
Future<void> showOrthoReportDialog(
  BuildContext context, {
  required RadStudy study,
  required String imageId,
  required String mode,
  required Map<String, Offset> points,
  required double? mmPerPx,
  required String analysisKey,
  required Uint8List? currentTracingPng,
  required String initialRemarks,
  required bool readOnly,
  required Future<void> Function(String remarks) onSaveRemarks,
}) => showDialog<void>(
  context: context,
  builder: (_) => _OrthoReportDialog(
    study: study,
    imageId: imageId,
    mode: mode,
    points: points,
    mmPerPx: mmPerPx,
    analysisKey: analysisKey,
    currentTracingPng: currentTracingPng,
    initialRemarks: initialRemarks,
    readOnly: readOnly,
    onSaveRemarks: onSaveRemarks,
  ),
);

enum _OrthoAction { print, save, whatsApp, email }

/// A measurement's sentence on the patient's page: ticked and edited here.
class _PatientChoice {
  _PatientChoice(OrthoPatientLine line)
    : label = line.label,
      text = TextEditingController(text: line.sentence);

  final String label;
  final TextEditingController text;
  bool included = false;
}

class _OrthoReportDialog extends ConsumerStatefulWidget {
  const _OrthoReportDialog({
    required this.study,
    required this.imageId,
    required this.mode,
    required this.points,
    required this.mmPerPx,
    required this.analysisKey,
    required this.currentTracingPng,
    required this.initialRemarks,
    required this.readOnly,
    required this.onSaveRemarks,
  });

  final RadStudy study;
  final String imageId;
  final String mode;
  final Map<String, Offset> points;
  final double? mmPerPx;
  final String analysisKey;
  final Uint8List? currentTracingPng;
  final String initialRemarks;
  final bool readOnly;
  final Future<void> Function(String remarks) onSaveRemarks;

  @override
  ConsumerState<_OrthoReportDialog> createState() => _OrthoReportDialogState();
}

class _OrthoReportDialogState extends ConsumerState<_OrthoReportDialog> {
  late final TextEditingController _remarks = TextEditingController(
    text: widget.initialRemarks,
  );
  List<OrthoPictureItem>? _pictures;
  List<_PatientChoice> _choices = const [];
  bool _forPatient = false;
  bool _checked = false;
  bool _blackWhite = false;
  _OrthoAction? _busy;
  String? _savedPath;
  String? _status;
  bool _warn = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadPictures());
  }

  @override
  void dispose() {
    _remarks.dispose();
    for (final choice in _choices) {
      choice.text.dispose();
    }
    super.dispose();
  }

  Future<void> _loadPictures() async {
    final cap = widget.mode == 'front' ? 'Front ceph' : 'Side ceph';
    final pics = await collectOrthoPictures(
      ref: ref,
      currentStudy: widget.study,
      currentImageId: widget.imageId,
      currentTracingPng: widget.currentTracingPng,
      currentCaption: cap,
    );
    if (!mounted) return;
    final m = _measures();
    setState(() {
      _pictures = pics;
      _choices = [
        for (final line in orthoPatientLines(lateral: m.lateral, penn: m.penn))
          _PatientChoice(line),
      ];
    });
  }

  ({
    List<RadCephTable> lateral,
    List<FrontSymmetryRow> symmetry,
    PennJawWidthResult? penn,
  })
  _measures() {
    // Collect lateral tables from current image + any sibling side ceph.
    final lateralTables = <RadCephTable>[];
    if (widget.mode == 'side') {
      final rows = <RadCephRow>[];
      for (final v in cephBiteValues(widget.points, widget.mmPerPx)) {
        if (v.value == null) continue;
        rows.add(
          RadCephRow(name: v.measure.name, value: v.text, norm: '', deviates: false),
        );
      }
      final a = cephAnalysis(widget.analysisKey);
      for (final v in cephValues(a, widget.points, widget.mmPerPx)) {
        if (v.value == null) continue;
        rows.add(
          RadCephRow(
            name: v.measure.name,
            value: v.text,
            norm: v.measure.normText,
            deviates: v.outside,
          ),
        );
      }
      if (rows.isNotEmpty) {
        lateralTables.add(
          RadCephTable(imageId: widget.imageId, analysis: a.name, rows: rows),
        );
      }
    } else {
      // Include sibling side ceph tables for the same patient if traced.
      final all = ref.read(radStudiesProvider).value ?? const <RadStudy>[];
      for (final s in all) {
        if (s.id == widget.study.id || s.modality != RadModality.ceph) continue;
        if (!orthoSameExam(widget.study, s)) continue;
        if (s.extras['orthoView'] == 'front') continue;
        lateralTables.addAll(radCephTables(s));
      }
    }

    // Collect front symmetry & Penn widths from current image (if front) or sibling front ceph.
    List<FrontSymmetryRow> frontSym = const [];
    PennJawWidthResult? penn;
    if (widget.mode == 'front') {
      frontSym = computeFrontSymmetry(widget.points, widget.mmPerPx);
      penn = computePennWidth(widget.points, widget.mmPerPx);
    } else if (widget.study.patientId.isNotEmpty) {
      final all = ref.read(radStudiesProvider).value ?? const <RadStudy>[];
      for (final s in all) {
        if (s.id == widget.study.id || s.modality != RadModality.ceph) continue;
        if (!orthoSameExam(widget.study, s)) continue;
        final cephMap = s.extras['ceph'];
        if (cephMap is! Map) continue;
        for (final imgRef in s.images) {
          final mine = cephMap[imgRef.id];
          if (mine is! Map) continue;
          final isFront = mine['mode'] == 'front' || s.extras['orthoView'] == 'front';
          if (!isFront) continue;
          final pts = <String, Offset>{};
          final lm = mine['landmarks'];
          if (lm is Map) {
            for (final e in lm.entries) {
              final v = e.value;
              if (v is List && v.length >= 2 && v[0] is num && v[1] is num) {
                pts['${e.key}'] = Offset(
                  (v[0] as num).toDouble(),
                  (v[1] as num).toDouble(),
                );
              }
            }
          }
          final sibMm =
              (mine['mmPerPx'] as num?)?.toDouble() ??
              s.calibration[imgRef.id] ??
              imgRef.pixelSpacingMm;
          frontSym = computeFrontSymmetry(pts, sibMm);
          penn = computePennWidth(pts, sibMm);
          break;
        }
        if (penn != null) break;
      }
    }

    return (lateral: lateralTables, symmetry: frontSym, penn: penn);
  }

  Future<OrthoPdfData> _buildData() async {
    final settings = await ref.read(radSettingsProvider.future);
    final identity = ref.read(doctorIdentityProvider);
    final profile = ref.read(doctorProfileProvider).value;

    final pics = [
      for (final item in _pictures ?? const <OrthoPictureItem>[])
        if (item.included)
          (
            caption: item.caption,
            png: _blackWhite ? radGreyPng(item.png) : item.png,
          ),
    ];
    final m = _measures();

    final signer = settings.signatureName.trim().isNotEmpty
        ? settings.signatureName.trim()
        : (identity.fullName ?? '');

    return OrthoPdfData(
      study: widget.study,
      letterhead: RadLetterhead.from(
        clinicName: identity.clinicName,
        doctorName: identity.fullName,
        settings: settings,
        profile: profile,
      ),
      pictures: pics,
      lateralTables: m.lateral,
      frontSymmetry: m.symmetry,
      pennWidth: m.penn,
      remarks: _remarks.text.trim(),
      coverageNote: '${widget.study.extras['orthoCoverageNote'] ?? ''}',
      checked: _checked,
      checkedBy: signer,
      checkedAt: _checked ? DateTime.now() : null,
      blackWhite: _blackWhite,
    );
  }

  Future<void> _run(_OrthoAction a) async {
    setState(() {
      _busy = a;
      _status = null;
      _warn = false;
    });
    try {
      if (!widget.readOnly) await widget.onSaveRemarks(_remarks.text.trim());
      final patient = _forPatient;
      final data = await _buildData();
      final bytes = patient
          ? await buildOrthoPatientPdf(data, [
              for (final choice in _choices)
                if (choice.included) choice.text.text,
            ])
          : await buildOrthoReportPdf(data);
      final rad = ref.read(radiologyProvider);
      final what = patient ? 'Patient page' : 'Orthodontic report';
      final logged = patient ? 'ortho patient page' : 'ortho PDF';
      switch (a) {
        case _OrthoAction.print:
          final ok = await Printing.layoutPdf(
            name: radReportFileName(widget.study, what: what),
            onLayout: (_) async => bytes,
          );
          if (ok) {
            setState(
              () => _status = _checked ? 'Printed.' : 'Printed draft (not checked).',
            );
          }
        case _OrthoAction.save:
          final path = await FilePicker.saveFile(
            dialogTitle: 'Save ${what.toLowerCase()}',
            fileName: radReportFileName(widget.study, what: what),
            type: FileType.custom,
            allowedExtensions: const ['pdf'],
            bytes: bytes,
          );
          if (path != null) {
            final f = File(path);
            if (!await f.exists() || await f.length() == 0) {
              await f.writeAsBytes(bytes, flush: true);
            }
            await rad.log(
              'Exported $logged',
              targetKind: 'study',
              targetId: widget.study.id,
              detail: widget.study.patientName,
            );
            setState(() {
              _savedPath = path;
              _status = 'Saved ${p.basename(path)}.';
            });
          }
        case _OrthoAction.whatsApp:
        case _OrthoAction.email:
          final dir = await rad.studyDir(widget.study.id);
          final outDir = Directory(p.join(dir.path, 'reports'));
          await outDir.create(recursive: true);
          final file = File(
            p.join(outDir.path, radReportFileName(widget.study, what: what)),
          );
          await file.writeAsBytes(bytes, flush: true);
          if (!mounted) return;
          setState(() => _savedPath = file.path);
          // the patient's page never goes to the referrer: the dentist picks who
          final r = patient
              ? null
              : ref.read(radReferrerByIdProvider)[widget.study.referrerId];
          final summary =
              '$what: ${widget.study.patientName} · '
              '${RadFormat.date(widget.study.studyDate)}. '
              'The PDF report is attached.';
          final Uri uri;
          if (a == _OrthoAction.whatsApp) {
            final phone = WhatsAppTemplateService.normalizePhone(r?.phone);
            uri = Uri.parse(
              'https://wa.me/${phone ?? ''}?text=${Uri.encodeComponent(summary)}',
            );
          } else {
            final subj =
                '$what: ${widget.study.patientName} '
                '(${RadFormat.date(widget.study.studyDate)})';
            uri = Uri.parse(
              'mailto:${r?.email.trim() ?? ''}?subject=${Uri.encodeComponent(subj)}&body=${Uri.encodeComponent(summary)}',
            );
          }
          final opened = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
          await rad.log(
            'Sent $logged by ${a == _OrthoAction.whatsApp ? 'WhatsApp' : 'Email'}',
            targetKind: 'study',
            targetId: widget.study.id,
            detail: widget.study.patientName,
          );
          setState(() {
            _warn = !opened;
            _status = opened
                ? 'Opened ${a == _OrthoAction.whatsApp ? 'WhatsApp' : 'email'}. Attach ${p.basename(file.path)}.'
                : 'Saved ${p.basename(file.path)}. Attach and send it manually.';
          });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _warn = true;
          _status = "Couldn't make the PDF. Try again.";
        });
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final pics = _pictures;
    final ticked = pics?.where((i) => i.included).length ?? 0;
    // a patient page with nothing ticked would be an empty sheet
    final empty =
        _forPatient && ticked == 0 && !_choices.any((x) => x.included);
    final canSend =
        !widget.readOnly && _checked && !empty && _busy == null;
    return DentalPanelDialog(
      title: 'Orthodontic report PDF',
      subtitle: [
        widget.study.patientName,
        RadFormat.date(widget.study.studyDate),
      ].where((s) => s.isNotEmpty).join(' · '),
      leading: const CruIconTile(icon: RadIcons.report),
      width: CruSize.formDialog - 40,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CruSegmentedControl<bool>(
            expand: true,
            semanticLabel: 'Which PDF',
            segments: const [
              CruSegment(false, 'Full report'),
              CruSegment(true, 'For the patient'),
            ],
            selected: _forPatient,
            onChanged: (v) => setState(() {
              if (v != _forPatient) _checked = false;
              _forPatient = v;
              _status = null;
              _savedPath = null;
            }),
          ),
          const SizedBox(height: CruSpace.s12),
          if (pics == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: CruSpace.s12),
              child: Text(
                'Collecting pictures and tracing…',
                style: CruType.caption.tint(c.label2),
              ),
            )
          else if (pics.isNotEmpty) ...[
            Text('Pictures included', style: CruType.subhead.w600.tint(c.label)),
            const SizedBox(height: CruSpace.s8),
            for (final item in pics)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
                child: Row(
                  children: [
                    RadCheck(
                      value: item.included,
                      semanticLabel: 'Include ${item.caption}',
                      onChanged: (v) => setState(() {
                        item.included = v;
                        _checked = false;
                      }),
                    ),
                    const SizedBox(width: CruSpace.s10),
                    Expanded(
                      child: Text(
                        item.caption,
                        style: CruType.subhead.tint(c.label),
                      ),
                    ),
                  ],
                ),
              ),
            if (_forPatient && ticked > orthoPatientPictures)
              Text(
                'This page takes the first $orthoPatientPictures ticked pictures.',
                style: CruType.caption.tint(c.amberText),
              ),
            const SizedBox(height: CruSpace.s12),
          ],
          if (!_forPatient)
            CruTextField(
              label: 'Remarks',
              optional: true,
              controller: _remarks,
              enabled: !widget.readOnly,
              onChanged: (_) {
                if (_checked) setState(() => _checked = false);
              },
              maxLines: 3,
              hint: 'Add your own orthodontic remarks (left out if blank)',
              textCapitalization: TextCapitalization.sentences,
            )
          else if (_choices.isNotEmpty) ...[
            Text(
              'Measurements for the patient',
              style: CruType.subhead.w600.tint(c.label),
            ),
            const SizedBox(height: CruSpace.s8),
            for (final choice in _choices)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
                child: Row(
                  children: [
                    RadCheck(
                      value: choice.included,
                      semanticLabel: 'Include ${choice.label}',
                      onChanged: (v) => setState(() {
                        choice.included = v;
                        _checked = false;
                      }),
                    ),
                    const SizedBox(width: CruSpace.s10),
                    Expanded(
                      child: CruTextField(
                        label: choice.label,
                        controller: choice.text,
                        enabled: !widget.readOnly,
                        maxLines: 2,
                        showValid: false,
                        inputFormatters: [LengthLimitingTextInputFormatter(160)],
                        onChanged: (_) {
                          if (_checked) setState(() => _checked = false);
                        },
                        textCapitalization: TextCapitalization.sentences,
                      ),
                    ),
                  ],
                ),
              ),
          ] else if (pics != null)
            Text(
              'No overjet, overbite or jaw width is measured yet.',
              style: CruType.caption.tint(c.label2),
            ),
          const SizedBox(height: CruSpace.s8),
          CruSwitchRow(
            title: 'Black and white',
            value: _blackWhite,
            onChanged: (v) => setState(() => _blackWhite = v),
          ),
          const CruSeparator(),
          const SizedBox(height: CruSpace.s8),
          Row(
            children: [
              RadCheck(
                value: _checked,
                semanticLabel: 'I have checked this report',
                onChanged: widget.readOnly
                    ? null
                    : (v) => setState(() => _checked = v),
              ),
              const SizedBox(width: CruSpace.s10),
              Expanded(
                child: Text(
                  widget.readOnly
                      ? 'Read-only roles cannot verify or send reports.'
                      : _forPatient
                      ? 'I have checked this page for the patient.'
                      : 'I have checked the pictures, measurements, and remarks.',
                  style: CruType.subhead.tint(
                    widget.readOnly ? c.label3 : c.label,
                  ),
                ),
              ),
            ],
          ),
          if (!_checked && !widget.readOnly) ...[
            const SizedBox(height: CruSpace.s6),
            Text(
              'Check the box above before saving or sending the final PDF.',
              style: CruType.caption.tint(c.amberText),
            ),
          ],
          if (_status != null) ...[
            const SizedBox(height: CruSpace.s10),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: CruSpace.s12,
                vertical: CruSpace.s8,
              ),
              decoration: ShapeDecoration(
                color: _warn ? c.amberTint : c.inset,
                shape: cruShape(CruRadius.control),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _status!,
                      style: CruType.caption.tint(_warn ? c.amberText : c.label),
                    ),
                  ),
                  if (_savedPath != null) ...[
                    const SizedBox(width: CruSpace.s8),
                    CruCapsuleButton(
                      label: 'Show in folder',
                      icon: RadReportIcons.folderOpen,
                      kind: CruCapsuleKind.surface,
                      onPressed: () => radShowInFolder(_savedPath!),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
      footer: Wrap(
        spacing: CruSpace.s8,
        runSpacing: CruSpace.s8,
        alignment: WrapAlignment.end,
        children: [
          CruButton(
            label: _busy == _OrthoAction.print
                ? 'Preparing…'
                : (_checked ? 'Print' : 'Print draft'),
            icon: RadIcons.print,
            kind: CruButtonKind.secondary,
            onPressed: _busy == null ? () => _run(_OrthoAction.print) : null,
          ),
          CruButton(
            label: _busy == _OrthoAction.whatsApp ? 'Preparing…' : 'WhatsApp',
            icon: CruIcons.whatsapp,
            kind: CruButtonKind.secondary,
            onPressed: canSend ? () => _run(_OrthoAction.whatsApp) : null,
          ),
          CruButton(
            label: _busy == _OrthoAction.email ? 'Preparing…' : 'Email',
            icon: RadIcons.mail,
            kind: CruButtonKind.secondary,
            onPressed: canSend ? () => _run(_OrthoAction.email) : null,
          ),
          CruButton(
            label: _busy == _OrthoAction.save ? 'Preparing…' : 'Save PDF',
            icon: CruIcons.download,
            onPressed: canSend ? () => _run(_OrthoAction.save) : null,
          ),
        ],
      ),
    );
  }
}
