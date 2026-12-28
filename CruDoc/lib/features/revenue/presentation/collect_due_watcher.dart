import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/services/push_notifications.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/revenue/data/collect_later.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/revenue/domain/collect_due.dart';
import 'package:doctor_management_app/features/revenue/presentation/session_collect_screen.dart';
import 'package:doctor_management_app/features/revenue/repo/invoice_repo.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_extras_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// After a visit is finished and not paid, asks "Collect payment?" and keeps
/// reminding until it is paid, marked "No charge" or the visit is reopened.
/// Every way of finishing arrives through [VisitRepository.finishedUnpaid].
/// The patient's own WhatsApp reminder is the server's job.
class CollectDueWatcher extends ConsumerStatefulWidget {
  const CollectDueWatcher({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<CollectDueWatcher> createState() => _CollectDueWatcherState();
}

class _CollectDueWatcherState extends ConsumerState<CollectDueWatcher> {
  /// An untouched question folds into a notification, as "Later".
  static const _foldAfter = Duration(seconds: 20);

  StreamSubscription<Visit>? _finished;
  AppLifecycleListener? _lifecycle;

  /// Reminders timed here, on a device that cannot schedule them.
  final _timers = <String, Timer>{};
  final _nudges = <String, StreamSubscription<bool>>{};

  /// Visits whose WhatsApp reminder the server is waiting to send.
  final _whatsApp = <String>{};
  bool _watchingMoney = false;

  OverlayEntry? _card;
  CollectDue? _asking;
  Timer? _fold;

  /// One change to the tracked list at a time.
  Future<void> _last = Future.value();

  Future<void> _inTurn(Future<void> Function() work) => _last = _last
      .then((_) async {
        if (mounted) await work();
      })
      .catchError((Object e, StackTrace st) {
        debugPrint('collect payment follow-up failed: $e\n$st');
      });

  @override
  void initState() {
    super.initState();
    PushNotifications.instance.setRoute(kCollectNoticeType, _fromNotification);
    unawaited(PushNotifications.instance.ensureInitialized());
    _finished = VisitRepository.finishedUnpaid.listen(
      (v) => _inTurn(() => _onFinished(v)),
    );
    _lifecycle = AppLifecycleListener(onResume: () => _inTurn(_settle));
    unawaited(_inTurn(_restore));
  }

  @override
  void dispose() {
    PushNotifications.instance.clearRoute(
      kCollectNoticeType,
      _fromNotification,
    );
    _finished?.cancel();
    _lifecycle?.dispose();
    for (final t in _timers.values) {
      t.cancel();
    }
    for (final s in _nudges.values) {
      s.cancel();
    }
    _closeCard();
    super.dispose();
  }

  Future<bool> _mayCollect() async {
    if (ref.read(clinicAccessProvider).value == null) {
      try {
        await ref.read(clinicAccessProvider.future);
      } catch (e) {
        debugPrint('clinic access unavailable: $e');
      }
    }
    return mounted && ref.read(clinicCanProvider(ClinicPermission.revenue));
  }

  /// Whether money is still to be taken; null when it could not be checked.
  Future<bool?> _owes(String visitId) async {
    try {
      final visit = await ref.read(visitRepositoryProvider).getVisit(visitId);
      if (visit == null || !stillCollectable(visit)) return false;
      final bills = InvoiceRepository();
      final invoices = await bills.watchInvoices().first.timeout(
        const Duration(seconds: 5),
        onTimeout: bills.localInvoices,
      );
      final entries = await ref
          .read(revenueRepositoryProvider)
          .watchRevenueEntries()
          .first;
      final packages = await ref
          .read(dentalRecordsRepoProvider)
          .forPatient(
            ref.read(dentalDoctorIdProvider),
            visit.patientId,
            RecKind.physioPackage,
          );
      return visitOwes(
        visit,
        invoices: invoices,
        entries: entries,
        packages: sessionPackages(packages),
        now: DateTime.now(),
      );
    } catch (e) {
      debugPrint('could not check the payment for a visit: $e');
      return null;
    }
  }

  Future<void> _onFinished(Visit visit) async {
    if (!await _mayCollect() || await _owes(visit.id) != true) return;
    final patient = await ref
        .read(patientRepositoryProvider)
        .getPatient(visit.patientId);
    final due = CollectDue(
      visitId: visit.id,
      patientName: patient?.fullName ?? '',
      finishedAt: DateTime.now(),
    );
    await CollectStore.put(due);
    await _track(due);
    if (!mounted) return;
    // The next patient's question takes the place of an unanswered one.
    final earlier = _asking;
    _closeCard();
    if (earlier != null) await CollectNotices.now(earlier);
    if (mounted) _showCard(due);
  }

  /// Sets the 20-minute reminder and follows the server's WhatsApp one.
  Future<void> _track(CollectDue due) async {
    final id = due.visitId;
    _watchMoney();
    await CollectNotices.schedule(due, whatsApp: _whatsApp.contains(id));
    if (!mounted) return;
    _nudges[id] ??= watchCollectWhatsApp(id).listen((on) {
      if (on == _whatsApp.contains(id)) return;
      on ? _whatsApp.add(id) : _whatsApp.remove(id);
      unawaited(CollectNotices.schedule(due, whatsApp: on));
    }, onError: (Object e) => debugPrint('payment reminder state: $e'));
    final at = collectReminderAt(due, DateTime.now());
    if (!CollectNotices.canSchedule && at != null) {
      _timers[id]?.cancel();
      _timers[id] = Timer(
        at.difference(DateTime.now()),
        () => _inTurn(() => _remindHere(due)),
      );
    }
  }

  /// Payments and reopened visits end the reminders, however they happen
  /// (this screen, Undo, another device).
  void _watchMoney() {
    if (_watchingMoney || !mounted) return;
    _watchingMoney = true;
    ref.listenManual(allVisitsProvider, (_, _) => _inTurn(_settle));
    ref.listenManual(recentRevenueEntriesProvider, (_, _) => _inTurn(_settle));
  }

  Future<void> _restore() async {
    for (final due in await CollectStore.read()) {
      if (!mounted) return;
      await _track(due);
    }
    await _settle();
  }

  Future<void> _settle() async {
    for (final due in await CollectStore.read()) {
      if (!mounted) return;
      if (await _owes(due.visitId) == false) await _drop(due.visitId);
    }
  }

  Future<void> _drop(String visitId) async {
    _timers.remove(visitId)?.cancel();
    unawaited(_nudges.remove(visitId)?.cancel() ?? Future<void>.value());
    _whatsApp.remove(visitId);
    if (_asking?.visitId == visitId) _closeCard();
    await CollectStore.remove(visitId);
    await CollectNotices.cancel(visitId);
  }

  void _showCard(CollectDue due) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) {
      unawaited(CollectNotices.now(due));
      return;
    }
    _asking = due;
    final card = OverlayEntry(
      builder: (_) => CollectCard(
        key: ValueKey(due.visitId),
        patientName: due.patientName,
        onCollect: () {
          _closeCard();
          unawaited(_openCollect(due));
        },
        onLater: () => _later(due),
        onNoCharge: () {
          _closeCard();
          unawaited(_inTurn(() => _noCharge(due)));
        },
      ),
    );
    _card = card;
    overlay.insert(card);
    _fold = Timer(_foldAfter, () => _later(due));
  }

