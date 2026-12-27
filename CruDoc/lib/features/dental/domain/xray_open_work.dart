/// Problems a dentist confirmed on an X-ray, for the "still to do" list.
library;

import 'package:doctor_management_app/features/dental/data/models/tooth_chart_entry_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/untreated.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';

/// What [studies] show that the chart would count as needing care. Only what
/// a dentist accepted or drew: never a waiting suggestion, and never a
/// measured bone level on its own.
List<XrayFinding> xrayOpenWork(Iterable<RadStudy> studies) => [
  for (final s in studies)
    // A clinical photo is not a film.
    if (s.patientId.isNotEmpty && s.modality != RadModality.photo)
      for (final m in radToothMarks(s))
        if (m.confirmed &&
            !m.finding.isRejected &&
            m.source != RadMarkSource.measured &&
            DentalChart.isValid(m.tooth))
          if (radChartFor(m.finding.kind).condition case final condition?)
            if (untreatedCounts(
              m.tooth,
              ToothChartEntryModel(
                id: m.id,
                doctorId: '',
                patientId: s.patientId,
                toothNumber: m.tooth,
                condition: condition.name,
                recordedAt: s.studyDate,
                createdAt: s.studyDate,
                updatedAt: s.studyDate,
              ),
            ))
              XrayFinding(
                patientId: s.patientId,
                tooth: m.tooth,
                condition: condition,
                at: s.studyDate,
              ),
];
