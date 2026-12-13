import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/presentation/files_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/voice/domain/voice_navigation.dart';

/// What the Curo chat needs to run the phone's tools for the server: the
/// tool context for where the person is now, and a hook for when a tool
/// opened something (the chat steps aside so it shows).
class CuroToolHost {
  const CuroToolHost({required this.context, required this.onNavigated});

  final AiToolContext Function() context;
  final VoidCallback onNavigated;

  /// Built by the chat panel, which owns a [BuildContext] for opening pages.
  factory CuroToolHost.of(
    WidgetRef ref,
    BuildContext Function() context, {
    required VoidCallback onNavigated,
  }) {
    Future<void> navigate(
      String target, {
      Map<String, Object?> args = const {},
    }) async {
      if (target == 'patient' || target.startsWith('report:')) {
        final id = args['patientId'];
        if (id is! String) return;
        final patient = await ref.read(patientRepositoryProvider).getPatient(id);
        final ctx = context();
        if (patient == null || !ctx.mounted) return;
        onNavigated();
        DashboardActions.openPatient(ctx, patient);
        return;
      }
      if (target.startsWith('file:')) {
        final id = args['fileId'];
        if (id is! String) return;
        final file = await FilesRepository.instance.file(id);
        if (file == null) return;
        final owner = await ref
            .read(patientRepositoryProvider)
            .getPatient(file.patientId);
        final ctx = context();
        if (!ctx.mounted) return;
        onNavigated();
        await FilesActions.open(
          ctx,
          file,
          patientName: owner?.fullName.trim() ?? '',
        );
        return;
      }
      final tab = targetFromOption(target)?.tab;
      if (tab == null) return;
      final desktop = ref.read(shellNavigatorProvider);
      if (desktop != null) {
        onNavigated();
        desktop(tab);
        return;
      }
      final phone = ref.read(mobileTabSwitcherProvider);
      final phoneTab = switch (tab) {
        DesktopTab.dashboard => MobileTab.home,
        DesktopTab.appointments || DesktopTab.queue => MobileTab.schedule,
        DesktopTab.patients => MobileTab.patients,
        DesktopTab.revenue => MobileTab.more,
        _ => null,
      };
      if (phone != null && phoneTab != null) {
        onNavigated();
        phone(phoneTab);
      }
    }

    AiToolContext build() {
      final shell = ref.read(shellNavigatorProvider) != null;
      final details = shell
          ? ref.read(patientsListControllerProvider).detailsId
          : null;
      final onDetails =
          shell &&
          details != null &&
          ref.read(shellCurrentTabProvider) == DesktopTab.patients;
      return AiToolContext(
        read: ref.read,
        invalidate: ref.invalidate,
        access: ref.read(clinicAccessProvider).value,
        navigate: navigate,
        screen: onDetails ? 'patient_details' : _screen(ref, shell),
        openPatientId: onDetails ? details : null,
      );
    }

    return CuroToolHost(context: build, onNavigated: onNavigated);
  }

  static String? _screen(WidgetRef ref, bool shell) {
    if (!shell) {
      return switch (ref.read(mobileCurrentTabProvider)) {
        MobileTab.home => 'dashboard',
        MobileTab.schedule => 'appointments',
        MobileTab.patients => 'patients',
        _ => null,
      };
    }
    return switch (ref.read(shellCurrentTabProvider)) {
      DesktopTab.dashboard => 'dashboard',
      DesktopTab.patients => 'patients',
      DesktopTab.inventory => 'inventory',
      DesktopTab.revenue => 'revenue',
      DesktopTab.appointments => 'appointments',
      DesktopTab.queue => 'queue',
      DesktopTab.campaigns => 'campaigns',
      DesktopTab.files => 'files',
      DesktopTab.settings => 'settings',
      DesktopTab.charting => 'charting',
      DesktopTab.physio => 'physio',
      DesktopTab.todos => 'todos',
      _ => null,
    };
  }
}
