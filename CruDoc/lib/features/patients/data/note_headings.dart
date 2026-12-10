import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:doctor_management_app/core/models/doctor_specialty.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';

/// The patient note's built-in headings for a speciality.
List<String> specialtyNoteHeadings(DoctorSpecialtyType? type) => switch (type) {
  DoctorSpecialtyType.dentist => const [
    'Chief complaint',
    'Past dental treatment',
    'Habits',
    'Oral hygiene',
    'Previous problems',
    'Family history',
  ],
  DoctorSpecialtyType.physiotherapy => const [
    'Chief complaint',
    'Pain',
    'Range of motion',
    'Muscle strength',
    'Functional limitations',
    'Treatment given',
    'Home exercises',
    'Goals',
  ],
  DoctorSpecialtyType.homeopathy => const [
    'Chief complaint',
    'Modalities',
    'Mind',
    'Generals',
    'Past history',
    'Family history',
    'Remedy',
    'Follow-up',
  ],
  DoctorSpecialtyType.cardiologist => const [
    'Chief complaint',
    'Cardiac history',
    'Risk factors',
    'Examination',
    'ECG and echo',
    'Diagnosis',
    'Plan',
  ],
  DoctorSpecialtyType.pediatrician => const [
    'Chief complaint',
    'Birth history',
    'Growth and development',
    'Immunisation',
    'Feeding',
    'Examination',
    'Plan',
  ],
  DoctorSpecialtyType.dermatologist => const [
    'Chief complaint',
    'Skin findings',
    'Duration and triggers',
    'Past treatment',
    'Diagnosis',
    'Plan',
  ],
  DoctorSpecialtyType.orthopedic => const [
    'Chief complaint',
    'Mechanism of injury',
    'Examination',
    'Range of motion',
    'Imaging',
    'Diagnosis',
    'Plan',
  ],
  DoctorSpecialtyType.gynecologist => const [
    'Chief complaint',
    'Menstrual history',
    'Obstetric history',
    'Examination',
    'Investigations',
    'Plan',
  ],
  DoctorSpecialtyType.psychiatrist => const [
    'Chief complaint',
    'Present illness',
    'Past psychiatric history',
    'Family history',
    'Mental status',
    'Risk assessment',
    'Plan',
  ],
  DoctorSpecialtyType.generalPhysician || null => const [
    'Chief complaint',
    'History of illness',
    'Past history',
    'Examination',
    'Diagnosis',
    'Treatment plan',
    'Follow-up',
  ],
};

/// Demo accounts have no profile document; their headings live here.
final _demoHeadings = StateProvider<List<String>>((ref) => const []);

/// The headings this user added in Settings.
final customNoteHeadingsProvider = Provider<List<String>>((ref) {
  if (DemoSessionService.isDemoMode) return ref.watch(_demoHeadings);
  final raw = ref.watch(doctorProfileProvider).value?['noteHeadings'];
  return [
    if (raw is List)
      for (final h in raw)
        if ('$h'.trim().isNotEmpty) '$h'.trim(),
  ];
});

/// The speciality's headings, then the user's own.
final noteHeadingsProvider = Provider<List<String>>(
  (ref) => [
    ...specialtyNoteHeadings(
      ref.watch(activeDoctorSpecialtyProvider).value?.type,
    ),
    ...ref.watch(customNoteHeadingsProvider),
  ],
);

/// Saves the user's own headings to their profile.
Future<void> saveCustomNoteHeadings(
  WidgetRef ref,
  List<String> headings,
) async {
  if (DemoSessionService.isDemoMode) {
    ref.read(_demoHeadings.notifier).state = headings;
    return;
  }
  final user = FirebaseAuth.instance.currentUser;
  if (user == null) return;
  await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
    'noteHeadings': headings,
    'updatedAt': FieldValue.serverTimestamp(),
  }, SetOptions(merge: true));
}
