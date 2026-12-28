import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/data/repositories/dental_repository.dart';
import 'package:doctor_management_app/features/dental/domain/chart_timeline.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/dental/explain3d/mouth_parts.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_dialogs.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';

const _uuid = Uuid();

/// Plain names for plan items the clinic's own list has no entry for.
const _names = {
  'filling': 'Filling',
  'sealant': 'Fissure sealant',
  'bonding': 'Composite bonding',
  'rct': 'Root canal treatment',
  'crown': 'Crown',
  'veneer': 'Veneer',
  'extraction': 'Extraction',
  'implant': 'Dental implant',
  'bridge': 'Bridge',
  'scaling': 'Scaling',
  'deepClean': 'Deep cleaning',
  'gumGraft': 'Gum graft',
  'flapSurgery': 'Gum flap surgery',
  'whitening': 'Teeth whitening',
  'braces': 'Braces',
  'aligners': 'Clear aligners',
};

const _materialNames = {
  'zirconia': 'Zirconia',
  'emax': 'E-max',
  'pfm': 'PFM',
  'metal': 'Metal',
  'gold': 'Gold',
  'composite': 'Composite',
  'amalgam': 'Amalgam',
  'gic': 'GIC',
};

/// Work on a jaw, never on picked teeth.
const _archOnly = {'whitening', 'braces', 'aligners'};

/// Work that can be on a whole jaw when no teeth are picked.
const _jawWide = {
  ..._archOnly,
  'scaling',
  'deepClean',
  'gumGraft',
  'flapSurgery',
};

String _plainName(String type, String? material) {
  final name = _names[type]!;
  final offered = DentalChart.viewerMaterials[type];
  if (offered == null || !offered.contains(material)) return name;
  final made = _materialNames[material]!;
  // On an implant the material is the crown's.
  if (type == 'implant') return '$name ($made crown)';
  return '$made ${name.toLowerCase()}';
}

/// Saves what the dentist does in the 3D view into the tooth chart, the mouth
/// exam and the treatment plan, one write at a time in the order it was done. Lives as long
/// as the full screen.
class Dental3dRecords {
  Dental3dRecords({
    required this.repo,
    required this.records,
    required this.doctorId,
    required this.patientId,
  });

  final DentalRepository repo;
  final DentalRecordsRepository records;
  final String doctorId;
  final String patientId;

  /// The chart row this screen made for a tooth in a visit.
  final _rows = <(String, String?), String>{};

  /// The page's passing id for a plan item, and the saved one.
  final _added = <String, String>{};

  Future<void> _queue = Future.value();

  /// Done when nothing is waiting to be written.
  Future<void> get idle async {
    Future<void> waited;
    do {
      waited = _queue;
      await waited;
    } while (!identical(waited, _queue));
  }

  /// One `CHART_TOOTH`, `CHART_MOUTH`, `PLAN_ADD` or `PLAN_REMOVE` message
  /// from the page. [visit] is where a chart change goes, as things were when it was made.
  Future<void> apply(
    String type,
    Map<dynamic, dynamic> payload, {
    required Visit? visit,
    required List<Visit> visits,
    ToothNumbering numbering = ToothNumbering.fdi,
    ScaffoldMessengerState? messenger,
  }) {
    List<T> list<T>(String key) =>
        (payload[key] as List?)?.whereType<T>().toList() ?? <T>[];
    final fdi = (payload['fdi'] as num?)?.toInt();
    final next = _queue.then((_) async {
      switch (type) {
        case 'CHART_TOOTH':
          if (fdi == null) return;
          await _chartTooth(
            '$fdi',
            payload['condition'] as String?,
            list<String>('surfaces'),
            visit,
            visits,
          );
        case 'CHART_MOUTH':
          await _chartMouth(
            '${payload['part']}',
            list<String>('issues'),
            visit,
            visits,
          );
        case 'PLAN_ADD':
          await _planAdd(
            tempId: payload['id']?.toString(),
            type: '${payload['type']}',
            teeth: list<num>('teeth'),
            arches: list<String>('arches'),
            material: payload['material'] as String?,
            site: payload['site'] as String?,
          );
        case 'PLAN_REMOVE':
          final id = payload['id']?.toString();
          if (id != null) await _planRemove(id, fdi, numbering, messenger);
      }
    });
    _queue = next.catchError((Object _) {});
    return next;
  }

