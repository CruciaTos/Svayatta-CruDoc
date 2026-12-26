import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:cached_network_image/cached_network_image.dart';

import 'package:doctor_management_app/core/pdf/data/doc_numbering.dart';
import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/pdf/presentation/medical_pdf_preview_screen.dart';
import 'package:doctor_management_app/core/pdf/render/doc_context_builder.dart';
import 'package:doctor_management_app/core/pdf/services/generated_document_sync.dart';
import 'package:doctor_management_app/core/pdf/services/medical_pdf_service.dart';
import 'package:doctor_management_app/core/pdf/services/whatsapp_document_share.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/pdf/templates/doc_template.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/utils/doctor_profile_helper.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/domain/procedure_safety.dart';
import 'package:doctor_management_app/features/dental/presentation/safety_line.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scribe/data/saved_medicines.dart';
import 'package:doctor_management_app/features/scribe/domain/session_note_sections.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/keyboard_inset.dart';

/// One drug row. It owns its text controllers, so filling or reordering rows
/// can never put text on the wrong drug.
class PrescriptionDrugRow {
  PrescriptionDrugRow({
    String drugName = '',
    String dosage = '',
    String frequency = '',
    String duration = '',
    String instructions = '',
  }) : name = TextEditingController(text: drugName),
       dose = TextEditingController(text: dosage),
       freq = TextEditingController(text: frequency),
       days = TextEditingController(text: duration),
       timing = TextEditingController(text: instructions);

  final TextEditingController name, dose, freq, days, timing;
  final nameFocus = FocusNode();
  final freqFocus = FocusNode();
  final daysFocus = FocusNode();
  final timingFocus = FocusNode();

  List<TextEditingController> get controllers => [
    name,
    dose,
    freq,
    days,
    timing,
  ];
  List<FocusNode> get focusNodes => [
    nameFocus,
    freqFocus,
    daysFocus,
    timingFocus,
  ];

  String get drugName => name.text;
  String get dosage => dose.text;
  String get frequency => freq.text;
  String get duration => days.text;
  String get instructions => timing.text;

  bool get isBlank => controllers.every((c) => c.text.trim().isEmpty);

  void fill(SavedMedicine m) {
    name.text = m.name;
    dose.text = m.dosage;
    freq.text = m.frequency;
    days.text = m.duration;
    timing.text = m.instructions;
  }

  void dispose() {
    for (final c in controllers) {
      c.dispose();
    }
    for (final f in focusNodes) {
      f.dispose();
    }
  }
}

/// What the sheet asks of the rest of the app; replaced in tests.
class PrescriptionServices {
  const PrescriptionServices();

  /// Who the prescription is from, and whether they sign it themselves.
  ({String? issuer, String? signer}) doctor(Visit? visit) {
    final attending = visit?.attendingDoctorUid.trim() ?? '';
    final issuer = attending.isNotEmpty ? attending : defaultIssuingDoctorUid();
    return (issuer: issuer, signer: docSignerFor(issuer));
  }

  Future<String> nextNumber(DateTime date) =>
      DocNumbering.next(DocKind.prescription, date);

  Future<Uint8List> render(PdfMedicalDocumentData data) async =>
      (await const MedicalPdfService().render(data)).bytes;

  /// Files the PDF under the patient, as printing from the preview does.
  Future<void> store(PdfMedicalDocumentData data, Uint8List bytes) =>
      GeneratedDocumentSync.enqueue(data: data, bytes: bytes);

  Future<String?> sendWhatsApp(
    PdfMedicalDocumentData data,
    Uint8List bytes,
    String summary,
  ) => shareDocumentOnWhatsApp(data, bytes, summary);
}

/// Rich, clinical Prescription (Rx) Generation Interface with Letterhead Branding.
class PrescriptionGenerationSheet extends StatefulWidget {
  const PrescriptionGenerationSheet({
    super.key,
    required this.letterheadConfig,
    this.initialVisit,
    this.initialPatient,
    this.prefill,
    this.medicines = const SavedMedicinesRepository(),
    this.services = const PrescriptionServices(),
  });

  final SavedMedicinesRepository medicines;
  final PrescriptionServices services;

  final DoctorLetterheadConfig letterheadConfig;
  final Visit? initialVisit;
  final Patient? initialPatient;

