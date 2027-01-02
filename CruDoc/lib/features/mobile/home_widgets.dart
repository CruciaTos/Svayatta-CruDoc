import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/services/home_widget_channel.dart';
import 'package:doctor_management_app/core/startup/startup_cover.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_builder.dart';
import 'package:doctor_management_app/features/dashboard/domain/dashboard_models.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/mobile/home_quick_actions.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/mobile/plant/money_plant.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_layer.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';

/// How many days after today the widgets know about, so they stay right in
/// the morning before CruDoc is opened.
const _daysAhead = 7;

/// What the home-screen widgets show (CruWidgets.kt reads it), or null while
/// something they need is still loading. The same numbers as Home: it is
/// built from [data], never counted again here.
Map<String, Object?>? buildHomeWidgetData({
  required DashboardData data,
  required bool schedule,
  required bool money,
  required List<HomeAction> actions,
  Map<String, DateTime> arrivedAt = const {},
  List<Visit> upcoming = const [],
  Map<String, Patient> patients = const {},
}) {
  final items = data.schedule;
  final takings = data.collections;
  if (schedule && items == null) return null;
  if (money && takings == null) return null;

  final now = data.now;
  final tomorrow = DateTime(now.year, now.month, now.day + 1);
  final end = DateTime(now.year, now.month, now.day + 1 + _daysAhead);
  final next = data.upNext?.entryId;

  return {
    'schedule': schedule,
    'nextId': schedule && next != null ? 'q_$next' : null,
    'rows': [
      if (schedule) ...[
        for (final i in items!)
          {
            'id': i.id,
            'at': i.time.millisecondsSinceEpoch,
            'name': i.name,
            'detail': _detail(i.reason, i.kindLabel),
            'state': i.status.isNow ? 'now' : i.status.name,
            'since': i.status == ScheduleStatus.waiting
                ? arrivedAt[i.queueEntryId]?.millisecondsSinceEpoch
                : null,
            'token': i.tokenNumber,
            'patientId': i.patient?.id,
            'phone': _phone(i.patient),
            'maps': i.mapsUrl,
          },
        for (final v
            in upcoming
                .where(
                  (v) =>
                      !v.isDeleted &&
                      v.status == VisitStatus.scheduled &&
                      !v.scheduledStart.isBefore(tomorrow) &&
                      v.scheduledStart.isBefore(end),
                )
                .toList()
              ..sort((a, b) => a.scheduledStart.compareTo(b.scheduledStart)))
          if (patients[v.patientId] case final p?)
            {
              'id': 'v_${v.id}',
              'at': v.scheduledStart.millisecondsSinceEpoch,
              'name': p.fullName.trim(),
              'detail': _detail(
                v.treatmentType,
                v.visitType == VisitType.home ? 'Home visit' : null,
              ),
              'state': 'booked',
              'patientId': p.id,
              'phone': _phone(p),
              'maps': homeVisitMapsUrl(v),
            },
      ],
    ],
    'money': money
        ? {
            'day': _day(now),
            'today': data.collected!.today,
            'lastWeek': data.collected!.sameDayLastWeek,
            'days': [
              for (final d in takings!.days)
                {'day': _day(d.date), 'amount': d.amount},
            ],
          }
        : null,
    'actions': [
      for (final a in actions.take(8)) {'id': a.id, 'label': a.label},
    ],
  };
}

String? _detail(String? reason, String? kind) {
  final text = [
    for (final s in [reason, kind])
      if (s != null && s.trim().isNotEmpty) s.trim(),
  ].join(' · ');
  return text.isEmpty ? null : text;
}

String? _phone(Patient? p) {
  final phone = p?.phone.trim() ?? '';
  return phone.isEmpty ? null : phone;
}

String _day(DateTime d) =>
    '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';

/// Every [PlantSprig] of [plant], one below the other on a see-through sheet.
/// The widgets cut it up and put the leaves on the light of the hour.
Future<Uint8List> plantSprigsPng(MoneyPlant plant, DateTime now) async {
  const scale = 3.0;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)..scale(scale);
  var width = 0.0;
  var height = 0.0;
  for (final sprig in PlantSprig.values) {
    canvas.save();
    canvas.translate(0, height);
    canvas.clipRect(Offset.zero & sprig.card);
    paintPlantSprig(canvas, plant, now, sprig);
    canvas.restore();
    width = math.max(width, sprig.card.width);
    height += sprig.card.height;
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(
    (width * scale).round(),
    (height * scale).round(),
  );
  picture.dispose();
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return png!.buffer.asUint8List();
}

