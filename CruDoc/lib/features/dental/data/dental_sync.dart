import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:doctor_management_app/core/services/field_cipher.dart';

/// The dental tables synced to Firestore. Table name == collection name.
/// The catalog comes first: logs and plans point at it.
const List<String> dentalSyncCollections = [
  'dental_procedure_catalog',
  'tooth_chart_entries',
  'procedure_log_entries',
  'treatment_plan_line_items',
  'sterilization_log_entries',
];

Timestamp? _ts(Object? v) =>
    v is num ? Timestamp.fromMillisecondsSinceEpoch(v.toInt()) : null;

/// The Firestore document for a local row. The caller adds `updatedAt`.
Map<String, dynamic> dentalFirestoreData(
  String collection,
  Map<String, Object?> row,
  String doctorId,
) {
  String s(String k, [String d = '']) => row[k] as String? ?? d;
  bool b(String k) => row[k] == 1;
  final common = <String, dynamic>{
    'doctorId': doctorId,
    'isDeleted': b('isDeleted'),
    'createdAt': _ts(row['createdAt']),
  };
  switch (collection) {
    case 'dental_procedure_catalog':
      return {
        ...common,
        'code': s('code'),
        'name': s('name'),
        'category': s('category', 'general'),
        'defaultPrice': row['defaultPrice'],
        'defaultDurationMinutes': row['defaultDurationMinutes'],
        'requiresToothSelection': b('requiresToothSelection'),
        'isActive': b('isActive'),
      };
    case 'tooth_chart_entries':
      return {
        ...common,
        'patientId': s('patientId'),
        'toothNumber': s('toothNumber'),
        'notationSystem': s('notationSystem', 'fdi'),
        'surface': row['surface'],
        'condition': row['condition'],
        'treatment': row['treatment'],
        'procedureLogId': row['procedureLogId'],
        'visitId': row['visitId'],
        'baseEntryId': row['baseEntryId'],
        'notes': FieldCipher.encrypt(row['notes'] as String?),
        'recordedAt': _ts(row['recordedAt']),
      };
    case 'procedure_log_entries':
      final materials = row['materials'] as String?;
      return {
        ...common,
        'patientId': s('patientId'),
        'visitId': row['visitId'],
        'procedureCatalogId': row['procedureCatalogId'],
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'notationSystem': s('notationSystem', 'fdi'),
        'status': s('status', 'completed'),
        'notes': FieldCipher.encrypt(row['notes'] as String?),
        'materials': materials == null ? null : FieldCipher.encrypt(materials),
        'performedAt': _ts(row['performedAt']),
      };
    case 'treatment_plan_line_items':
      return {
        ...common,
        'patientId': s('patientId'),
        'treatmentPlanId': s('treatmentPlanId'),
        'procedureCatalogId': row['procedureCatalogId'],
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'estimatedPrice': row['estimatedPrice'],
        'sequence': row['sequence'],
        'status': s('status', 'proposed'),
      };
    case 'sterilization_log_entries':
      // Plain text on purpose: the model reads these as plain text.
      return {
        ...common,
        'cycleDate': _ts(row['cycleDate']),
        'operatorName': s('operatorName'),
        'loadDescription': s('loadDescription'),
        'result': s('result', 'pass'),
        'notes': s('notes'),
        'autoclaveName': s('autoclaveName'),
        'cycleNumber': row['cycleNumber'],
        'program': s('program'),
        'temperatureC': row['temperatureC'],
        'pressureKpa': row['pressureKpa'],
        'holdMinutes': row['holdMinutes'],
        'chemicalIndicator': s('chemicalIndicator', 'not_used'),
        'biologicalIndicator': s('biologicalIndicator', 'not_used'),
        'overrideReason': s('overrideReason'),
        'createdBy': s('createdBy'),
        'editedAt': _ts(row['editedAt']),
        'editedBy': s('editedBy'),
        'correctionNote': s('correctionNote'),
      };
    default:
      throw ArgumentError('Unsupported dental collection: $collection');
  }
}

