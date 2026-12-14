/// The clinic's own Razorpay account: its status, the payment requests
/// (QR or link) raised on bills, and the callables behind them. The server
/// writes these documents; the app only marks a paid one as applied.
library;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/config/money_tracking.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';

DateTime? _time(Object? v) => switch (v) {
  final Timestamp t => t.toDate(),
  // Milliseconds, or seconds as Razorpay counts them.
  final num n => DateTime.fromMillisecondsSinceEpoch(
    (n < 100000000000 ? n * 1000 : n).toInt(),
  ),
  final String s => DateTime.tryParse(s)?.toLocal(),
  _ => null,
};

String _text(Object? v) => v is String ? v : '';

class RazorpayStatus {
  const RazorpayStatus({
    required this.connected,
    this.mode = 'test',
    this.keyIdMasked = '',
    this.lastWebhookAt,
  });

  factory RazorpayStatus.fromMap(Map<String, dynamic> m) => RazorpayStatus(
    connected: m['connected'] == true,
    mode: _text(m['mode']),
    keyIdMasked: _text(m['keyIdMasked']),
    lastWebhookAt: _time(m['lastWebhookAt']),
  );

  final bool connected;
  final String mode;
  final String keyIdMasked;
  final DateTime? lastWebhookAt;

  bool get isTest => mode != 'live';
}

class PaymentRequest {
  const PaymentRequest({
    required this.id,
    required this.invoiceId,
    required this.amountPaise,
    required this.status,
    this.note = '',
    this.kind = 'link',
    this.rzpId = '',
    this.url = '',
    this.paymentId = '',
    this.method = '',
    this.feePaise = 0,
    this.createdAt,
    this.expiresAt,
    this.paidAt,
    this.applied = false,
  });

  factory PaymentRequest.fromMap(String id, Map<String, dynamic> m) =>
      PaymentRequest(
        id: id,
        invoiceId: _text(m['invoiceId']),
        amountPaise: (m['amountPaise'] as num?)?.toInt() ?? 0,
        status: _text(m['status']),
        note: _text(m['note']),
        kind: _text(m['kind']),
        rzpId: _text(m['rzpId']),
        url: _text(m['url']),
        paymentId: _text(m['paymentId']),
        method: _text(m['method']),
        feePaise: (m['feePaise'] as num?)?.toInt() ?? 0,
        createdAt: _time(m['createdAt']),
        expiresAt: _time(m['expiresAt']),
        paidAt: _time(m['paidAt']),
        applied: m['applied'] == true,
      );

  final String id;
  final String invoiceId;
  final int amountPaise;

  /// 'waiting' | 'paid' | 'cancelled' | 'expired'.
  final String status;
  final String note;

  /// 'qr' ([url] is a picture of the code) or 'link' ([url] is paid online).
  final String kind;
  final String rzpId;
  final String url;
  final String paymentId;

  /// 'upi' | 'card' | 'netbanking' | 'wallet'.
  final String method;

  /// What Razorpay kept, tax included; 0 when nothing.
  final int feePaise;
  final DateTime? createdAt;
  final DateTime? expiresAt;
  final DateTime? paidAt;

  /// Already on the bill and in Revenue.
  final bool applied;

  /// [status], with a waiting request past its time read as expired.
  String statusAt(DateTime now) =>
      status == 'waiting' && expiresAt != null && !expiresAt!.isAfter(now)
      ? 'expired'
      : status;
}

typedef RazorpayWebhook = ({String url, String secret, String mode});

typedef CreatedPaymentRequest = ({
  String requestId,
  String kind,
  String url,
  DateTime? expiresAt,
});

class OnlinePaymentsRepository {
  OnlinePaymentsRepository._();
  static final instance = OnlinePaymentsRepository._();

  /// How long another device's claim on a paid request is left alone.
  static const claimFor = Duration(minutes: 2);

  final CallableClient _callables = CallableClient();