  /// What is wrong with [tooth]: a row as the tooth's own form saves it. This
  /// screen keeps changing the one row it made, and takes it away when the
  /// tooth is back to what it was.
  Future<void> _chartTooth(
    String tooth,
    String? condition,
    List<String> letters,
    Visit? visit,
    List<Visit> visits,
  ) async {
    final picked = DentalChart.condition(condition);
    if (!DentalChart.isValid(tooth) || (condition != null && picked == null)) {
      return;
    }
    final now = DateTime.now();
    final line = ChartTimeline(
      visits,
      await repo.getToothChartForPatient(patientId),
      now: now,
    ).visibleAt(visit?.id).where((e) => e.toothNumber == tooth).toList();
    final key = (tooth, visit?.id);
    final top = line.lastOrNull;
    // Ours only while it is still what the tooth shows.
    final mine = top != null && top.id == _rows[key] ? top : null;
    final before = mine == null
        ? top
        : line.length > 1
        ? line[line.length - 2]
        : null;

    final treatment = DentalChart.treatment(top?.treatment);
    final wanted = letters.toSet();
    bool shows(ToothChartEntryModel row) =>
        setEquals(dental3dSurfaces(row.surface).toSet(), wanted);
    final String? surface;
    if (picked == null) {
      // Surfaces left on a healthy tooth belong to its treatment.
      surface =
          before != null && DentalChart.condition(before.condition) == null
          ? before.surface
          : null;
    } else if (top != null && shows(top)) {
      // As stored: incisal and cervical have no letter of their own.
      surface = top.surface;
    } else if (before != null && shows(before)) {
      surface = before.surface;
    } else {
      // Front teeth (1 to 3) have an edge, not a biting surface.
      final front = const {'1', '2', '3'}.contains(tooth[1]);
      surface = DentalChart.storeSurfaces([
        if (wanted.contains('M')) ToothSurface.mesial,
        if (wanted.contains('D')) ToothSurface.distal,
        if (wanted.contains('O'))
          front ? ToothSurface.incisal : ToothSurface.occlusal,
        if (wanted.contains('B')) ToothSurface.buccal,
        if (wanted.contains('L')) ToothSurface.lingual,
      ]);
    }

    bool same(ToothChartEntryModel? row) =>
        DentalChart.condition(row?.condition) == picked &&
        DentalChart.treatment(row?.treatment) == treatment &&
        setEquals(
          dental3dSurfaces(row?.surface).toSet(),
          dental3dSurfaces(surface).toSet(),
        );

    if (same(before)) {
      if (mine == null) return;
      await repo.deleteToothChartEntry(mine.id);
      _rows.remove(key);
      return;
    }
    if (mine != null) {
      if (same(mine)) return;
      await repo.saveToothChartEntry(
        mine.copyWith(
          condition: picked?.name,
          clearCondition: picked == null,
          surface: surface,
          clearSurface: surface == null,
          updatedAt: now,
          syncStatus: 'pending',
        ),
      );
      return;
    }
    final id = _uuid.v4();
    await repo.saveToothChartEntry(
      ToothChartEntryModel(
        id: id,
        doctorId: doctorId,
        patientId: patientId,
        toothNumber: tooth,
        condition: picked?.name,
        treatment: treatment?.name,
        surface: surface,
        visitId: visit?.id,
        baseEntryId: before?.id ?? '',
        recordedAt: visit?.scheduledStart ?? now,
        createdAt: now,
        updatedAt: now,
        syncStatus: 'pending',
      ),
    );
    _rows[key] = id;
  }

