// Test-only: what is pending for the patients of dashboard_fixtures.dart.

import 'package:flutter_riverpod/misc.dart' show Override;

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/untreated_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_billing_provider.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_view_providers.dart';

UntreatedItem _item(
  String label,
  List<String> teeth,
  UntreatedGroup group,
  DateTime since,
) => UntreatedItem(
  key: '$label$teeth',
  group: group,
  label: label,
  teeth: teeth,
  since: since,
  rank: 3,
  older: false,
);

final List<UntreatedPatient> huddleUntreated = [
  UntreatedPatient(
    patientId: 'kavya',
    items: [
      _item('Root canal', ['36'], UntreatedGroup.agreed, DateTime(2026, 6, 3)),
      _item('Crown', ['36'], UntreatedGroup.suggested, DateTime(2026, 6, 3)),
    ],
  ),
  UntreatedPatient(
    patientId: 'rohan',
    items: [
      _item('Decay', ['16'], UntreatedGroup.noPlan, DateTime(2026, 7, 9)),
    ],
  ),
];

final List<PendingPayment> huddlePayments = [
  PendingPayment(
    id: 'p1',
    patientId: 'kavya',
    date: DateTime(2026, 8, 14),
    description: 'Consultation',
    amount: 4500,
    createdAt: DateTime(2026, 8, 14),
    updatedAt: DateTime(2026, 8, 14),
  ),
];

DentalRecord _recall(String patientId, DateTime due, String status) =>
    DentalRecord.create(patientId, RecKind.recall, {
      'reason': 'Check-up and cleaning',
      'status': status,
    }, at: due);

final List<DentalRecord> huddleRecalls = [
  _recall('lakshmi', DateTime(2026, 8, 12), 'pending'),
  // Booked already, so it is not raised again.
  _recall('sneha', DateTime(2026, 8, 1), 'done'),
];

/// A dentist with those records, to add to `dashboardOverrides`.
List<Override> huddleOverrides({
  List<UntreatedPatient>? Function()? untreated,
  Stream<List<PendingPayment>> Function()? payments,
}) => [
  isDentistProvider.overrideWithValue(true),
  toothNumberingProvider.overrideWith((ref) async => ToothNumbering.fdi),
  untreatedProvider.overrideWith(
    (ref) => untreated == null ? huddleUntreated : untreated(),
  ),
  pendingPaymentsProvider.overrideWith(
    (ref) => payments == null ? Stream.value(huddlePayments) : payments(),
  ),
  invoicesStreamProvider.overrideWith((ref) => Stream.value(const [])),
  clinicRecordsProvider.overrideWith(
    (ref, kind) async => kind == RecKind.recall ? huddleRecalls : const [],
  ),
];
