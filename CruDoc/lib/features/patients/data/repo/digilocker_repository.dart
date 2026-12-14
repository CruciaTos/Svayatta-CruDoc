/// "Fill from DigiLocker": the switch in app_config, the callables that open
/// and close a session, and the request document the server writes to. The app
/// only reads and deletes that document.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/callable_client.dart';

DateTime? _time(Object? v) => switch (v) {
  final Timestamp t => t.toDate(),
  final num n => DateTime.fromMillisecondsSinceEpoch(n.toInt()),
  _ => null,
};

String _text(Object? v) => v is String ? v.trim() : '';

/// The patient's details as DigiLocker shared them.
class DigiLockerProfile {
  const DigiLockerProfile({
    this.name = '',
    this.dateOfBirth,
    this.gender,
    this.phone = '',
  });

  factory DigiLockerProfile.fromMap(Map<Object?, Object?> m) {
    final dob = DateTime.tryParse(_text(m['dob']));
    final gender = _text(m['gender']);
    final phone = _text(m['phone']);
    return DigiLockerProfile(
      name: _text(m['name']),
      dateOfBirth: dob,
      gender: const ['Male', 'Female', 'Other'].contains(gender) ? gender : null,
      phone: RegExp(r'^\d{10}$').hasMatch(phone) ? phone : '',
    );
  }

  final String name;
  final DateTime? dateOfBirth;

  /// 'Male' | 'Female' | 'Other'.
  final String? gender;

  /// 10 digits, or empty.
  final String phone;

  bool get isEmpty =>
      name.isEmpty && dateOfBirth == null && gender == null && phone.isEmpty;
}

typedef DigiLockerSession = ({
  String sessionId,
  String url,
  DateTime? expiresAt,
});

class DigiLockerRequest {
  const DigiLockerRequest({
    required this.status,
    this.expiresAt,
    this.profile,
    this.fromCache = false,
  });

  /// 'waiting' | 'received' | 'denied' | 'expired' | 'failed'.
  final String status;
  final DateTime? expiresAt;
  final DigiLockerProfile? profile;

  /// True while the server can't be reached.
  final bool fromCache;
}

class DigiLockerRepository {
  DigiLockerRepository._();
  static final instance = DigiLockerRepository._();

  final CallableClient _callables = CallableClient();

  DocumentReference<Map<String, dynamic>> _request(
    String clinicId,
    String sessionId,
  ) => FirebaseFirestore.instance
      .collection('clinics')
      .doc(clinicId)
      .collection('digilocker_requests')
      .doc(sessionId);

  Future<DigiLockerSession> start(String clinicId) async {
    final r = await _callables.call('digilockerStart', {
      'clinicId': clinicId,
    }, timeout: const Duration(seconds: 30));
    final m = r is Map ? r : const {};
    final session = (
      sessionId: _text(m['sessionId']),
      url: _text(m['url']),
      expiresAt: _time(m['expiresAt']),
    );
    if (session.sessionId.isEmpty || session.url.isEmpty) {
      throw const CallableException('internal', '');
    }
    return session;
  }

  Future<void> cancel(String clinicId, String sessionId) => _callables.call(
    'digilockerCancel',
    {'clinicId': clinicId, 'sessionId': sessionId},
    timeout: const Duration(seconds: 30),
  );

  Stream<DigiLockerRequest> watch(String clinicId, String sessionId) =>
      _request(
        clinicId,
        sessionId,
      ).snapshots(includeMetadataChanges: true).map((s) {
        final data = s.data();
        final profile = data?['profile'];
        return DigiLockerRequest(
          status: data == null ? 'waiting' : _text(data['status']),
          expiresAt: _time(data?['expiresAt']),
          profile: profile is Map ? DigiLockerProfile.fromMap(profile) : null,
          fromCache: s.metadata.isFromCache,
        );
      });

  Future<void> delete(String clinicId, String sessionId) =>
      _request(clinicId, sessionId).delete();
}

/// Off until app_config/digilocker says `enabled: true`.
final digiLockerEnabledProvider = StreamProvider.autoDispose<bool>(
  (ref) => FirebaseFirestore.instance
      .collection('app_config')
      .doc('digilocker')
      .snapshots()
      .map((s) => s.data()?['enabled'] == true),
);
