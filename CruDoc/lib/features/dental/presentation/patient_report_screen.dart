import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';

import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/pdf/render/doc_context_builder.dart';
import 'package:doctor_management_app/core/pdf/services/whatsapp_document_share.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/presentation/widgets/skeleton.dart';
import 'package:doctor_management_app/features/dental/data/patient_report_pdf.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_page.dart';
import 'package:doctor_management_app/features/dental/domain/patient_report_words.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_anatomy.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/chart/tooth_pictures.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/patient_report_provider.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Opens the patient's own report, for the dentist to check and hand over.
Future<void> showPatientReport(BuildContext context, Patient patient) async {
  if (cruIsPhone(context)) {
    pushMobile(
      context,
      MobileHostPage(
        backLabel: 'Chart',
        child: PatientReportView(patient: patient, page: true),
      ),
    );
    return;
  }
  await showDialog<void>(
    context: context,
    builder: (_) => PatientReportView(patient: patient),
  );
}

/// What the clinic's own documents say about who sent them.
Future<ReportSender> _sender(PdfMedicalDocumentData data) async {
  final template = await DocRepository.instance.resolveTemplate(
    data.kind,
    issuingDoctorUid: data.issuingDoctorUid,
  );
  final context = await buildDocContext(data: data, template: template);
  return ReportSender(
    clinic: context.clinic.name,
    address: context.clinic.address,
    phone: context.clinic.phone,
    doctor: context.doctor?.name ?? '',
    logo: context.images.logo,
    style: template.style,
  );
}

/// The longest a reworded part can be, so a block always fits on a page.
const _maxPart = 400;

class PatientReportView extends ConsumerStatefulWidget {
  const PatientReportView({
    super.key,
    required this.patient,
    this.page = false,
    this.senderOf = _sender,
  });

  final Patient patient;

  /// A page on the phone; a dialog otherwise.
  final bool page;
  final Future<ReportSender> Function(PdfMedicalDocumentData data) senderOf;

  @override
  ConsumerState<PatientReportView> createState() => _PatientReportViewState();
}

class _PatientReportViewState extends ConsumerState<PatientReportView> {
  final _note = TextEditingController();
  var _language = ReportLanguage.english;
  var _costs = true;
  var _busy = false;
  final _hidden = <String>{};

  /// The dentist's wording, kept apart for each language.
  final _edits = <ReportLanguage, Map<String, ReportText>>{};

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  ReportPage _layout(List<ReportItem> items, {bool all = false}) =>
      layoutReport(
        items,
        language: _language,
        numbering: ref.read(toothNumberingProvider).value ?? ToothNumbering.fdi,
        hidden: all ? const {} : _hidden,
        edits: _edits[_language] ?? const {},
        costs: _costs,
        note: _note.text,
      );