  /// [issues] is everything now on [part]. It goes into the visit's one mouth
  /// exam, which starts as a copy of the newest earlier one, so older
  /// findings carry forward and older visits stay as they were.
  Future<void> _chartMouth(
    String part,
    List<String> issues,
    Visit? visit,
    List<Visit> visits,
  ) async {
    if (!mouthPartNames.containsKey(part)) return;
    final now = DateTime.now();
    final visitId = visit?.id ?? '';
    final cutoff = ChartTimeline(
      visits,
      await repo.getToothChartForPatient(patientId),
      now: now,
    ).cutoff(visit?.id);
    final exams = await records.forPatient(
      doctorId,
      patientId,
      RecKind.mouthExam,
    );
    // Without a visit, the day's own.
    final own = exams
        .where(
          (e) =>
              e.str('visitId') == visitId &&
              (visit != null || DateUtils.isSameDay(e.recordedAt, now)),
        )
        .firstOrNull;
    final shown =
        own ??
        exams
            .where((e) => cutoff == null || e.recordedAt.isBefore(cutoff))
            .firstOrNull;
    final findings = mouthFindings(shown?.data['findings']);
    final next = mouthFindings({part: issues})[part] ?? const <String>[];
    if (setEquals(next.toSet(), {...?findings[part]})) return;
    if (next.isEmpty) {
      findings.remove(part);
    } else {
      findings[part] = next;
    }
    // Kept even when empty: that is what says it has all gone.
    final data = {'visitId': visitId, 'findings': findings};
    await records.save(
      doctorId,
      own?.copyWith(data: data) ??
          DentalRecord.create(
            patientId,
            RecKind.mouthExam,
            data,
            at: visit?.scheduledStart ?? now,
          ),
    );
  }

  /// A proposed plan item, priced from the clinic's list when one entry there
  /// is clearly this work, and at nothing otherwise.
  Future<void> _planAdd({
    required String? tempId,
    required String type,
    required List<num> teeth,
    required List<String> arches,
    required String? material,
    required String? site,
  }) async {
    final mouth = mouthTreatmentNames.containsKey(type);
    if (mouth ? !mouthPartNames.containsKey(site) : !_names.containsKey(type)) {
      return;
    }
    final on = mouth || _archOnly.contains(type)
        ? const <String>[]
        : {
            for (final t in teeth)
              if (DentalChart.isValid('${t.toInt()}') &&
                  !DentalChart.isPrimary('${t.toInt()}'))
                '${t.toInt()}',
          }.toList();
    if (on.isEmpty && !mouth && !_jawWide.contains(type)) return;
    final upper = arches.contains('upper'), lower = arches.contains('lower');
    final jaw = mouth || on.isNotEmpty
        ? null
        : upper == lower
        ? OrthoJaw.both
        : upper
        ? OrthoJaw.upper
        : OrthoJaw.lower;

    final existing = await repo.getTreatmentPlanLineItems(patientId);
    final planned = existing.any((i) {
      final status = TreatmentPlanItemStatus.fromString(i.status);
      if (status != TreatmentPlanItemStatus.proposed &&
          status != TreatmentPlanItemStatus.accepted) {
        return false;
      }
      if (DentalChart.viewerTreatmentFor(i.procedureName) != type) return false;
      if (mouth) return mouthPlanOf(i.procedureName)?.site == site;
      final theirs = {for (final t in i.toothNumbers) t.trim()};
      if (jaw == null) return setEquals(theirs, on.toSet());
      if (theirs.isNotEmpty && !_archOnly.contains(type)) return false;
      return jaw ==
          (DentalChart.orthoJawIn(i.procedureName) ??
              DentalChart.orthoJawOfTeeth(theirs) ??
              OrthoJaw.both);
    });
    if (planned) return;

    final matching = [
      for (final p in await repo.getProcedureCatalog(doctorId))
        if (DentalChart.viewerTreatmentFor(p.name) == type ||
            // The list's "Biopsy" names no place, and still prices one.
            p.name.trim().toLowerCase() ==
                mouthTreatmentNames[type]?.toLowerCase())
          p,
    ];
    var entry = matching.length == 1 ? matching.single : null;
    if (entry == null && material != null) {
      final made = [
        for (final p in matching)
          if (DentalChart.materialIn(p.name, type) == material) p,
      ];
      if (made.length == 1) entry = made.single;
    }
    // An entry that names another material is not this work.
    if (entry != null && material != null) {
      final stated = DentalChart.materialIn(entry.name, type);
      if (stated != null && stated != material) entry = null;
    }

    // A place is said in our own words, so that it can be read back.
    var name = mouth
        ? mouthPlanName(type, site!)
        : entry?.name ?? _plainName(type, material);
    if (type == 'braces') {
      final kind = switch (material) {
        'bracesMetal' => BracesKind.metal,
        'bracesCeramic' => BracesKind.ceramic,
        'bracesColour' => BracesKind.coloured,
        _ => null,
      };
      if (kind != null) name = DentalChart.withBracesKind(name, kind);
    }
    if (type == 'aligners' && material != null) {
      name = DentalChart.withAlignerButtons(name, material == 'alignButtons');
    }
    if (jaw != null) {
      final said = DentalChart.orthoJawIn(name);
      // Braces and aligners always say their jaw; other work when it is one.
      if (type == 'braces' ||
          type == 'aligners' ||
          jaw != OrthoJaw.both ||
          (said != null && said != jaw)) {
        name = DentalChart.withOrthoJaw(name, jaw);
      }
    }

    var price = 0.0;
    final fee = entry?.defaultPrice;
    if (fee != null) {
      final perTooth =
          entry!.requiresToothSelection &&
          type != 'braces' &&
          type != 'aligners';
      price = (fee * (perTooth && on.length > 1 ? on.length : 1))
          .roundToDouble();
    }

    final now = DateTime.now();
    final id = _uuid.v4();
    await repo.saveTreatmentPlanLineItem(
      TreatmentPlanLineItemModel(
        id: id,
        doctorId: doctorId,
        patientId: patientId,
        treatmentPlanId: existing.isEmpty
            ? _uuid.v4()
            : existing.first.treatmentPlanId,
        procedureCatalogId: entry?.id,
        procedureName: name,
        toothNumbers: on,
        estimatedPrice: price,
        sequence: existing.isEmpty
            ? 1
            : existing.map((i) => i.sequence).reduce((a, b) => a > b ? a : b) +
                  1,
        createdAt: now,
        updatedAt: now,
        syncStatus: 'pending',
      ),
    );
    if (tempId != null) _added[tempId] = id;
  }