  void _closeCard() {
    _fold?.cancel();
    _card
      ?..remove()
      ..dispose();
    _card = null;
    _asking = null;
  }

  void _later(CollectDue due) {
    if (_asking?.visitId != due.visitId) return;
    _closeCard();
    unawaited(_inTurn(() => _notifyIfOwed(due)));
  }

  Future<void> _notifyIfOwed(CollectDue due) async {
    if (await _owes(due.visitId) == false) return _drop(due.visitId);
    await CollectNotices.now(due);
  }

  Future<void> _openCollect(CollectDue due) async {
    try {
      final visit = await ref
          .read(visitRepositoryProvider)
          .getVisit(due.visitId);
      if (!mounted || visit == null) return;
      await openSessionCollect(
        context,
        patientName: due.patientName,
        visits: [visit],
      );
    } catch (e) {
      if (mounted) {
        AppNotice.error(context, "Couldn't open the payment.", error: e);
      }
      return;
    }
    // Closed without recording: say it again as a notification.
    await _inTurn(() => _notifyIfOwed(due));
  }

  Future<void> _noCharge(CollectDue due) async {
    final repo = ref.read(visitRepositoryProvider);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final visit = await repo.getVisit(due.visitId);
      if (visit == null || !stillCollectable(visit)) {
        await _drop(due.visitId);
        return;
      }
      final undo = await noChargeVisit(repo, visit);
      await _drop(due.visitId);
      AppNotices.undo(
        due.patientName.isEmpty
            ? 'No charge'
            : 'No charge for ${due.patientName}',
        () async {
          await undo();
          await _inTurn(() async {
            await CollectStore.put(due);
            await _track(due);
          });
        },
        messenger: messenger,
      );
    } catch (e) {
      if (mounted) {
        AppNotice.error(
          context,
          "Couldn't save No charge. Try again.",
          error: e,
        );
      }
    }
  }

  Future<void> _stopReminder(String visitId) async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await setCollectReminderOff(visitId);
      messenger?.showIsland(
        const SnackBar(content: Text('No WhatsApp reminder will be sent')),
      );
    } catch (e) {
      if (mounted) {
        AppNotice.error(
          context,
          "Couldn't stop the reminder. Try again.",
          error: e,
        );
      }
    }
  }

  /// The 20-minute reminder on a device that shows notices only while open.
  Future<void> _remindHere(CollectDue due) async {
    if (await _owes(due.visitId) != true) return;
    final whatsApp = _whatsApp.contains(due.visitId);
    await CollectNotices.remind(due, whatsApp: whatsApp);
    if (!AppNotices.hosted) return;
    AppNotices.show(
      AppNotice(
        text: collectNotice(due, reminder: true).title,
        actionLabel: 'Received',
        onAction: () => unawaited(_openCollect(due)),
        secondLabel: whatsApp ? "Don't send" : 'No charge',
        onSecond: () => unawaited(
          whatsApp ? _stopReminder(due.visitId) : _inTurn(() => _noCharge(due)),
        ),
        duration: const Duration(seconds: 20),
        waits: true,
      ),
    );
  }

  void _fromNotification(Map<String, dynamic> data) {
    final id = data['visitId'];
    if (id is! String || id.isEmpty || !mounted) return;
    unawaited(_openFromNotification(id, data['do']));
  }

  Future<void> _openFromNotification(String visitId, Object? action) async {
    if (!await _mayCollect()) return;
    if (action == kCollectOffAction) return _stopReminder(visitId);
    if (await _owes(visitId) == false) {
      await _inTurn(() => _drop(visitId));
      if (mounted) {
        ScaffoldMessenger.maybeOf(
          context,
        )?.showIsland(const SnackBar(content: Text('Nothing left to collect')));
      }
      return;
    }
    try {
      var due = (await CollectStore.read())
          .where((d) => d.visitId == visitId)
          .firstOrNull;
      if (due == null) {
        final visit = await ref.read(visitRepositoryProvider).getVisit(visitId);
        if (visit == null || !mounted) return;
        final patient = await ref
            .read(patientRepositoryProvider)
            .getPatient(visit.patientId);
        due = CollectDue(
          visitId: visitId,
          patientName: patient?.fullName ?? '',
          finishedAt: visit.updatedAt,
        );
      }
      if (!mounted) return;
      if (_asking?.visitId == visitId) _closeCard();
      if (action == kCollectNoChargeAction) {
        final asked = due;
        await _inTurn(() => _noCharge(asked));
      } else {
        await _openCollect(due);
      }
    } catch (e) {
      if (mounted) {
        AppNotice.error(context, "Couldn't open the payment.", error: e);
      }
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// The question over whatever is on screen. Not a dialog: it never blocks
/// calling the next patient.
class CollectCard extends StatelessWidget {
  const CollectCard({
    super.key,
    required this.patientName,
    required this.onCollect,
    required this.onLater,
    required this.onNoCharge,
  });

  final String patientName;
  final VoidCallback onCollect;
  final VoidCallback onLater;
  final VoidCallback onNoCharge;

  static const double _desktopWidth = 360;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final media = MediaQuery.of(context);
    final desktop = usesDesktopLayout(context);
    return Positioned(
      left: desktop ? null : CruSpace.s12,
      right: desktop ? CruSpace.s24 : CruSpace.s12,
      width: desktop ? _desktopWidth : null,
      // Clear of the phone's bottom bar.
      bottom:
          media.viewPadding.bottom +
          media.viewInsets.bottom +
          (desktop ? CruSpace.s24 : CruSpace.s32 * 3),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: CruMotion.of(context, const Duration(milliseconds: 220)),
        curve: Curves.easeOutCubic,
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(
            offset: Offset(0, (1 - t) * CruSpace.s16),
            child: child,
          ),
        ),
        child: Dismissible(
          key: const ValueKey('collect-card'),
          direction: DismissDirection.down,
          onDismissed: (_) => onLater(),
          child: Material(
            type: MaterialType.transparency,
            child: CruCard(
              padding: const EdgeInsets.all(CruSpace.s12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(CruSpace.s4),
                    child: Text(
                      patientName.isEmpty
                          ? 'Visit finished'
                          : 'Visit finished: $patientName',
                      style: CruType.row.tint(c.label),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(height: CruSpace.s8),
                  CruButton(
                    label: 'Collect payment',
                    icon: CruIcons.rupee,
                    expand: true,
                    onPressed: onCollect,
                  ),
                  const SizedBox(height: CruSpace.s8),
                  Row(
                    children: [
                      Expanded(
                        child: CruButton(
                          label: 'Later',
                          kind: CruButtonKind.inset,
                          expand: true,
                          onPressed: onLater,
                        ),
                      ),
                      const SizedBox(width: CruSpace.s8),
                      Expanded(
                        child: CruButton(
                          label: 'No charge',
                          kind: CruButtonKind.inset,
                          expand: true,
                          onPressed: onNoCharge,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