  Future<void> _make(
    List<ReportItem> items,
    Future<String?> Function(
      PdfMedicalDocumentData data,
      Uint8List bytes,
      ReportSender sender,
    )
    then,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    final p = widget.patient;
    final now = DateTime.now();
    String? said;
    try {
      final data = PdfMedicalReportDocumentData(
        reportTitle: 'Patient report',
        patient: PdfPatientSnapshot(fullName: p.fullName, phone: p.phone),
        // Only names the file; the page itself is a copy and has no number.
        documentNumber: 'patient-${DateFormat('yyyyMMdd-HHmmss').format(now)}',
        documentDate: now,
        issuingDoctorUid: defaultIssuingDoctorUid(),
        sections: const [],
      );
      final sender = await widget.senderOf(data);
      final bytes = await buildPatientReportPdf(
        page: _layout(items),
        patientName: p.fullName,
        date: now,
        sender: sender,
      );
      said = await then(data, bytes, sender);
    } catch (e) {
      debugPrint('[Patient report] $e');
      said = "Couldn't make the report. Try again.";
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (said != null) recToast(context, said);
  }

  void _print(List<ReportItem> items) => _make(items, (data, bytes, _) async {
    await Printing.layoutPdf(name: data.fileName, onLayout: (_) => bytes);
    return null;
  });

  void _send(List<ReportItem> items) => _make(
    items,
    (data, bytes, sender) => shareDocumentOnWhatsApp(
      data,
      bytes,
      _language.words.message(widget.patient.fullName, sender.clinic),
    ),
  );

  Future<void> _reword(ReportCard card) async {
    final text = await showDialog<ReportText>(
      context: context,
      builder: (_) => _RewordDialog(card: card, words: _language.words),
    );
    if (text == null || !mounted) return;
    setState(() => (_edits[_language] ??= {})[card.id] = text);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    ref.watch(toothNumberingProvider);
    final report = ref.watch(patientReportProvider(widget.patient.id));
    final items = report.value;
    final ready = items != null && items.isNotEmpty;
    final shown = ready ? _layout(items).cards.length : 0;
    final can = !_busy && shown > 0;

    final languages = CruSegmentedControl<ReportLanguage>(
      segments: [for (final l in ReportLanguage.values) CruSegment(l, l.label)],
      selected: _language,
      onChanged: (l) => setState(() => _language = l),
      semanticLabel: 'Report language',
      expand: true,
    );

    final Widget body;
    if (items == null) {
      body = report.hasError
          ? Padding(
              padding: const EdgeInsets.all(CruSpace.s24),
              child: Text(
                "Couldn't load the chart. Close this and try again.",
                textAlign: TextAlign.center,
                style: CruType.subhead.tint(c.label2),
              ),
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                languages,
                const SizedBox(height: CruSpace.s16),
                const _LoadingCard(),
                const SizedBox(height: CruSpace.cardGap),
                const _LoadingCard(),
              ],
            );
    } else if (items.isEmpty) {
      body = Padding(
        padding: const EdgeInsets.all(CruSpace.s24),
        child: Text(
          'Nothing to report yet. Mark a finding on the tooth chart or add a '
          'treatment to the plan first.',
          textAlign: TextAlign.center,
          style: CruType.subhead.tint(c.label2),
        ),
      );
    } else {
      final all = _layout(items, all: true);
      final page = _layout(items);
      final cards = {for (final card in page.cards) card.id: card};
      final priced = items.any((i) => i.work.any((w) => w.price > 0));
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          languages,
          const SizedBox(height: CruSpace.s16),
          for (final card in all.cards) ...[
            _CardView(
              // A left-out block keeps its place, so it can be put back.
              card: cards[card.id] ?? card,
              words: _language.words,
              included: cards.containsKey(card.id),
              onIncluded: (on) => setState(
                () => on ? _hidden.remove(card.id) : _hidden.add(card.id),
              ),
              onReword: () => _reword(card),
            ),
            const SizedBox(height: CruSpace.cardGap),
          ],
          if (page.total != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s16,
                CruSpace.s4,
                CruSpace.s16,
                CruSpace.s8,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _language.words.total,
                      style: CruType.headline.tint(c.label),
                    ),
                  ),
                  Text(
                    page.total!,
                    style: CruType.headline.tabular.tint(c.label),
                  ),
                ],
              ),
            ),
          if (page.unpriced)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s16,
                0,
                CruSpace.s16,
                CruSpace.s8,
              ),
              child: Text(
                _language.words.unpriced,
                style: CruType.caption.tint(c.label2),
              ),
            ),
          if (priced)
            CruSwitchRow(
              title: 'Show costs',
              value: _costs,
              onChanged: (on) => setState(() => _costs = on),
            ),
          const SizedBox(height: CruSpace.s8),
          CruTextField(
            label: 'Your note to the patient',
            controller: _note,
            optional: true,
            hint: 'Printed as you write it',
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            inputFormatters: [LengthLimitingTextInputFormatter(_maxPart)],
            showValid: false,
          ),
        ],
      );
    }

    final actions = Row(
      children: [
        Expanded(
          child: CruButton(
            label: 'Print',
            kind: CruButtonKind.secondary,
            expand: true,
            onPressed: can ? () => _print(items!) : null,
          ),
        ),
        const SizedBox(width: CruSpace.s12),
        Expanded(
          child: CruButton(
            label: _busy ? 'Making…' : 'Send on WhatsApp',
            expand: true,
            onPressed: can ? () => _send(items!) : null,
          ),
        ),
      ],
    );
    const title = 'Patient report';
    const hint = 'Check the wording before you give it to the patient';

    if (!widget.page) {
      return DentalPanelDialog(
        title: title,
        subtitle: ready ? hint : widget.patient.fullName,
        width: CruSize.formDialog,
        body: Padding(padding: const EdgeInsets.all(CruSpace.s8), child: body),
        footer: ready ? actions : null,
      );
    }
    return ListView(
      padding: EdgeInsets.fromLTRB(
        MobileMetrics.gutter,
        0,
        MobileMetrics.gutter,
        MediaQuery.paddingOf(context).bottom + CruSpace.s24,
      ),
      children: [
        Semantics(
          header: true,
          child: Text(title, style: CruType.title2.tint(mobileInk(context))),
        ),
        if (ready) ...[
          const SizedBox(height: CruSpace.s2),
          Text(hint, style: CruType.subhead.tint(mobileInk(context))),
        ],
        const SizedBox(height: CruSpace.s16),
        body,
        if (ready) ...[const SizedBox(height: CruSpace.s20), actions],
      ],
    );
  }
}

/// Inside a card's [CruSpace.s16] padding, so the corners stay concentric.
const _pictureRadius = CruRadius.card - CruSpace.s16;

