import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/presentation/patient_picker_dialog.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_session_note_reader.dart';
import 'package:doctor_management_app/features/scan/data/scan_capture.dart';
import 'package:doctor_management_app/features/scan/presentation/scan_flow.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/scribe/data/providers/scribe_providers.dart';
import 'package:doctor_management_app/features/scribe/presentation/session_note_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// A doctor's short session note (vitals, symptoms, what they found and
/// gave), photographed or picked from photos and read by Sarvam Document AI
/// into a structured record with a plain-English explanation. Saving files
/// the pages with the patient and opens the note for review: it joins the
/// record only when a clinician adds it there.
class ScanSessionNotePage extends ConsumerStatefulWidget {
  const ScanSessionNotePage({super.key, required this.pages, this.reader});

  final List<ScannedPage> pages;

  /// Tests stand in for Sarvam here.
  final SarvamSessionNoteReader? reader;

  @override
  ConsumerState<ScanSessionNotePage> createState() =>
      _ScanSessionNotePageState();
}

class _ScanSessionNotePageState extends ConsumerState<ScanSessionNotePage> {
  late final SarvamSessionNoteReader _reader =
      widget.reader ?? SarvamSessionNoteReader();

  SessionNoteScan? _note;
  String? _error;
  bool _saving = false;
  bool _showWritten = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_read()));
  }

  /// Asks once per device before pages go to Sarvam, a paid service.
  Future<bool> _allowed() async {
    if (await SarvamConsent.granted) return true;
    if (!mounted) return false;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Read this note with Sarvam AI?'),
        content: const Text(
          'The photo is sent to Sarvam AI, a paid service (about ₹2 a page: '
          'one reading for the details, one for the explanation). A note in '
          'Hindi, Marathi or another Indian language is also translated '
          'into English, for a little more. Check what comes back before '
          'saving.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    if (yes != true) return false;
    await SarvamConsent.set(true);
    return true;
  }

  Future<void> _read() async {
    setState(() {
      _error = null;
      _note = null;
    });
    try {
      if (!await AiConsent.granted) throw const AiConsentRequired();
      if (!await _allowed()) {
        if (mounted) Navigator.of(context).maybePop();
        return;
      }
      final clinic = ClinicSession.instance.tenantId;
      if (clinic == null) {
        throw const SarvamScanException('Sign in again to continue.');
      }
      final note = await _reader.read([
        for (final p in widget.pages) p.jpeg,
      ], clinicId: clinic);
      if (mounted) setState(() => _note = note);
    } on AiConsentRequired catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } on SarvamScanException catch (e) {
      if (mounted) setState(() => _error = e.message);
    }
  }

  /// The patient's visit today nearest to now, if there is one.
  Future<Visit?> _todaysVisit(Patient patient) async {
    try {
      final all = await ref
          .read(visitRepositoryProvider)
          .watchVisitsForPatient(patient.id)
          .first
          .timeout(const Duration(seconds: 4));
      final now = DateTime.now();
      Visit? best;
      for (final v in all) {
        if (v.isDeleted ||
            v.status == VisitStatus.cancelled ||
            !DateUtils.isSameDay(v.scheduledStart, now)) {
          continue;
        }
        if (best == null ||
            v.scheduledStart.difference(now).abs() <
                best.scheduledStart.difference(now).abs()) {
          best = v;
        }
      }
      return best;
    } catch (e) {
      debugPrint('[ScanSessionNote] visits unavailable: $e');
      return null;
    }
  }

  Future<void> _save() async {
    final note = _note;
    if (note == null || _saving) return;
    final patient = await showPatientPickerDialog(
      context,
      title: 'Whose session note is this?',
    );
    if (patient == null || !mounted) return;
    setState(() => _saving = true);
    final root = mobileRoot(context);
    try {
      final visit = await _todaysVisit(patient);
      final when = visit?.scheduledStart ?? DateTime.now();
      // The pages first: the note points at them.
      final fileIds = await FilesRepository.instance.addFilesWithIds(
        scanFileSources(
          widget.pages,
          'Session note ${DateFormat('d MMM yyyy').format(when)}',
        ),
        patientId: patient.id,
      );
      // A draft: it joins the record once a clinician adds it on the
      // review screen that opens next.
      final saved = await ref
          .read(consultationNoteRepositoryProvider)
          .saveDraft(
            ConsultationNote(
              id: const Uuid().v4(),
              doctorId: '',
              patientId: patient.id,
              visitId: visit?.id ?? '',
              transcript: note.transcript,
              notes: note.toNoteText(),
              chiefComplaint: note.title,
              scanFileIds: fileIds,
              createdAt: when,
            ),
          );
      if (!mounted || !root.mounted) return;
      Navigator.of(context).pop();
      unawaited(openSessionNote(root, note: saved, patient: patient));
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      mobileSay(context, "Couldn't save the session note: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final note = _note;
    final error = _error;
    return ScanScaffold(
      title: 'Session note',
      subtitle: 'Read by Sarvam AI',
      bottom: note == null
          ? null
          : MobilePrimaryButton(
              label: _saving ? 'Saving…' : 'Save to session notes',
              icon: CruIcons.check,
              onPressed: _saving ? null : _save,
            ),
      children: [
        if (error != null)
          ScanProblem(message: error, onRetry: _read)
        else if (note == null)
          ScanReading(page: widget.pages.first, label: 'Reading the note…')
        else ...[
          ScanAiNote(
            text: note.translatedFrom.isEmpty
                ? 'Read by Sarvam AI from the note. Check it against the page '
                      'before saving.'
                : 'Read by Sarvam AI and translated from '
                      '${note.translatedFromNames} into English. Check it '
                      'against the page before saving.',
            unclear: note.translationIncomplete
                ? 'some lines could not be translated and are shown as '
                      'written.'
                : '',
          ),
          const MobileGroupTitle('Structured output', onBackground: true),
          const SizedBox(height: CruSpace.s8),
          if (note.vitals.isNotEmpty) ...[
            _Gutter(child: SessionVitalsTable(vitals: note.vitals)),
            const SizedBox(height: CruSpace.s12),
          ],
          if (note.sections.isNotEmpty)
            _Gutter(child: SessionSectionsCard(note: note)),
          if (note.visitDate.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s8),
            _Gutter(
              child: Text(
                'Dated ${note.visitDate} on the note',
                style: MobileType.caption
                    .tint(context.cru.label2)
                    .copyWith(fontFeatures: CruType.tabular),
              ),
            ),
          ],
          if (note.explanation.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s20),
            const MobileGroupTitle('Explanation', onBackground: true),
            const SizedBox(height: CruSpace.s8),
            _Gutter(child: SessionExplanationCard(text: note.explanation)),
          ],
          const SizedBox(height: CruSpace.s20),
          const MobileGroupTitle('Scanned pages', onBackground: true),
          const SizedBox(height: CruSpace.s8),
          ScanPagesStrip(pages: widget.pages),
          if (note.transcript.isNotEmpty) ...[
            const SizedBox(height: CruSpace.s16),
            _Gutter(
              child: MobileCard(
                padding: const EdgeInsets.all(CruSpace.s16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'As written',
                            style: MobileType.headline.tint(context.cru.label),
                          ),
                        ),
                        CruLink(
                          label: _showWritten ? 'Hide' : 'Show',
                          onPressed: () =>
                              setState(() => _showWritten = !_showWritten),
                        ),
                      ],
                    ),
                    if (_showWritten) ...[
                      const SizedBox(height: CruSpace.s8),
                      SelectableText(
                        note.transcript,
                        style: MobileType.text.tint(context.cru.label2),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ],
      ],
    );
  }
}

class _Gutter extends StatelessWidget {
  const _Gutter({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
    child: child,
  );
}

/// The vitals as a two-column table: what was measured, and the reading.
class SessionVitalsTable extends StatelessWidget {
  const SessionVitalsTable({super.key, required this.vitals});

  final List<SessionVital> vitals;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    Widget cell(String text, TextStyle style) => Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s16,
        vertical: CruSpace.s12,
      ),
      child: Text(text, style: style),
    );
    final value = MobileType.text
        .tint(c.label)
        .copyWith(fontFeatures: CruType.tabular, fontWeight: FontWeight.w500);
    return MobileCard(
      child: Table(
        columnWidths: const {0: FlexColumnWidth(1.1), 1: FlexColumnWidth(1)},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          TableRow(
            decoration: BoxDecoration(color: c.inset),
            children: [
              cell('Vital', MobileType.subhead.tint(c.label2)),
              cell('Reading', MobileType.subhead.tint(c.label2)),
            ],
          ),
          for (var i = 0; i < vitals.length; i++)
            TableRow(
              decoration: BoxDecoration(
                border: i == 0
                    ? null
                    : Border(top: BorderSide(color: c.hairline, width: 0.5)),
              ),
              children: [
                cell(vitals[i].name, MobileType.text.tint(c.label2)),
                cell(vitals[i].value, value),
              ],
            ),
        ],
      ),
    );
  }
}

