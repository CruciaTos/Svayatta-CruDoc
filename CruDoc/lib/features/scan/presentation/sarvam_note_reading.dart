import 'package:doctor_management_app/features/scan/presentation/powered_by_sarvam.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_scan_reader.dart';
import 'package:doctor_management_app/features/scan/data/sarvam/sarvam_session_note_reader.dart';
import 'package:doctor_management_app/features/subscription/presentation/scan_credits_ui.dart';

/// Reads a visit's scanned pictures with Sarvam AI, for the better
/// accuracy a doctor asks for when the on-device reading isn't enough.
///
/// Asks before every send, with the page count in credits.
/// Returns null when the doctor says no. Throws [AiConsentRequired] when the
/// clinic's AI is off and [SarvamScanException] with a message to show.
Future<SessionNoteScan?> readPicturesWithSarvam(
  BuildContext context,
  List<PatientFile> pictures, {
  SarvamSessionNoteReader? reader,
  String? requestId,
}) async {
  if (!await AiConsent.granted) throw const AiConsentRequired();
  if (!context.mounted) return null;
  final credits = await readScanCredits(context);
  if (!context.mounted) return null;
  if (credits < pictures.length) {
    await showNoScanCredits(context, needed: pictures.length, have: credits);
    return null;
  }
  // Every time, with what it will use: the phone's own reading is always
  // there first, Sarvam is only for when the doctor wants it more accurate.
  if (!await _askSarvam(context, pictures.length, credits)) return null;
  await SarvamConsent.set(true);
  final clinic = ClinicSession.instance.tenantId;
  if (clinic == null) {
    throw const SarvamScanException('Sign in again to continue.');
  }
  final bytes = [
    for (final f in pictures)
      await (await FilesRepository.instance.localCopy(f)).readAsBytes(),
  ];
  return (reader ?? SarvamSessionNoteReader()).read(
    bytes,
    clinicId: clinic,
    requestId: requestId,
  );
}

Future<bool> _askSarvam(BuildContext context, int pages, int credits) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Read with Sarvam AI?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The phone\'s own reading stays as it is. Sarvam reads the '
              'picture again for better accuracy. $pages '
              '${pages == 1 ? 'page uses' : 'pages use'} $pages '
              '${creditsWord(pages)}. A note in Hindi, Marathi or another '
              'Indian language is also translated into English. The picture '
              'is sent to Sarvam AI.',
            ),
            const SizedBox(height: CruSpace.s8),
            Text(
              'You have $credits ${creditsWord(credits)}',
              style: CruType.caption.tabular.tint(context.cru.label2),
            ),
            const SizedBox(height: CruSpace.s12),
            const PoweredBySarvam(),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('Send · $pages ${creditsWord(pages)}'),
          ),
        ],
      ),
    ) ??
    false;

/// What goes into the visit's session note: the details under headings,
/// then the page as written, so nothing Sarvam read is left out.
String sarvamSessionNoteText(SessionNoteScan read) {
  final out = [
    read.toNoteText(),
    if (read.transcript.trim().isNotEmpty)
      'As written\n${read.transcript.trim()}',
  ];
  return out.where((s) => s.isNotEmpty).join('\n\n');
}

/// The English write-up Sarvam made, one sentence a line; empty when it
/// made none. This, and only this, goes on the patient note.
String sarvamEnglishWriteUp(SessionNoteScan read) =>
    read.writeUp.map((l) => l.trim()).where((l) => l.isNotEmpty).join('\n');