  /// The visit's session note, when it has one: its vitals, symptoms,
  /// impression, medicines, tests, advice and follow-up start in the
  /// matching fields for the doctor to check.
  final SessionNoteSections? prefill;

  @override
  State<PrescriptionGenerationSheet> createState() =>
      _PrescriptionGenerationSheetState();
}

class _PrescriptionGenerationSheetState
    extends State<PrescriptionGenerationSheet> {
  late final TextEditingController _patientNameCtrl;
  late final TextEditingController _patientAgeGenderCtrl;
  late final TextEditingController _patientPhoneCtrl;
  late final TextEditingController _vitalsCtrl;
  late final TextEditingController _complaintsCtrl;
  late final TextEditingController _diagnosisCtrl;
  late final TextEditingController _labTestsCtrl;
  late final TextEditingController _adviceCtrl;
  late final TextEditingController _followUpCtrl;

  late DateTime _rxDate;
  late String _rxNumber;

  // Starts with one blank row: nothing is prescribed until the doctor
  // writes it.
  final List<PrescriptionDrugRow> _drugs = [];

  List<SavedMedicine> _saved = const [];
  StreamSubscription<List<SavedMedicine>>? _savedSub;

  /// Medicines already counted as used on this prescription.
  final _counted = <String>{};

  /// The document number, taken once so both buttons file one document.
  Future<String>? _number;
  bool _busy = false;

  /// What the sheet held when opened or last saved.
  String _baseline = '';
  double _dragged = 0;

  PrescriptionDrugRow _addRow(PrescriptionDrugRow row) {
    for (final c in row.controllers) {
      c.addListener(_changed);
    }
    for (final f in row.focusNodes) {
      f.addListener(_changed);
    }
    _drugs.add(row);
    return row;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  List<TextEditingController> get _headerFields => [
    _patientNameCtrl,
    _patientAgeGenderCtrl,
    _vitalsCtrl,
    _complaintsCtrl,
    _diagnosisCtrl,
    _labTestsCtrl,
    _adviceCtrl,
    _followUpCtrl,
  ];

  String get _snapshot => [
    for (final c in _headerFields) c.text,
    for (final d in _drugs)
      if (!d.isBlank)
        for (final c in d.controllers) c.text,
  ].join('\u0000');

  bool get _dirty => _snapshot != _baseline;

  /// The rows with a drug written in; blank rows are left off the Rx.
  List<PrescriptionDrugRow> get _writtenDrugs => [
    for (final d in _drugs)
      if (d.drugName.trim().isNotEmpty) d,
  ];

  /// "34 Y / M" from the patient; empty when unknown.
  static String _ageGender(Patient? p) {
    if (p == null) return '';
    final g = p.gender.trim();
    final sex = g.isEmpty ? '' : g[0].toUpperCase();
    return [
      if (p.age != null) '${p.age} Y',
      if (sex.isNotEmpty) sex,
    ].join(' / ');
  }

  @override
  void initState() {
    super.initState();
    _rxDate = widget.initialVisit?.scheduledStart ?? DateTime.now();
    final rxSeq = DateTime.now().millisecondsSinceEpoch.toString().substring(7);
    _rxNumber = 'RX-$rxSeq';

    _patientNameCtrl = TextEditingController(
      text: widget.initialPatient?.fullName ?? '',
    );
    _patientAgeGenderCtrl = TextEditingController(
      text: _ageGender(widget.initialPatient),
    );
    _patientPhoneCtrl = TextEditingController(
      text: widget.initialPatient?.phone ?? '',
    );
    // Only what is known about this patient and visit; the rest starts
    // empty (sample text here would print on a real prescription).
    final note = widget.prefill;
    _vitalsCtrl = TextEditingController(
      text: note == null
          ? ''
          : [
              for (final v in note.vitals)
                v.name.isEmpty
                    ? v.value
                    : '${SessionNoteSections.vitalLabel(v.name)} ${v.value}',
            ].join(', '),
    );
    _complaintsCtrl = TextEditingController(
      text: note != null && note.symptoms.isNotEmpty
          ? [
              note.symptoms.join(', '),
              if (note.examination.isNotEmpty)
                'O/E: ${note.examination.join(', ')}',
            ].join(' · ')
          : widget.initialVisit?.treatmentType ?? '',
    );
    _diagnosisCtrl = TextEditingController(
      text: note != null && note.diagnosis.isNotEmpty
          ? note.diagnosis.join(', ')
          : widget.initialPatient?.diagnosis.join(', ') ?? '',
    );
    _labTestsCtrl = TextEditingController(text: note?.tests.join(', ') ?? '');
    _adviceCtrl = TextEditingController(text: note?.advice.join('; ') ?? '');
    _followUpCtrl = TextEditingController(
      text: note?.followUp.join(', ') ?? '',
    );
    for (final m in note?.medicines ?? const []) {
      _addRow(
        PrescriptionDrugRow(
          drugName: m.name,
          dosage: m.dosage,
          frequency: m.frequency,
          duration: m.duration,
          instructions: m.instructions,
        ),
      );
    }
    if (_drugs.isEmpty) _addRow(PrescriptionDrugRow());
    for (final c in _headerFields) {
      c.addListener(_changed);
    }
    _baseline = _snapshot;
    _savedSub = widget.medicines.watch().listen(
      (list) => setState(() => _saved = list),
      onError: (Object e) => debugPrint('[SavedMedicines] $e'),
    );
  }

  @override
  void dispose() {
    _savedSub?.cancel();
    for (final d in _drugs) {
      d.dispose();
    }
    _patientPhoneCtrl.dispose();
    for (final c in _headerFields) {
      c.dispose();
    }
    super.dispose();
  }

  /// Back, the scrim, the close button and a drag down all come here when
  /// something written would be lost.
  Future<void> _askDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = ctx.cru;
        return Dialog(
          backgroundColor: c.surface,
          surfaceTintColor: c.surface.withValues(alpha: 0),
          shape: cruShape(
            CruRadius.card,
            side: BorderSide(color: c.cardBorder),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: CruSize.dialog),
            child: Padding(
              padding: const EdgeInsets.all(CruSpace.s24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Discard changes?', style: CruType.title2.tint(c.label)),
                  const SizedBox(height: CruSpace.s24),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: CruSpace.s10,
                    runSpacing: CruSpace.s8,
                    children: [
                      CruButton(
                        label: 'Keep editing',
                        kind: CruButtonKind.secondary,
                        onPressed: () => Navigator.of(ctx).pop(false),
                      ),
                      CruButton(
                        label: 'Discard',
                        onPressed: () => Navigator.of(ctx).pop(true),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.letterheadConfig;
    final c = context.cru;

    final sheet = Container(
      height: MediaQuery.sizeOf(context).height * 0.94,
      decoration: BoxDecoration(
        color: c.canvas,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(CruRadius.card),
        ),
      ),
      child: Column(
        children: [
          // ---- Drag Handle & Top Bar ----
          Container(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s20,
              CruSpace.s12,
              CruSpace.s16,
              CruSpace.s12,
            ),
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(CruRadius.card),
              ),
              border: Border(bottom: BorderSide(color: c.separator)),
            ),
            child: Column(
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: ShapeDecoration(
                      color: c.track,
                      shape: cruShape(CruRadius.full),
                    ),
                  ),
                ),
                const SizedBox(height: CruSpace.s10),
                Row(
                  children: [
                    Container(
                      width: CruSize.iconTile,
                      height: CruSize.iconTile,
                      alignment: Alignment.center,
                      decoration: ShapeDecoration(
                        color: c.inset,
                        shape: cruShape(CruRadius.iconTile),
                      ),
                      child: Icon(
                        PhosphorIconsRegular.pill,
                        color: c.label2,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: CruSpace.s10),
                    Expanded(
                      child: Text(
                        'Generate prescription (Rx)',
                        style: CruType.headline.tint(c.label),
                      ),
                    ),
                    CruIconButton(
                      icon: CruIcons.close,
                      semanticLabel: 'Close',
                      size: CruSize.control,
                      iconSize: 18,
                      onPressed: () => Navigator.maybePop(context),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // ---- Prescription Body & Live Letterhead ----
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(CruSpace.s20),
              children: [
                Text(
                  'AI draft. Review and correct before you use it.',
                  style: CruType.caption.tint(c.label3),
                ),
                const SizedBox(height: CruSpace.s12),
                // ---- Doctor & Clinic Letterhead Banner ----
                _section(
                  c,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (cfg.logoUrl != null &&
                            cfg.logoUrl!.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(right: CruSpace.s14),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(
                                CruRadius.control,
                              ),
                              child: CachedNetworkImage(
                                imageUrl: cfg.logoUrl!,
                                width: 54,
                                height: 54,
                                fit: BoxFit.cover,
                                errorWidget: (context, url, error) => Icon(
                                  PhosphorIconsRegular.hospital,
                                  size: 36,
                                  color: c.label3,
                                ),
                              ),
                            ),
                          )
                        else
                          Container(
                            width: 54,
                            height: 54,
                            margin: const EdgeInsets.only(right: CruSpace.s14),
                            decoration: ShapeDecoration(
                              color: c.inset,
                              shape: cruShape(CruRadius.control),
                            ),
                            child: Icon(
                              PhosphorIconsRegular.hospital,
                              size: 30,
                              color: c.label3,
                            ),
                          ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                cfg.clinicName,
                                style: CruType.headline.tint(c.label),
                              ),
                              const SizedBox(height: CruSpace.s2),
                              Text(
                                '${cfg.doctorName} • ${cfg.qualifications}',
                                style: CruType.subhead.w600.tint(c.label2),
                              ),
                              Text(
                                '${cfg.specialty} | Reg. No: ${cfg.registrationNumber}',
                                style: CruType.caption.tint(c.label3),
                              ),
                              const SizedBox(height: CruSpace.s2),
                              Text(
                                '📍 ${cfg.clinicAddress} • 📞 ${cfg.clinicPhone}',
                                style: CruType.caption.tabular.tint(c.label3),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s16),

                // ---- Patient Info & Vitals Header ----
                _section(
                  c,
                  title: 'Patient & consultation info',
                  trailing: Text(
                    'Rx: $_rxNumber | ${DateFormat('dd MMM yyyy').format(_rxDate)}',
                    style: CruType.caption.w500.tabular.tint(c.label3),
                  ),
                  children: [
                    CruFieldRow(
                      flex: const [3, 2],
                      children: [
                        CruTextField(
                          label: 'Patient name',
                          controller: _patientNameCtrl,
                          icon: CruIcons.user,
                          textCapitalization: TextCapitalization.words,
                        ),
                        CruTextField(
                          label: 'Age / gender',
                          controller: _patientAgeGenderCtrl,
                          tabular: true,
                        ),
                      ],
                    ),
                    CruTextField(
                      label: 'Vitals (BP, pulse, weight, SpO2)',
                      controller: _vitalsCtrl,
                      tabular: true,
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s16),

                // ---- Clinical Complaints & Diagnosis ----
                _section(
                  c,
                  title: 'Clinical findings',
                  children: [
                    CruTextField(
                      label: 'Chief complaints & history',
                      controller: _complaintsCtrl,
                    ),
                    CruTextField(
                      label: 'Diagnosis / impression',
                      controller: _diagnosisCtrl,
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s16),

                // ---- Rx Medications Table ----
                _section(
                  c,
                  title: '℞  Prescribed medications',
                  trailing: CruCapsuleButton(
                    label: 'Add drug',
                    icon: CruIcons.plus,
                    onPressed: _addNewDrug,
                  ),
                  gap: CruSpace.s12,
                  children: [
                    if (_saved.isNotEmpty) _savedStrip(c),
                    ReorderableListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      buildDefaultDragHandles: false,
                      padding: EdgeInsets.zero,
                      itemCount: _drugs.length,
                      proxyDecorator: (child, _, _) => Material(
                        type: MaterialType.transparency,
                        child: child,
                      ),
                      onReorderItem: _reorder,
                      itemBuilder: (context, i) => Padding(
                        key: ObjectKey(_drugs[i]),
                        padding: EdgeInsets.only(
                          top: i == 0 ? 0 : CruSpace.s12,
                        ),
                        child: _buildDrugCard(c, i, _drugs[i]),
                      ),
                    ),
                    if (widget.initialPatient case final p?
                        when kDentalRulesApproval != null)
                      Consumer(
                        builder: (_, ref, _) => ref.watch(isDentistProvider)
                            ? SafetyLine.prescription(
                                patientId: p.id,
                                medicines: [
                                  for (final d in _writtenDrugs) d.drugName,
                                ],
                              )
                            : const SizedBox.shrink(),
                      ),
                  ],
                ),
                const SizedBox(height: CruSpace.s16),

                // ---- Lab Tests, Advice & Follow Up ----
                _section(
                  c,
                  title: 'Advice & investigations',
                  children: [
                    CruTextField(
                      label: 'Lab tests / investigations advised',
                      controller: _labTestsCtrl,
                    ),
                    CruTextField(
                      label: 'Diet & lifestyle advice',
                      controller: _adviceCtrl,
                    ),
                    CruTextField(
                      label: 'Follow-up date / instructions',
                      controller: _followUpCtrl,
                    ),
                  ],
                ),
                const SizedBox(height: CruSpace.s16),

                // ---- Signature & Stamp Area ----
                Container(
                  padding: const EdgeInsets.all(CruSpace.s16),
                  decoration: ShapeDecoration(
                    color: c.inset,
                    shape: cruShape(CruRadius.card),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          cfg.footerDisclaimer,
                          style: CruType.caption.tint(c.label3),
                        ),
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Icon(
                            PhosphorIconsRegular.pencilLine,
                            color: c.label2,
                            size: 24,
                          ),
                          const SizedBox(height: CruSpace.s4),
                          Text(
                            cfg.doctorName,
                            style: CruType.subhead.w600.tint(c.label),
                          ),
                          Text(
                            'Reg: ${cfg.registrationNumber}',
                            style: CruType.micro.tabular.tint(c.label3),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: CruSpace.s24),
              ],
            ),
          ),

          // ---- Bottom Action Toolbar ----
          Container(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s20,
              CruSpace.s14,
              CruSpace.s20,
              CruSpace.s24,
            ),
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(top: BorderSide(color: c.separator)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: 'WhatsApp Rx',
                    icon: CruIcons.whatsapp,
                    kind: CruButtonKind.secondary,
                    large: true,
                    expand: true,
                    onPressed: _busy ? null : _shareRxWhatsApp,
                  ),
                ),
                const SizedBox(width: CruSpace.s12),
                Expanded(
                  child: CruButton(
                    label: 'Save & print Rx',
                    icon: CruIcons.fileText,
                    large: true,
                    expand: true,
                    onPressed: _busy ? null : _generateAndSavePrescription,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );

    // The sheet's own drag would close it without asking, so this takes the
    // drag first and goes through the same check as back and the scrim.
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askDiscard();
      },
      child: KeyboardInset(
        child: GestureDetector(
          onVerticalDragStart: (_) => _dragged = 0,
          onVerticalDragUpdate: (d) => _dragged += d.delta.dy,
          onVerticalDragEnd: (d) {
            if (_dragged > 80 || (d.primaryVelocity ?? 0) > 500) {
              Navigator.maybePop(context);
            }
          },
          child: sheet,
        ),
      ),
    );
  }

  void _addNewDrug() {
    setState(() => _addRow(PrescriptionDrugRow()));
  }

  void _reorder(int from, int to) {
    setState(() {
      final row = _drugs.removeAt(from);
      _drugs.insert(to, row);
    });
  }

  void _removeRow(PrescriptionDrugRow row) {
    setState(() => _drugs.remove(row));
    // After the frame: its fields are still on screen until then.
    WidgetsBinding.instance.addPostFrameCallback((_) => row.dispose());
  }

  /// One tap on a saved medicine: the first blank row, else a new one.
  void _addSaved(SavedMedicine m) {
    setState(() {
      final row =
          _drugs.where((d) => d.isBlank).firstOrNull ??
          _addRow(PrescriptionDrugRow());
      row.fill(m);
    });
  }

  Future<void> _confirmRemoveSaved(SavedMedicine m) async {
    final remove = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove ${m.name} from your medicines?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (remove == true) widget.medicines.remove(m.key);
  }

  Widget _savedChip(SavedMedicine m, VoidCallback onPressed) => GestureDetector(
    onLongPress: () => _confirmRemoveSaved(m),
    child: CruCapsuleButton(
      label: m.name,
      semanticLabel: 'Add ${m.name}. Hold to remove.',
      onPressed: onPressed,
    ),
  );

  Widget _savedStrip(CruColors c) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Your medicines', style: CruType.caption.tint(c.label3)),
      const SizedBox(height: CruSpace.s4),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final m in _saved.take(12))
              Padding(
                padding: const EdgeInsets.only(right: CruSpace.s8),
                child: _savedChip(m, () => _addSaved(m)),
              ),
          ],
        ),
      ),
    ],
  );

  /// What can be tapped under a row for the field being typed in. Part of the
  /// field's tap region, so tapping one keeps the field focused.
  Widget? _suggestions(PrescriptionDrugRow drug) {
    List<Widget> choices(TextEditingController into, List<String> values) => [
      for (final v in values)
        CruCapsuleButton(
          label: v,
          kind: CruCapsuleKind.surface,
          onPressed: () => into.text = v,
        ),
    ];
    var chips = const <Widget>[];
    if (drug.nameFocus.hasFocus) {
      final typed = SavedMedicine.keyOf(drug.drugName);
      if (typed.isNotEmpty) {
        chips = [
          for (final m
              in _saved
                  .where((m) => m.key != typed && m.key.contains(typed))
                  .take(4))
            _savedChip(m, () => drug.fill(m)),
        ];
      }
    } else if (drug.freqFocus.hasFocus) {
      chips = choices(drug.freq, const [
        '1-0-1',
        '1-1-1',
        '1-0-0',
        '0-0-1',
        'SOS',
      ]);
    } else if (drug.daysFocus.hasFocus) {
      chips = choices(drug.days, const [
        '3 days',
        '5 days',
        '7 days',
        '10 days',
      ]);
    } else if (drug.timingFocus.hasFocus) {
      chips = choices(drug.timing, const [
        'Before food',
        'After food',
        'At bedtime',
      ]);
    }
    if (chips.isEmpty) return null;
    return TextFieldTapRegion(
      child: Padding(
        padding: const EdgeInsets.only(top: CruSpace.s8, right: CruSpace.s8),
        child: Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: chips,
        ),
      ),
    );
  }

  /// A surface card (radius 24) with an optional title row.
  Widget _section(
    CruColors c, {
    String? title,
    Widget? trailing,
    double gap = CruSpace.s16,
    required List<Widget> children,
  }) {
    return Container(
      padding: const EdgeInsets.all(CruSpace.s16),
      decoration: ShapeDecoration(
        color: c.surface,
        shape: cruShape(CruRadius.card, side: BorderSide(color: c.cardBorder)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title != null) ...[
            Row(
              children: [
                Expanded(
                  child: Text(title, style: CruType.callout.tint(c.label)),
                ),
                ?trailing,
              ],
            ),
            SizedBox(height: gap),
          ],
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) SizedBox(height: gap),
            children[i],
          ],
        ],
      ),
    );
  }

  /// One drug: an inset panel (radius 12) of borderless fields — name and
  /// dosage, then frequency, duration and timing.
  Widget _buildDrugCard(CruColors c, int idx, PrescriptionDrugRow drug) {
    final input = CruType.input.tint(c.label);
    InputDecoration cell(String label) => InputDecoration(
      labelText: label,
      isDense: true,
      filled: false,
      border: InputBorder.none,
      contentPadding: const EdgeInsets.symmetric(vertical: CruSpace.s4),
    );
    return Container(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s4,
        CruSpace.s8,
        CruSpace.s4,
        CruSpace.s8,
      ),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.control),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (_drugs.length > 1)
                ReorderableDragStartListener(
                  index: idx,
                  child: Semantics(
                    label: 'Drag to reorder',
                    child: Padding(
                      padding: const EdgeInsets.all(CruSpace.s8),
                      child: Icon(
                        PhosphorIconsRegular.dotsSixVertical,
                        color: c.label3,
                        size: 18,
                      ),
                    ),
                  ),
                )
              else
                const SizedBox(width: CruSpace.s8),
              Expanded(
                flex: 3,
                child: TextFormField(
                  controller: drug.name,
                  focusNode: drug.nameFocus,
                  style: input.w600,
                  decoration: cell('Drug name (Tab / Cap / Syp)'),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              Expanded(
                flex: 1,
                child: TextFormField(
                  controller: drug.dose,
                  style: input.tabular,
                  decoration: cell('Dosage'),
                ),
              ),
              if (_drugs.length > 1)
                IconButton(
                  tooltip: 'Remove drug',
                  icon: Icon(
                    PhosphorIconsRegular.trash,
                    color: c.label3,
                    size: 18,
                  ),
                  onPressed: () => _removeRow(drug),
                )
              else
                const SizedBox(width: CruSpace.s8),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(
              left: CruSpace.s8,
              top: CruSpace.s6,
              bottom: CruSpace.s6,
              right: CruSpace.s8,
            ),
            child: Divider(height: 1, thickness: 1, color: c.separator),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s8),
            child: Row(
              children: [
                Expanded(
                  child: TextFormField(
                    controller: drug.freq,
                    focusNode: drug.freqFocus,
                    style: input.tabular,
                    decoration: cell('Frequency (e.g. 1-0-1)'),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: TextFormField(
                    controller: drug.days,
                    focusNode: drug.daysFocus,
                    style: input.tabular,
                    decoration: cell('Duration (e.g. 5 Days)'),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: TextFormField(
                    controller: drug.timing,
                    focusNode: drug.timingFocus,
                    style: input,
                    decoration: cell('Timing (After Food)'),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: CruSpace.s8),
            child: _suggestions(drug) ?? const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }

  /// The prescription as written now, under this sheet's one number.
  Future<PdfPrescriptionDocumentData> _document() async {
    final by = widget.services.doctor(widget.initialVisit);
    final String docNum;
    try {
      docNum = await (_number ??= widget.services.nextNumber(_rxDate));
    } catch (_) {
      _number = null; // ask again next time
      rethrow;
    }
    if (mounted) setState(() => _rxNumber = docNum);

    return PdfPrescriptionDocumentData(
      patient: PdfPatientSnapshot(
        patientId: widget.initialPatient?.id,
        fullName: _patientNameCtrl.text.trim().isNotEmpty
            ? _patientNameCtrl.text.trim()
            : 'Patient',
        phone: _patientPhoneCtrl.text.trim().isNotEmpty
            ? _patientPhoneCtrl.text.trim()
            : null,
        ageGender: _patientAgeGenderCtrl.text.trim().isNotEmpty
            ? _patientAgeGenderCtrl.text.trim()
            : null,
      ),
      documentNumber: docNum,
      documentDate: _rxDate,
      vitals: _vitalsCtrl.text.trim(),
      complaints: _complaintsCtrl.text.trim(),
      diagnosis: _diagnosisCtrl.text.trim(),
      medications: [
        for (final d in _writtenDrugs)
          PdfPrescriptionMedication(
            drugName: d.drugName,
            dosage: d.dosage,
            frequency: d.frequency,
            duration: d.duration,
            instructions: d.instructions,
          ),
      ],
      labTests: _labTestsCtrl.text.trim(),
      advice: _adviceCtrl.text.trim(),
      followUp: _followUpCtrl.text.trim(),
      letterheadConfig: widget.letterheadConfig,
      issuingDoctorUid: by.issuer,
      signedByUid: by.signer,
    );
  }

  /// Every written medicine is kept for next time, with its latest details.
  void _rememberMedicines() {
    for (final d in _writtenDrugs) {
      final medicine = SavedMedicine(
        name: d.drugName,
        dosage: d.dosage,
        frequency: d.frequency,
        duration: d.duration,
        instructions: d.instructions,
      );
      widget.medicines.remember(medicine, countUse: _counted.add(medicine.key));
    }
  }

  void _say(ScaffoldMessengerState messenger, String text) =>
      messenger.showIsland(SnackBar(content: Text(text)));

  Future<void> _generateAndSavePrescription() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final PdfPrescriptionDocumentData data;
    try {
      data = await _document();
    } catch (e) {
      debugPrint('[Prescription] could not save: $e');
      _say(messenger, "Couldn't save the prescription. Try again.");
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    _rememberMedicines();
    Navigator.pop(context);
    await MedicalPdfPreviewScreen.open(context, documentData: data);
  }

  Future<void> _shareRxWhatsApp() async {
    if (_busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final cfg = widget.letterheadConfig;
    try {
      final data = await _document();
      final written = _snapshot;
      final bytes = await widget.services.render(data);
      await widget.services.store(data, bytes);
      _rememberMedicines();
      _baseline = written;
      if (WhatsAppTemplateService.normalizePhone(data.patient.phone) == null) {
        _say(
          messenger,
          'Saved. Add a mobile number for this patient to send on WhatsApp.',
        );
        return;
      }
      final said = await widget.services.sendWhatsApp(
        data,
        bytes,
        documentWhatsAppSummary(
          data,
          clinic: cfg.clinicName,
          docName: cfg.doctorName,
          clinicPhone: cfg.clinicPhone,
        ),
      );
      if (said != null) _say(messenger, said);
    } catch (e) {
      debugPrint('[Prescription] could not save: $e');
      _say(messenger, "Couldn't save the prescription. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
