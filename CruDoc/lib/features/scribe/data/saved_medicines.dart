import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// A medicine this doctor has written before. No patient data.
class SavedMedicine {
  const SavedMedicine({
    required this.name,
    this.dosage = '',
    this.frequency = '',
    this.duration = '',
    this.instructions = '',
    this.uses = 0,
    this.lastUsedAt,
  });

  final String name;
  final String dosage;
  final String frequency;
  final String duration;
  final String instructions;
  final int uses;
  final DateTime? lastUsedAt;

  /// One medicine per name, however it is typed.
  static String keyOf(String name) =>
      name.trim().toLowerCase().split(RegExp(r'\s+')).join(' ');

  String get key => keyOf(name);

  factory SavedMedicine.fromMap(Map<String, dynamic> m) => SavedMedicine(
    name: m['name'] as String? ?? '',
    dosage: m['dosage'] as String? ?? '',
    frequency: m['frequency'] as String? ?? '',
    duration: m['duration'] as String? ?? '',
    instructions: m['instructions'] as String? ?? '',
    uses: (m['uses'] as num?)?.toInt() ?? 0,
    lastUsedAt: (m['lastUsedAt'] as Timestamp?)?.toDate(),
  );

  /// Most used first, then most recent.
  static int byUse(SavedMedicine a, SavedMedicine b) {
    final uses = b.uses.compareTo(a.uses);
    if (uses != 0) return uses;
    return (b.lastUsedAt ?? DateTime(0)).compareTo(a.lastUsedAt ?? DateTime(0));
  }
}

/// `users/{uid}/saved_medicines`, per signed-in doctor (in a clinic each has
/// their own). Writes are not awaited: offline they only finish once the
/// server answers, and they must never hold up a prescription.
class SavedMedicinesRepository {
  const SavedMedicinesRepository();

  CollectionReference<Map<String, dynamic>>? get _collection {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    return FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('saved_medicines');
  }

  static String _id(String key) => 'm_${Uri.encodeComponent(key)}';

  Stream<List<SavedMedicine>> watch() {
    final collection = _collection;
    if (collection == null) return Stream.value(const []);
    return collection.snapshots().map(
      (s) =>
          [for (final d in s.docs) SavedMedicine.fromMap(d.data())]
            ..sort(SavedMedicine.byUse),
    );
  }

  /// Keeps the latest details of each medicine. [countUse] is false for one
  /// already counted on this prescription.
  void remember(SavedMedicine m, {required bool countUse}) {
    final collection = _collection;
    if (collection == null || m.key.isEmpty) return;
    unawaited(
      collection
          .doc(_id(m.key))
          .set({
            'name': m.name.trim(),
            'dosage': m.dosage.trim(),
            'frequency': m.frequency.trim(),
            'duration': m.duration.trim(),
            'instructions': m.instructions.trim(),
            'uses': FieldValue.increment(countUse ? 1 : 0),
            'lastUsedAt': Timestamp.now(),
          }, SetOptions(merge: true))
          .catchError((Object e) {
            debugPrint('[SavedMedicines] could not save: $e');
          }),
    );
  }

  void remove(String key) {
    final collection = _collection;
    if (collection == null) return;
    unawaited(
      collection.doc(_id(key)).delete().catchError((Object e) {
        debugPrint('[SavedMedicines] could not remove: $e');
      }),
    );
  }
}
