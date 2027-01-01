import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';

import 'package:doctor_management_app/features/radiology/cbct/cbct_viewer_screen.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/fmx_series_view.dart';
import 'package:doctor_management_app/features/radiology/presentation/reports/report_editor_screen.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_screen.dart';
import 'package:doctor_management_app/features/settings/data/appearance_provider.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/stage_page.dart';

/// A full-screen radiology page in the app's colours (Day or Evening).
Route<T> radRoute<T>(Widget page) => CruPageRoute<T>(
  builder: (_) => Consumer(
    builder: (context, ref, _) => Theme(
      data: CruTheme.of(ref.watch(resolvedAppearanceProvider)),
      child: page,
    ),
  ),
);

/// Opens a study in the viewer (CBCT slices page through as a stack).
/// Marks a new study as being read.
Future<void> openRadStudy(
  BuildContext context,
  WidgetRef ref,
  RadStudy s, {
  String? imageId,
}) async {
  unawaited(ref.read(radiologyProvider).openedStudy(s));
  if (ScreenWindows.showIfOpen(context, 'xray:${s.id}')) return;
  if (imageId == null && isFmxSeriesStudy(s)) {
    // A full-mouth series opens in its mount; a film opens from there.
    await Navigator.of(
      context,
      rootNavigator: true,
    ).push(radRoute<void>(FmxSeriesViewScreen(study: s)));
    return;
  }
  await Navigator.of(context, rootNavigator: true).push(
    radRoute<void>(
      RadViewerScreen(studyId: s.id, initialStudy: s, initialImageId: imageId),
    ),
  );
}

/// Opens (or starts) the study's report.
Future<void> openRadReport(BuildContext context, RadStudy s) async {
  if (ScreenWindows.showIfOpen(context, 'report:${s.id}')) return;
  await Navigator.of(
    context,
    rootNavigator: true,
  ).push(radRoute<void>(RadReportEditorScreen(studyId: s.id)));
}

/// Opens a CBCT study in the 3D viewer: an empty stage fades in, and the
/// scan loads on it.
Future<void> openRadCbct3d(BuildContext context, RadStudy s) async {
  if (ScreenWindows.showIfOpen(context, 'cbct:${s.id}')) return;
  await Navigator.of(context, rootNavigator: true).push(
    StageRoute<void>(
      builder: (_) => Consumer(
        builder: (context, ref, _) => Theme(
          data: CruTheme.of(ref.watch(resolvedAppearanceProvider)),
          child: CbctViewerScreen(studyId: s.id),
        ),
      ),
    ),
  );
}
