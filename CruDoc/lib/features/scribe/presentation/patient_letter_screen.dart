import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/pdf/data/doc_numbering.dart';
import 'package:doctor_management_app/core/pdf/models/pdf_document_models.dart';
import 'package:doctor_management_app/core/pdf/presentation/medical_pdf_preview_screen.dart';
import 'package:doctor_management_app/core/pdf/render/doc_context_builder.dart';
import 'package:doctor_management_app/core/pdf/templates/doc_template.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/ai_consent_prompt.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart'
    show showCruConfirm;
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/messaging/data/providers/gmail_auth_providers.dart';
import 'package:doctor_management_app/features/messaging/data/services/gmail_send_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/presentation/patient_actions.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/domain/patient_letter.dart';
import 'package:doctor_management_app/features/scribe/services/scribe_rewrite_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The letter to the patient about one confirmed session note. The doctor
/// reads it, changes what they like and approves it; only then can it be
/// sent, and only by them. Nothing is kept or sent by itself.
class PatientLetterScreen extends ConsumerStatefulWidget {
  const PatientLetterScreen({
    super.key,
    required this.note,
    required this.patient,
  });

  final ConsultationNote note;
  final Patient patient;

  @override
  ConsumerState<PatientLetterScreen> createState() =>
      _PatientLetterScreenState();
}

class _PatientLetterScreenState extends ConsumerState<PatientLetterScreen> {
  final _text = TextEditingController();

  bool _writing = true;
  bool _byAi = false;
  bool _approved = false;
  bool _sending = false;

  /// Why the letter wasn't drafted by AI.
  String? _why;

  /// What the doctor should check before approving.
  List<String> _check = const [];