  /// Null when there is no cloud clinic.
  String? get tenantOrNull {
    if (Firebase.apps.isEmpty) return null;
    final t = ClinicSession.instance.tenantId;
    if (t == null || t.isEmpty || t == kLocalDoctorId) return null;
    return t;
  }

  String get _tenant {
    final t = tenantOrNull;
    if (t == null) throw StateError('No active clinic');
    return t;
  }

  DocumentReference<Map<String, dynamic>> _clinic(String tenant) =>
      FirebaseFirestore.instance.collection('clinics').doc(tenant);

  CollectionReference<Map<String, dynamic>> _requests(String tenant) =>
      _clinic(tenant).collection('payment_requests');

  Stream<RazorpayStatus?> watchStatus(String tenant) => _clinic(tenant)
      .collection('online_payments')
      .doc('razorpay')
      .snapshots()
      .map((s) {
        final data = s.data();
        return data == null ? null : RazorpayStatus.fromMap(data);
      });

  Stream<List<PaymentRequest>> watchRecent(String tenant) => _requests(
    tenant,
  ).orderBy('createdAt', descending: true).limit(20).snapshots().map(_list);

  Stream<PaymentRequest?> watchRequest(String tenant, String id) =>
      _requests(tenant).doc(id).snapshots().map((s) {
        final data = s.data();
        return data == null ? null : PaymentRequest.fromMap(s.id, data);
      });

  /// Paid and not yet on the bill (the server sets `applied: false`).
  Stream<List<PaymentRequest>> watchUnapplied(String tenant) =>
      _requests(tenant)
          .where('status', isEqualTo: 'paid')
          .where('applied', isEqualTo: false)
          .snapshots()
          .map(_list);

  /// The requests raised on one bill; offline, the ones this device has seen.
  Future<({List<PaymentRequest> list, bool cached})> forInvoice(
    String tenant,
    String invoiceId,
  ) async {
    final query = _requests(tenant).where('invoiceId', isEqualTo: invoiceId);
    QuerySnapshot<Map<String, dynamic>> snapshot;
    try {
      snapshot = await query.get().timeout(const Duration(seconds: 4));
    } catch (_) {
      snapshot = await query.get(const GetOptions(source: Source.cache));
    }
    return (list: _list(snapshot), cached: snapshot.metadata.isFromCache);
  }

  static List<PaymentRequest> _list(QuerySnapshot<Map<String, dynamic>> s) => [
    for (final d in s.docs) PaymentRequest.fromMap(d.id, d.data()),
  ];

  // ---------------- applying a paid request ----------------

  /// Claims a paid request for [by]. Returns what the bill had received before
  /// this payment (kept from the first claim), or null when there is nothing to
  /// apply or another device is on it.
  Future<int?> claim(
    String tenant,
    String requestId, {
    required String by,
    required int received,
  }) {
    final ref = _requests(tenant).doc(requestId);
    return FirebaseFirestore.instance.runTransaction<int?>((tx) async {
      final data = (await tx.get(ref)).data();
      if (data == null || data['status'] != 'paid' || data['applied'] == true) {
        return null;
      }
      final holder = data['appliedBy'];
      final at = _time(data['appliedAt']);
      if (holder is String &&
          holder != by &&
          at != null &&
          DateTime.now().difference(at).abs() < claimFor) {
        return null;
      }
      final before = (data['paidBefore'] as num?)?.toInt();
      tx.update(ref, {
        'appliedBy': by,
        'appliedAt': FieldValue.serverTimestamp(),
        if (before == null) 'paidBefore': received,
      });
      return before ?? received;
    });
  }

  Future<void> markApplied(String tenant, String requestId, String by) =>
      _requests(tenant).doc(requestId).update({
        'applied': true,
        'appliedBy': by,
        'appliedAt': FieldValue.serverTimestamp(),
      });

  // ---------------- callables ----------------

