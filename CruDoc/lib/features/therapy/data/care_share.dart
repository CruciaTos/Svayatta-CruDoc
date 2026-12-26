import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/domain/hep_models.dart';

/// Puts a session on the patient's own web page (functions/src/care), and
/// answers with the link to it. A patient keeps one link; every session sent
/// is added to the same page.
class CareShareApi {
  CareShareApi({CallableClient? client}) : _client = client ?? CallableClient();

  final CallableClient _client;
  static const _timeout = Duration(seconds: 30);

  Future<String> share({
    required Patient patient,
    required BodySession session,
    required List<HepItem> exercises,
    required List<SessionTreatment> treatments,
    required String clinicName,
    required String doctorName,
    int? stopAt,
  }) async {
    final result = await _client.call('shareCareSession', {
      'patientId': patient.id,
      // The record keeps its id even if the day gains a visit later.
      'sessionKey': session.record?.id ?? session.key,
      'date': DateFormat('yyyy-MM-dd').format(session.at),
      'firstName': patient.firstName,
      'clinicName': clinicName,
      'doctorName': doctorName,
      // The pain at which the page tells them to stop and call.
      'stopAt': ?stopAt,
      'exercises': [for (final e in exercises) e.toJson()],
      'treatments': [for (final t in treatments) t.data],
    }, timeout: _timeout);
    final url = result is Map ? result['url'] : null;
    if (url is! String || !url.startsWith('https://')) {
      throw const CallableException('internal', 'No link came back.');
    }
    return url;
  }

  /// Closes the patient's page: every link sent so far stops working.
  Future<void> stop(Patient patient) => _client.call('shareCareSession', {
    'patientId': patient.id,
    'stop': true,
  }, timeout: _timeout);
}

/// What the patient reads above the link.
String careMessage({
  required String firstName,
  required String clinicName,
  required String url,
  required bool exercises,
}) {
  final hello = firstName.trim().isEmpty ? 'Hello' : 'Hello ${firstName.trim()}';
  final from = clinicName.trim().isEmpty ? '' : ' from ${clinicName.trim()}';
  final what = exercises ? 'Here are your exercises' : 'Here is your session';
  return '$hello,\n\n$what$from. Tap to see how each one is done:\n$url\n\n'
      'This link is only for you.';
}