/// The SQLite row for a downloaded document. [data] has Timestamps already
/// turned into milliseconds.
Map<String, Object?> dentalSqliteRow(
  String collection,
  String id,
  Map<String, Object?> data,
  String doctorId,
  int now,
) {
  String s(String k, [String d = '']) => data[k] as String? ?? d;
  int t(String k) => (data[k] as num?)?.toInt() ?? now;
  int flag(String k, {bool d = false}) => (data[k] as bool? ?? d) ? 1 : 0;
  int? whole(String k) => (data[k] as num?)?.toInt();
  final common = <String, Object?>{
    'id': id,
    'doctorId': doctorId,
    'isDeleted': flag('isDeleted'),
    'createdAt': t('createdAt'),
    'updatedAt': t('updatedAt'),
    'syncStatus': 'synced',
    'pendingDelete': 0,
    'lastSyncedAt': now,
    'remoteGone': 0,
  };
  switch (collection) {
    case 'dental_procedure_catalog':
      return {
        ...common,
        'code': s('code'),
        'name': s('name'),
        'category': s('category', 'general'),
        'defaultPrice': (data['defaultPrice'] as num?)?.toDouble(),
        'defaultDurationMinutes': whole('defaultDurationMinutes'),
        'requiresToothSelection': flag('requiresToothSelection', d: true),
        'isActive': flag('isActive', d: true),
      };
    case 'tooth_chart_entries':
      return {
        ...common,
        'patientId': s('patientId'),
        'toothNumber': s('toothNumber'),
        'notationSystem': s('notationSystem', 'fdi'),
        'surface': data['surface'] as String?,
        'condition': data['condition'] as String?,
        'treatment': data['treatment'] as String?,
        'procedureLogId': data['procedureLogId'] as String?,
        'visitId': data['visitId'] as String?,
        'baseEntryId': data['baseEntryId'] as String?,
        'notes': s('notes'),
        'recordedAt': t('recordedAt'),
      };
    case 'procedure_log_entries':
      return {
        ...common,
        'patientId': s('patientId'),
        'visitId': data['visitId'] as String?,
        'procedureCatalogId': data['procedureCatalogId'] as String?,
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'notationSystem': s('notationSystem', 'fdi'),
        'status': s('status', 'completed'),
        'notes': s('notes'),
        'materials': data['materials'] as String?,
        'performedAt': t('performedAt'),
      };
    case 'treatment_plan_line_items':
      return {
        ...common,
        'patientId': s('patientId'),
        'treatmentPlanId': s('treatmentPlanId'),
        'procedureCatalogId': data['procedureCatalogId'] as String?,
        'procedureName': s('procedureName'),
        'toothNumbers': s('toothNumbers', '[]'),
        'estimatedPrice': (data['estimatedPrice'] as num?)?.toDouble() ?? 0,
        'sequence': whole('sequence') ?? 0,
        'status': s('status', 'proposed'),
      };
    case 'sterilization_log_entries':
      return {
        ...common,
        'cycleDate': t('cycleDate'),
        'operatorName': s('operatorName'),
        'loadDescription': s('loadDescription'),
        'result': s('result', 'pass'),
        'notes': s('notes'),
        'autoclaveName': s('autoclaveName'),
        'cycleNumber': whole('cycleNumber') ?? 0,
        'program': s('program'),
        'temperatureC': whole('temperatureC'),
        'pressureKpa': whole('pressureKpa'),
        'holdMinutes': whole('holdMinutes'),
        'chemicalIndicator': s('chemicalIndicator', 'not_used'),
        'biologicalIndicator': s('biologicalIndicator', 'not_used'),
        'overrideReason': s('overrideReason'),
        'createdBy': s('createdBy'),
        'editedAt': whole('editedAt'),
        'editedBy': s('editedBy'),
        'correctionNote': s('correctionNote'),
      };
    default:
      throw ArgumentError('Unsupported dental collection: $collection');
  }
}