/// Keeps the home-screen widgets in step with Home, and does what a tap on
/// one asks for. Sits right around the shell, so a tap that starts the app
/// waits until there is a screen to act on.
class HomeWidgetsHost extends ConsumerStatefulWidget {
  const HomeWidgetsHost({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<HomeWidgetsHost> createState() => _HomeWidgetsHostState();
}

class _HomeWidgetsHostState extends ConsumerState<HomeWidgetsHost> {
  Timer? _debounce;
  String? _sent;

  /// The look of the plant last sent.
  (int, String, int)? _plantSent;

  /// Actions whose form is still open, so a second tap doesn't stack another.
  final _open = <String>{};

  @override
  void initState() {
    super.initState();
    if (!HomeWidgetChannel.supported) return;
    // The dashboard's clock ticks every 30 s, so this also sees midnight.
    ref.listenManual(
      dashboardDataProvider,
      (_, _) => _soon(),
      fireImmediately: true,
    );
    ref.listenManual(moneyPlantProvider, (_, _) => _soon());
    ref.listenManual(upcomingVisitsProvider, (_, _) => _soon());
    ref.listenManual(doctorEnabledModulesStreamProvider, (_, _) => _soon());
    ref.listenManual(clinicAccessProvider, (_, _) => _soon());
    HomeWidgetChannel.onAction(_run);
    StartupCover.afterReveal.then((_) async {
      if (!mounted) return;
      final action = await HomeWidgetChannel.takeAction();
      if (action != null) _run(action);
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    HomeWidgetChannel.onAction(null);
    super.dispose();
  }

  void _soon() {
    // Not pushed back by later changes: a busy clinic must not starve it.
    if (_debounce?.isActive ?? false) return;
    _debounce = Timer(const Duration(seconds: 1), _send);
  }

  /// The plan's modules, less what this person's role leaves out.
  List<String> _modules() {
    final all =
        ref.read(doctorEnabledModulesStreamProvider).value ??
        DoctorFeatureGuard.offlineFallback;
    final access = ref.read(clinicAccessProvider).value;
    return access == null
        ? all
        : [
            for (final m in all)
              if (access.allowsModule(m)) m,
          ];
  }

  List<HomeAction> _actions(List<String> modules) => homeQuickActions(
    modules,
    billing: ref.read(clinicCanProvider(ClinicPermission.billing)),
    phone: !usesDesktopLayout(context),
  );

  void _send() {
    if (!mounted || DemoSessionService.isDemoMode) return;
    final modules = _modules();
    bool on(String m) => DoctorFeatureGuard.isEnabled(modules, m);
    final data = buildHomeWidgetData(
      data: ref.read(dashboardDataProvider),
      schedule: on('appointments') || on('queue'),
      money:
          on('revenue') &&
          ref.read(clinicCanProvider(ClinicPermission.revenue)),
      actions: _actions(modules),
      arrivedAt: {
        for (final e in ref.read(todaysQueueProvider).value ?? const [])
          e.id: e.checkedInAt,
      },
      upcoming: ref.read(upcomingVisitsProvider).value ?? const [],
      patients: ref.read(patientsByIdProvider).value ?? const {},
    );
    if (data == null) return;
    _sendPlant();
    final json = jsonEncode(data);
    if (json == _sent) return;
    _sent = json;
    HomeWidgetChannel.setData(
      jsonEncode({...data, 'updatedAt': DateTime.now().millisecondsSinceEpoch}),
    );
  }

  Future<void> _sendPlant() async {
    final plant = ref.read(moneyPlantProvider).value;
    if (plant == null) return;
    final now = DateTime.now();
    // Its vines are full by then, so later stages look the same.
    final stage = math.min(plant.stageAt(now), plantStartStage);
    final look = (plant.seed, plant.variety.name, stage);
    if (look == _plantSent) return;
    _plantSent = look;
    try {
      await HomeWidgetChannel.setPlant(await plantSprigsPng(plant, now));
    } catch (e) {
      debugPrint('[HomeWidgets] plant: $e');
    }
  }

  Future<void> _run(String action) async {
    if (!mounted || !_open.add(action)) return;
    try {
      // A widget tap opens its target (maybe the camera) only once unlocked.
      if (!await AppLockController.whenUnlocked() || !mounted) return;
      if (action == 'schedule') {
        _goTo(DesktopTab.appointments, () {
          ref.read(mobileTabSwitcherProvider)?.call(MobileTab.schedule);
        });
      } else if (action == 'revenue') {
        _goTo(DesktopTab.revenue, () => openMobileRevenue(ref));
      } else if (action.startsWith('patient:')) {
        final id = action.substring('patient:'.length);
        final all = await ref.read(patientsStreamProvider.future);
        final patient = all.where((p) => p.id == id).firstOrNull;
        if (patient != null && mounted) {
          DashboardActions.openPatient(context, patient);
        }
      } else if (action.startsWith('do:')) {
        final id = action.substring('do:'.length);
        final actions = _actions(_modules());
        final found =
            actions.where((a) => a.id == id).firstOrNull ??
            // A widget not redrawn since Check in became part of booking.
            (id == 'checkin'
                ? actions.where((a) => a.id == 'book').firstOrNull
                : null);
        if (!mounted) return;
        await found?.run(context, ref);
      }
    } catch (e) {
      debugPrint('[HomeWidgets] $action: $e');
    } finally {
      _open.remove(action);
    }
  }

  /// Shows a tab, closing what lies over it. A screen that refuses to close
  /// (unsaved work) stays, and the person decides.
  void _goTo(int desktopTab, VoidCallback phone) {
    final nav = Navigator.of(context, rootNavigator: true);
    while (nav.canPop()) {
      late Route<dynamic> top;
      nav.popUntil((r) {
        top = r;
        return true;
      });
      if (top.popDisposition == RoutePopDisposition.doNotPop) return;
      nav.pop();
    }
    final shell = ref.read(shellNavigatorProvider);
    if (shell != null && shell(desktopTab)) return;
    phone();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
