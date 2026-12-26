import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/services/feature_switches.dart';
import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/features/dashboard/presentation/dashboard_actions.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/therapy/domain/home_report.dart';

/// Brings what patients marked on their exercise page into their records.
class HomeReportSync {
  HomeReportSync({
    required this.repo,
    required this.clinicId,
    CallableClient? client,
  }) : _client = client ?? CallableClient();

  final DentalRecordsRepository repo;
  final String clinicId;
  final CallableClient _client;

  /// The server's clock at the last full read: only newer pages come again.
  int _since = 0;

  /// One record per patient, whichever device brings it in.
  static String recordId(String patientId) => 'home_$patientId';

  /// Answers with how many patients had something new.
  Future<int> pull({String? patientId}) async {
    if (clinicId.isEmpty) return 0;
    final result = await _client.call('careReports', {
      'clinicId': clinicId,
      if (patientId != null) 'patientId': patientId else 'since': _since,
    }, timeout: const Duration(seconds: 30));
    if (result is! Map) return 0;
    final changed = <DentalRecord>[];
    for (final raw in result['patients'] as List? ?? const []) {
      if (raw is! Map) continue;
      final id = '${raw['patientId'] ?? ''}';
      if (id.isEmpty) continue;
      if (await _healthForm(id, raw['health']) case final r?) changed.add(r);
      // Nothing marked yet: only their health questions came.
      if (raw['days'] case final Map<dynamic, dynamic> d when d.isEmpty) {
        continue;
      }
      final sent = HomeReport.fromData(Map<String, dynamic>.from(raw));
      final old = await repo.byId(recordId(id));
      final data =
          (old == null ? sent : HomeReport.fromData(old.data).mergedWith(sent))
              .toData();
      if (old != null && jsonEncode(old.data) == jsonEncode(data)) continue;
      final now = DateTime.now();
      changed.add(
        DentalRecord(
          id: recordId(id),
          patientId: id,
          kind: RecKind.physioHomeReport,
          data: data,
          recordedAt: now,
          createdAt: old?.createdAt ?? now,
          updatedAt: now,
        ),
      );
    }
    await repo.saveMany(clinicId, changed);
    if (patientId == null && result['now'] is num) {
      _since = (result['now'] as num).toInt();
    }
    return {for (final r in changed) r.patientId}.length;
  }

  /// One record per patient, whichever device sent the questions or brings
  /// the answers in.
  static String healthFormId(String patientId) => 'healthform_$patientId';

  /// The health questions they sent back, when they are new here.
  Future<DentalRecord?> _healthForm(String patientId, Object? raw) async {
    if (raw is! Map) return null;
    final ms = raw['at'];
    if (ms is! num) return null;
    final at = DateTime.fromMillisecondsSinceEpoch(ms.toInt());
    final old = await repo.byId(healthFormId(patientId));
    if (old?.str('at') == at.toIso8601String()) return null;
    return healthFormRecord(patientId, old, {
      ...?old?.data,
      'at': at.toIso8601String(),
      'answers': {
        if (raw['answers'] case final Map<dynamic, dynamic> a)
          for (final e in a.entries) '${e.key}': e.value == true,
      },
      'medicines': '${raw['medicines'] ?? ''}',
      'allergies': '${raw['allergies'] ?? ''}',
    });
  }

  static DentalRecord healthFormRecord(
    String patientId,
    DentalRecord? old,
    Map<String, dynamic> data,
  ) {
    final now = DateTime.now();
    return DentalRecord(
      id: healthFormId(patientId),
      patientId: patientId,
      kind: RecKind.healthForm,
      data: data,
      recordedAt: now,
      createdAt: old?.createdAt ?? now,
      updatedAt: now,
    );
  }
}

final homeReportSyncProvider = Provider<HomeReportSync>(
  (ref) => HomeReportSync(
    repo: ref.watch(dentalRecordsRepoProvider),
    clinicId: ref.watch(dentalDoctorIdProvider),
  ),
);

/// How one patient is doing at home; null when they reported nothing lately.
final homeProgressProvider = Provider.autoDispose.family<HomeProgress?, String>(
  (ref, patientId) {
    if (!ref.watch(featureOnProvider(FeatureSwitch.homeReports))) return null;
    List<DentalRecord> of(String kind) =>
        ref
            .watch(patientRecordsProvider((patientId: patientId, kind: kind)))
            .value ??
        const [];
    final r = of(RecKind.physioHomeReport).firstOrNull;
    if (r == null) return null;
    return homeProgress(
      HomeReport.fromData(r.data),
      now: DateTime.now(),
      names: homeExerciseNames([
        ...of(RecKind.physioSession),
        ...of(RecKind.physioHep),
      ]),
    );
  },
);

/// What each exercise was called when it was given.
Map<String, String> homeExerciseNames(Iterable<DentalRecord> given) => {
  for (final r in given)
    for (final e
        in r.data[r.kind == RecKind.physioHep ? 'items' : 'exercises']
                as List? ??
            const [])
      if (e is Map) '${e['exerciseId']}': '${e['name']}',
};

/// Reads the patients' answers when the app opens or comes back, and every
/// half hour while it is open. For physios and dentists only.
class HomeReportWatcher extends ConsumerStatefulWidget {
  const HomeReportWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<HomeReportWatcher> createState() => _HomeReportWatcherState();
}

class _HomeReportWatcherState extends ConsumerState<HomeReportWatcher>
    with WidgetsBindingObserver {
  static const _every = Duration(minutes: 30);
  Timer? _timer;
  DateTime? _last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PushNotifications.instance.setRoute('care_pain', _fromNotification);
    _timer = Timer.periodic(_every, (_) => _look());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PushNotifications.instance.clearRoute('care_pain', _fromNotification);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _look();
  }

  /// "A patient reported high pain": opens that patient.
  Future<void> _fromNotification(Map<String, dynamic> data) async {
    final id = data['patientId'];
    if (id is! String || !mounted || !_wanted) return;
    try {
      await ref.read(homeReportSyncProvider).pull(patientId: id);
    } catch (_) {}
    if (!mounted) return;
    final patient = ref
        .read(patientsStreamProvider)
        .value
        ?.where((p) => p.id == id)
        .firstOrNull;
    if (patient != null) DashboardActions.openPatient(context, patient);
  }

  /// Physios send exercises and health questions, dentists the questions.
  static final _senders = [isPhysiotherapyProvider, isDentistProvider];

  bool get _wanted =>
      ref.read(featureOnProvider(FeatureSwitch.homeReports)) &&
      _senders.any(ref.read) &&
      ref.read(clinicCanProvider(ClinicPermission.clinicalView));

  /// The feature switches first: this one may have been turned off or on.
  Future<void> _look() async {
    if (!mounted) return;
    await ref.read(featureSwitchesProvider.notifier).refresh();
    await _pull();
  }

  Future<void> _pull() async {
    if (!mounted || !_wanted) return;
    final now = DateTime.now();
    if (_last != null && now.difference(_last!) < _every ~/ 2) return;
    _last = now;
    try {
      await ref.read(homeReportSyncProvider).pull();
    } catch (_) {
      // Offline, or a server without it yet: the next round tries again.
    }
  }

  @override
  Widget build(BuildContext context) {
    // The specialty is known a moment after the app opens.
    for (final p in _senders) {
      ref.listen(p, (_, on) {
        if (on) unawaited(_pull());
      });
    }
    if (_last == null && _senders.any(ref.watch)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _pull());
    }
    return widget.child;
  }
}