  Future<Map<String, dynamic>> _call(
    String name, [
    Map<String, dynamic> data = const {},
    Duration timeout = const Duration(seconds: 30),
  ]) async {
    final result = await _callables.call(name, {
      'clinicId': _tenant,
      ...data,
    }, timeout: timeout);
    return result is Map
        ? Map<String, dynamic>.from(result)
        : const <String, dynamic>{};
  }

  Future<RazorpayWebhook> connect(String keyId, String keySecret) async {
    final r = await _call('razorpayConnect', {
      'keyId': keyId,
      'keySecret': keySecret,
    }, _keyChange);
    return (
      url: _text(r['webhookUrl']),
      secret: _text(r['webhookSecret']),
      mode: _text(r['mode']),
    );
  }

  /// Changing keys settles the open requests first, which can take a while.
  static const _keyChange = Duration(seconds: 60);

  Future<void> disconnect() =>
      _call('razorpayDisconnect', const {}, _keyChange);

  Future<CreatedPaymentRequest> createRequest({
    required String invoiceId,
    required int amountPaise,
    String? note,
  }) async {
    final r = await _call('razorpayCreateRequest', {
      'invoiceId': invoiceId,
      'amountPaise': amountPaise,
      if (note != null && note.isNotEmpty) 'note': note,
    });
    return (
      requestId: _text(r['requestId']),
      kind: _text(r['kind']),
      url: _text(r['url']),
      expiresAt: _time(r['expiresAt']),
    );
  }

  /// Asks Razorpay now; returns the request's status.
  Future<String> checkRequest(String requestId) async => _text(
    (await _call('razorpayCheckRequest', {'requestId': requestId}))['status'],
  );

  /// Looks for the money, else closes the QR or link; returns the status.
  Future<String> cancelRequest(String requestId) async => _text(
    (await _call('razorpayCancelRequest', {'requestId': requestId}))['status'],
  );
}

/// The clinic these streams read, or null when the signed-in person may not
/// take payments.
String? _billingTenant(Ref ref) {
  ref.watch(clinicAccessProvider);
  final tenant = OnlinePaymentsRepository.instance.tenantOrNull;
  if (tenant == null ||
      !ref.watch(clinicCanProvider(ClinicPermission.billing))) {
    return null;
  }
  return tenant;
}

final razorpayStatusProvider = StreamProvider<RazorpayStatus?>((ref) {
  final tenant = _billingTenant(ref);
  if (tenant == null) return Stream.value(null);
  return OnlinePaymentsRepository.instance.watchStatus(tenant);
});

final razorpayConnectedProvider = Provider<bool>(
  (ref) =>
      autoMoneyTracking &&
      (ref.watch(razorpayStatusProvider).value?.connected ?? false),
);

final recentPaymentRequestsProvider =
    StreamProvider.autoDispose<List<PaymentRequest>>((ref) {
      final tenant = _billingTenant(ref);
      if (tenant == null) return Stream.value(const []);
      return OnlinePaymentsRepository.instance.watchRecent(tenant);
    });

/// Bills with an online request still waiting, read off the recent requests
/// (no read per bill). Empty until Razorpay is connected.
final waitingPaymentInvoicesProvider = Provider.autoDispose<Set<String>>((ref) {
  if (!ref.watch(razorpayConnectedProvider)) return const {};
  final list = ref.watch(recentPaymentRequestsProvider).value ?? const [];
  final now = DateTime.now();
  return {
    for (final r in list)
      if (r.statusAt(now) == 'waiting') r.invoiceId,
  };
});

final paymentRequestProvider = StreamProvider.autoDispose
    .family<PaymentRequest?, String>((ref, id) {
      final tenant = _billingTenant(ref);
      if (tenant == null) return Stream.value(null);
      return OnlinePaymentsRepository.instance.watchRequest(tenant, id);
    });

final unappliedPaymentsProvider = StreamProvider<List<PaymentRequest>>((ref) {
  final tenant = _billingTenant(ref);
  if (tenant == null) return Stream.value(const []);
  return OnlinePaymentsRepository.instance.watchUnapplied(tenant);
});
