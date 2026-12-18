import 'package:cloud_firestore/cloud_firestore.dart';

/// Where a UPI checkout for a plan stands. Mirrors `PlanPaymentStatus` in
/// functions/src/plan-payments.ts, which is the only writer.
enum PlanPaymentStatus {
  /// Asking the gateway for a payment page.
  starting,

  /// The payment page is open; waiting for the bank to confirm.
  pending,

  /// Verified: the plan is active.
  paid,
  failed,
  expired,
  cancelled,

  /// The gateway reported a payment CruDoc couldn't match up (wrong amount,
  /// a reused bank reference, ...). Held for a person to check, never
  /// unlocked or refused on its own.
  review;

  static PlanPaymentStatus parse(Object? raw) =>
      PlanPaymentStatus.values.firstWhere(
        (s) => s.name == raw,
        orElse: () => PlanPaymentStatus.pending,
      );

  bool get isOpen => this == starting || this == pending;
}

/// What a clinic gives when it buys its own AI receptionist number: the
/// number patients call today (it will forward to the AI), and optionally a
/// reception number the AI hands calls over to.
class VoiceNumberOrder {
  const VoiceNumberOrder({
    required this.publishedNumber,
    this.transferNumber,
    this.clinicId,
  });

  final String publishedNumber;
  final String? transferNumber;

  /// The clinic it is for, when an admin buys for the clinic they work at.
  final String? clinicId;
}

/// A checkout the `planPayments` function just opened.
class PlanCheckout {
  final String orderId;

  /// The gateway's payment page. Null for a test payment.
  final Uri? checkoutUrl;
  final int amountPaise;
  final List<String> modules;

  /// How many people are paying ahead on the gateway (it takes one at a time).
  final int? queuePosition;

  /// A test payment (dev project only): no money moves, and the app
  /// completes it with `planPayments{mockPay}` instead of a payment page.
  final bool mock;

  const PlanCheckout({
    required this.orderId,
    required this.checkoutUrl,
    required this.amountPaise,
    required this.modules,
    this.queuePosition,
    this.mock = false,
  });

  factory PlanCheckout.fromMap(Map<String, dynamic> data) {
    final url = data['checkoutUrl'];
    return PlanCheckout(
      orderId: data['orderId'] as String,
      checkoutUrl: url is String && url.isNotEmpty ? Uri.parse(url) : null,
      amountPaise: data['amountPaise'] is num
          ? (data['amountPaise'] as num).toInt()
          : (((data['amount'] as num?) ?? 0) * 100).round(),
      modules: List<String>.from(data['modules'] as List? ?? const []),
      queuePosition: (data['queuePosition'] as num?)?.toInt(),
      mock: data['mock'] == true,
    );
  }
}

/// `plan_payments/{orderId}` as the app reads it.
class PlanPayment {
  final String orderId;
  final PlanPaymentStatus status;
  final int amountPaise;
  final String? utr;
  final String? transactionId;
  final DateTime? validUntil;

  const PlanPayment({
    required this.orderId,
    required this.status,
    required this.amountPaise,
    this.utr,
    this.transactionId,
    this.validUntil,
  });

  factory PlanPayment.fromSnapshot(DocumentSnapshot<Map<String, dynamic>> doc) {
    final d = doc.data() ?? const {};
    return PlanPayment(
      orderId: doc.id,
      status: PlanPaymentStatus.parse(d['status']),
      amountPaise: (d['amountPaise'] as num?)?.toInt() ?? 0,
      utr: d['utr'] as String?,
      transactionId: d['transactionId'] as String?,
      validUntil: (d['validUntil'] as Timestamp?)?.toDate(),
    );
  }
}
