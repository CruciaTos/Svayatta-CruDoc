import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/pdf/data/doc_repository.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/scribe/domain/visit_templates.dart';

/// The clinic's own visit types, kept with its other document settings
/// (`clinics/{id}/doc_settings/visit_templates`): everyone in the clinic
/// reads them, people with the settings permission change them.
class VisitTemplateStore {
  const VisitTemplateStore();

  DocumentReference<Map<String, dynamic>>? get _doc {
    final tenant = DocRepository.instance.tenantOrNull;
    return tenant == null
        ? null
        : FirebaseFirestore.instance
              .collection('clinics')
              .doc(tenant)
              .collection('doc_settings')
              .doc('visit_templates');
  }

  bool get canStore => _doc != null;

  static List<VisitTemplate> parse(Map<String, dynamic>? data) {
    final all = data?['templates'];
    if (all is! Map) return const [];
    return [
      for (final e in all.entries) ?VisitTemplate.fromMap('${e.key}', e.value),
    ];
  }

  Stream<List<VisitTemplate>> watch() {
    final doc = _doc;
    if (doc == null) return Stream.value(const []);
    return doc.snapshots().map((s) => parse(s.data()));
  }

  Future<void> save(VisitTemplate t) => _write(t.id, t.toMap());

  Future<void> delete(String id) => _write(id, FieldValue.delete());

  /// Merged, so one person's change doesn't undo another's. Offline the
  /// write is kept on the device and only the server's yes is late.
  Future<void> _write(String id, Object value) async {
    final doc = _doc;
    if (doc == null) throw StateError('No clinic');
    await doc
        .set({
          'templates': {id: value},
        }, SetOptions(merge: true))
        .timeout(
          const Duration(seconds: 4),
          onTimeout: () => debugPrint('[VisitTemplates] saved, not yet sent'),
        );
  }
}

final visitTemplateStoreProvider = Provider<VisitTemplateStore>(
  (ref) => const VisitTemplateStore(),
);

final clinicVisitTemplatesProvider = StreamProvider<List<VisitTemplate>>((ref) {
  ref.watch(clinicAccessProvider);
  return ref.watch(visitTemplateStoreProvider).watch();
});

final visitSpecialtyProvider = Provider<String>(
  (ref) => switch (ref.watch(activeDoctorSpecialtyProvider).value?.type) {
    DoctorSpecialtyType.dentist => VisitSpecialty.dentist,
    DoctorSpecialtyType.physiotherapy => VisitSpecialty.physiotherapy,
    DoctorSpecialtyType.homeopathy => VisitSpecialty.homeopathy,
    _ => VisitSpecialty.general,
  },
);

final visitTemplatesProvider = Provider<List<VisitTemplate>>(
  (ref) => visitTemplatesFor(
    ref.watch(visitSpecialtyProvider),
    ref.watch(clinicVisitTemplatesProvider).value ?? const [],
  ),
);

/// Who may add, change and delete the clinic's visit types.
final canEditVisitTemplatesProvider = Provider<bool>(
  (ref) =>
      ref.watch(visitTemplateStoreProvider).canStore &&
      ref.watch(clinicCanProvider(ClinicPermission.settings)),
);