/// A block while the chart loads, laid out as [_CardView] is.
class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) => CruCard(
    padding: const EdgeInsets.all(CruSpace.s16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Container(
              width: CruSize.largeTile,
              height: CruSize.largeTile,
              decoration: ShapeDecoration(
                color: context.cru.inset,
                shape: cruShape(_pictureRadius),
              ),
            ),
            const SizedBox(width: CruSpace.s12),
            const Expanded(child: SkeletonBox(height: CruSpace.s16)),
          ],
        ),
        // A label and its line, for each part and the cost.
        for (var i = 0; i < 4; i++) ...const [
          SizedBox(height: CruSpace.s12),
          Align(
            alignment: Alignment.centerLeft,
            child: SkeletonBox(width: CruSize.timeColumn, height: CruSpace.s10),
          ),
          SizedBox(height: CruSpace.s6),
          SkeletonBox(height: CruSpace.s14),
        ],
        const SizedBox(height: CruSpace.s12 + CruSize.capsule),
      ],
    ),
  );
}

/// One block as the patient will read it, with a switch to leave it out.
class _CardView extends StatelessWidget {
  const _CardView({
    required this.card,
    required this.words,
    required this.included,
    required this.onIncluded,
    required this.onReword,
  });

  final ReportCard card;
  final ReportWords words;
  final bool included;
  final ValueChanged<bool> onIncluded;
  final VoidCallback onReword;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final tooth = card.tooth;
    final spec = tooth == null ? null : ToothSpec.of(tooth);

    Widget part(String label, String text) => Padding(
      padding: const EdgeInsets.only(top: CruSpace.s8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: CruType.caption.tint(c.label2)),
          Text(text, style: CruType.subhead.tabular.tint(c.label)),
        ],
      ),
    );

    return CruCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (spec != null) ...[
                SizedBox.square(
                  dimension: CruSize.largeTile,
                  child: ClipPath(
                    clipper: ShapeBorderClipper(
                      shape: cruShape(_pictureRadius),
                    ),
                    child: ToothPicture(
                      ToothPictures.card(
                        spec,
                        condition: card.condition,
                        treatment: card.treatment,
                      ),
                      mirrored: ToothPictures.source(spec).$2,
                    ),
                  ),
                ),
                const SizedBox(width: CruSpace.s12),
              ],
              Expanded(
                child: Text(
                  card.title,
                  style: CruType.headline.tabular.tint(
                    included ? c.label : c.label2,
                  ),
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              Semantics(
                toggled: included,
                child: CruPressable(
                  onTap: () => onIncluded(!included),
                  semanticLabel: 'Include ${card.title}',
                  builder: (_, hovered) =>
                      CruSwitch(value: included, hovered: hovered),
                ),
              ),
            ],
          ),
          if (included) ...[
            if (card.text.found.isNotEmpty) part(words.found, card.text.found),
            if (card.text.suggest.isNotEmpty)
              part(words.suggest, card.text.suggest),
            if (card.text.wait.isNotEmpty) part(words.wait, card.text.wait),
            if (card.costs.isNotEmpty) ...[
              const SizedBox(height: CruSpace.s8),
              Text(words.cost, style: CruType.caption.tint(c.label2)),
              for (final line in card.costs)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        line.name,
                        style: CruType.subhead.tabular.tint(c.label),
                      ),
                    ),
                    const SizedBox(width: CruSpace.s12),
                    Text(
                      line.amount ?? words.countedAbove,
                      style: CruType.subhead.tabular.tint(
                        line.amount == null ? c.label2 : c.label,
                      ),
                    ),
                  ],
                ),
            ],
            const SizedBox(height: CruSpace.s12),
            Align(
              alignment: Alignment.centerLeft,
              child: CruCapsuleButton(
                label: 'Edit wording',
                semanticLabel: 'Edit wording for ${card.title}',
                onPressed: onReword,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _RewordDialog extends StatefulWidget {
  const _RewordDialog({required this.card, required this.words});

  final ReportCard card;
  final ReportWords words;

  @override
  State<_RewordDialog> createState() => _RewordDialogState();
}

class _RewordDialogState extends State<_RewordDialog> {
  late final _found = TextEditingController(text: widget.card.text.found);
  late final _suggest = TextEditingController(text: widget.card.text.suggest);
  late final _wait = TextEditingController(text: widget.card.text.wait);

  @override
  void dispose() {
    _found.dispose();
    _suggest.dispose();
    _wait.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget field(String label, TextEditingController controller) =>
        CruTextField(
          label: label,
          controller: controller,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          inputFormatters: [LengthLimitingTextInputFormatter(_maxPart)],
          showValid: false,
        );
    return CruFormDialog(
      title: 'Edit wording',
      subtitle: widget.card.title,
      submitLabel: 'Save',
      footerHint: 'Leave a part empty to take it out',
      onSubmit: () => Navigator.of(context).pop<ReportText>((
        found: _found.text.trim(),
        suggest: _suggest.text.trim(),
        wait: _wait.text.trim(),
      )),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          field(widget.words.found, _found),
          const SizedBox(height: CruSpace.s16),
          field(widget.words.suggest, _suggest),
          const SizedBox(height: CruSpace.s16),
          field(widget.words.wait, _wait),
        ],
      ),
    );
  }
}