  /// The letter as it was first written, and whether it has gone out since it
  /// was last changed: a changed letter is not thrown away without asking.
  String _drafted = '';
  bool _sent = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _write());
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<DateTime?> _nextVisit() async {
    List<Visit>? visits = ref.read(allVisitsProvider).value;
    if (visits == null) {
      try {
        visits = await ref
            .read(allVisitsProvider.future)
            .timeout(const Duration(milliseconds: 500));
      } catch (_) {
        visits = const <Visit>[];
      }
    }
    final now = DateTime.now();
    DateTime? next;
    final note = widget.note;
    for (final v in visits) {
      // The visit happening now is not the next one.
      if (v.id == note.visitId ||
          (note.visitId.isEmpty &&
              DateUtils.isSameDay(v.scheduledStart, note.createdAt)) ||
          v.patientId != widget.patient.id ||
          v.isDeleted ||
          v.status != VisitStatus.scheduled ||
          !v.scheduledStart.isAfter(now)) {
        continue;
      }
      if (next == null || v.scheduledStart.isBefore(next)) {
        next = v.scheduledStart;
      }
    }
    return next;
  }

  Future<void> _write() async {
    if (widget.note.needsReview) {
      setState(() {
        _writing = false;
        _why = 'Confirm this session note before writing a letter to the patient.';
      });
      return;
    }
    var parts = letterPartsOf(widget.note);
    var byAi = false;
    String? why;
    if (parts.hasAiWork) {
      await askAiConsentOnce(context);
      if (!mounted) return;
      try {
        final p = widget.patient;
        final plain = await ref
            .read(scribeRewriteServiceProvider)
            .plainLetter(
              parts,
              patientNames: [p.fullName],
              patientContacts: [
                p.phone,
                p.email,
                if (p.address.trim().isNotEmpty) p.address,
              ],
            );
        byAi =
            !identical(plain.found, parts.found) ||
            !identical(plain.done, parts.done) ||
            !identical(plain.home, parts.home);
        parts = plain;
      } on AiKeptOnDevice {
        why =
            'Not sent to AI, as a name may be written another way. This is '
            'your note’s own wording.';
      } on AiConsentRequired {
        why = 'AI is off, so this is your note’s own wording.';
      } catch (e) {
        debugPrint('[PatientLetter] written on the device: $e');
        why = 'AI couldn’t be reached, so this is your note’s own wording.';
      }
    } else if (parts.isEmpty) {
      why =
          'The note has no findings, treatment, medicines or advice to put '
          'in the letter.';
    }
    // The doctor may have left while the AI was writing.
    if (!mounted) return;
    final nextVisit = await _nextVisit();
    if (!mounted) return;
    final identity = ref.read(doctorIdentityProvider);
    _text.text = composeLetter(
      parts: parts,
      patientName: widget.patient.fullName,
      visitDate: widget.note.createdAt,
      nextVisit: nextVisit,
      // An older note's date field; once it has text, the text counts.
      followUpDate: widget.note.notes.trim().isEmpty
          ? widget.note.followUpDate
          : null,
      doctor: identity.fullName ?? '',
      clinic: identity.clinicName ?? '',
    );
    _drafted = _text.text;
    setState(() {
      _writing = false;
      _byAi = byAi;
      _why = why;
      _check = [
        if (parts.leftOut.isNotEmpty)
          'Not in this letter: ${parts.leftOut.join(', ')}.',
        if (parts.keptAsWritten.isNotEmpty)
          'In your note’s words, as the AI changed a detail: '
              '${parts.keptAsWritten.join(', ')}.',
      ];
    });
  }

  Future<void> _leave() async {
    final discard = await showCruConfirm(
      context,
      title: 'Discard your changes?',
      message: 'The letter is not saved.',
      cancelLabel: 'Keep editing',
      confirmLabel: 'Discard',
      destructive: true,
    );
    if (discard && mounted) Navigator.of(context).pop();
  }

  String get _subject {
    final clinic = ref.read(doctorIdentityProvider).clinicName?.trim() ?? '';
    return clinic.isEmpty ? 'Your visit' : 'Your visit to $clinic';
  }

  void _say(String message) => ScaffoldMessenger.maybeOf(
    context,
  )?.showSnackBar(SnackBar(content: Text(message)));

  Future<void> _email() async {
    final to = widget.patient.email.trim();
    final gmail = ref.read(gmailAuthServiceProvider);
    final body = _text.text.trim();
    // Read now: the screen may be closed by the time it is used.
    final subject = _subject;
    setState(() => _sending = true);
    try {
      if (gmail.isConnected ||
          (await gmail.restoreSession() && gmail.isConnected)) {
        await GmailSendService(
          authService: gmail,
        ).sendEmail(to: to, subject: subject, body: body, isHtml: false);
        _sent = true;
        if (mounted) _say('Emailed to $to');
      } else {
        // No Gmail connected: their own mail app, ready to send.
        final opened = await launchUrl(
          Uri(
            scheme: 'mailto',
            path: to,
            query:
                'subject=${Uri.encodeComponent(subject)}'
                '&body=${Uri.encodeComponent(body)}',
          ),
        );
        if (opened) _sent = true;
        if (!opened && mounted) _say("Couldn't open an email app.");
      }
    } catch (e) {
      debugPrint('[PatientLetter] email failed: $e');
      if (mounted) _say("Couldn't send the email. Try again.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// On the clinic's letterhead, where it can be printed or shared.
  Future<void> _pdf() async {
    // What was approved, whatever happens while the number is fetched.
    final body = _text.text.trim();
    setState(() => _sending = true);
    try {
      final now = DateTime.now();
      final number = await DocNumbering.next(DocKind.report, now);
      final issuing = defaultIssuingDoctorUid();
      if (!mounted) return;
      final p = widget.patient;
      await MedicalPdfPreviewScreen.open(
        context,
        documentData: PdfMedicalReportDocumentData(
          patient: PdfPatientSnapshot(
            fullName: p.fullName,
            phone: p.phone,
            email: p.email,
            patientId: p.id,
          ),
          documentNumber: number,
          documentDate: now,
          reportTitle: 'Visit letter',
          issuingDoctorUid: issuing,
          signedByUid: docSignerFor(issuing),
          sections: [PdfReportSection(title: '', content: body)],
        ),
      );
      _sent = true;
    } catch (e) {
      debugPrint('[PatientLetter] pdf failed: $e');
      if (mounted) _say("Couldn't make the PDF. Try again.");
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final canEdit =
        !widget.note.needsReview &&
        ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    // Kept loaded so the next visit is known when the letter is written.
    ref.watch(allVisitsProvider);
    final p = widget.patient;
    final hasPhone = p.phone.trim().isNotEmpty;
    final hasEmail = p.email.trim().isNotEmpty;
    final ready = !_writing && !_sending && canEdit;

    final page = Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CruSpace.s4,
                    CruSpace.s8,
                    CruSpace.s16,
                    CruSpace.s4,
                  ),
                  child: Row(
                    children: [
                      CruIconButton(
                        icon: CruIcons.chevronLeft,
                        semanticLabel: 'Back',
                        onPressed: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: CruSpace.s4),
                      Expanded(
                        child: Text(
                          'Letter to ${p.fullName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CruType.title.tint(c.label),
                        ),
                      ),
                      if (_byAi && !_approved)
                        CruPill(
                          text: 'AI draft',
                          icon: CruIcons.sparkle,
                          background: c.aiTint,
                          foreground: c.ai,
                        ),
                      if (_approved)
                        CruPill(
                          text: 'Approved',
                          icon: CruIcons.check,
                          background: c.greenTint,
                          foreground: c.greenText,
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: _writing
                      ? const Center(child: CircularProgressIndicator())
                      : ListView(
                          padding: const EdgeInsets.all(CruSpace.s16),
                          children: [
                            for (final line in [?_why, ..._check]) ...[
                              Text(
                                line,
                                style: CruType.subhead.tint(c.amberText),
                              ),
                              const SizedBox(height: CruSpace.s12),
                            ],
                            CruTextField(
                              label: 'Letter',
                              controller: _text,
                              maxLines: 22,
                              keyboardType: TextInputType.multiline,
                              textCapitalization: TextCapitalization.sentences,
                              enabled: canEdit && !_sending,
                              // A changed letter is read again.
                              onChanged: (_) => setState(() {
                                _approved = false;
                                _sent = false;
                              }),
                            ),
                          ],
                        ),
                ),
                if (canEdit)
                  Padding(
                    padding: const EdgeInsets.all(CruSpace.s16),
                    child: !_approved
                        ? CruButton(
                            label: 'Approve letter',
                            icon: CruIcons.check,
                            large: true,
                            expand: true,
                            onPressed: ready && _text.text.trim().isNotEmpty
                                ? () => setState(() => _approved = true)
                                : null,
                          )
                        : Wrap(
                            alignment: WrapAlignment.end,
                            spacing: CruSpace.s8,
                            runSpacing: CruSpace.s8,
                            children: [
                              if (hasEmail)
                                CruButton(
                                  label: 'Email',
                                  kind: CruButtonKind.inset,
                                  large: true,
                                  onPressed: ready ? _email : null,
                                ),
                              CruButton(
                                label: 'Print or PDF',
                                kind: hasPhone
                                    ? CruButtonKind.inset
                                    : CruButtonKind.primary,
                                large: true,
                                onPressed: ready ? _pdf : null,
                              ),
                              if (hasPhone)
                                CruButton(
                                  label: 'WhatsApp',
                                  large: true,
                                  onPressed: ready
                                      ? () {
                                          setState(() => _sent = true);
                                          PatientActions.whatsApp(
                                            context,
                                            p,
                                            message: _text.text.trim(),
                                          );
                                        }
                                      : null,
                                ),
                            ],
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    return PopScope(
      canPop: _writing || _sent || _text.text == _drafted,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: page,
    );
  }
}