/// Symptoms, examination, the doctor's impression, medicines, tests,
/// advice and follow-up, each under its heading.
class SessionSectionsCard extends StatelessWidget {
  const SessionSectionsCard({super.key, required this.note});

  final SessionNoteScan note;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final sections = note.sections;
    return MobileCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < sections.length; i++) ...[
            if (i > 0) const SizedBox(height: CruSpace.s16),
            Text(sections[i].$1, style: MobileType.subhead.tint(c.label2)),
            const SizedBox(height: CruSpace.s4),
            for (final line in sections[i].$2)
              Padding(
                padding: const EdgeInsets.only(top: CruSpace.s4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('•  ', style: MobileType.text.tint(c.label3)),
                    Expanded(
                      child: Text(
                        line,
                        style: MobileType.text
                            .tint(c.label)
                            .copyWith(fontFeatures: CruType.tabular),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}

/// What the note says, in plain English; AI-written, so marked violet.
class SessionExplanationCard extends StatelessWidget {
  const SessionExplanationCard({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MobileCard(
      padding: const EdgeInsets.all(CruSpace.s16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              CruIcon(CruIcons.sparkle, size: 16, color: c.ai),
              const SizedBox(width: CruSpace.s8),
              Text('In plain English', style: MobileType.subhead.tint(c.ai)),
            ],
          ),
          const SizedBox(height: CruSpace.s8),
          SelectableText(
            text,
            style: MobileType.text
                .tint(c.label)
                .copyWith(height: 1.45, fontFeatures: CruType.tabular),
          ),
          const SizedBox(height: CruSpace.s12),
          Text(
            'General information from the note, not a diagnosis.',
            style: MobileType.caption.tint(c.label3),
          ),
        ],
      ),
    );
  }
}