  /// Takes [fdi] off a plan item that covers several teeth, else the item off
  /// the plan. Both with Undo.
  Future<void> _planRemove(
    String id,
    int? fdi,
    ToothNumbering numbering,
    ScaffoldMessengerState? messenger,
  ) async {
    final bare = id.startsWith('plan_') ? id.substring(5) : id;
    final itemId = _added[id] ?? _added[bare] ?? bare;
    final item = (await repo.getTreatmentPlanLineItems(
      patientId,
    )).where((i) => i.id == itemId).firstOrNull;
    if (item == null) return;
    final teeth = item.toothNumbers;
    if (fdi == null || teeth.length < 2) {
      await planChangeWithUndo(
        messenger,
        [item],
        repo.deleteTreatmentPlanLineItem,
        '${item.procedureName} removed',
      );
      return;
    }
    final rest = [
      for (final t in teeth)
        if (t.trim() != '$fdi') t,
    ];
    if (rest.length == teeth.length) return;
    var price = item.estimatedPrice;
    final entry = (await repo.getProcedureCatalog(
      doctorId,
      includeArchived: true,
    )).where((p) => p.id == item.procedureCatalogId).firstOrNull;
    final fee = entry?.defaultPrice;
    // Only a price that was the list's fee for each tooth is worked out again.
    if (fee != null &&
        entry!.requiresToothSelection &&
        (price - fee * teeth.length).abs() < 1) {
      price = (fee * rest.length).roundToDouble();
    }
    await planChangeWithUndo(
      messenger,
      [item],
      (_) => repo.saveTreatmentPlanLineItem(
        item.copyWith(
          toothNumbers: rest,
          estimatedPrice: price,
          updatedAt: DateTime.now(),
        ),
      ),
      '${DentalChart.teethText(['$fdi'], numbering)} removed from '
      '${item.procedureName}',
    );
  }
}
