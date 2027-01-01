import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/therapy/body/body_view.dart';
import 'package:doctor_management_app/features/therapy/data/body_places.dart';
import 'package:doctor_management_app/features/therapy/data/body_sessions.dart';
import 'package:doctor_management_app/features/therapy/data/health_check.dart';
import 'package:doctor_management_app/features/therapy/data/session_machines.dart';
import 'package:doctor_management_app/features/therapy/data/session_supplies.dart';
import 'package:doctor_management_app/features/therapy/data/supplies_used.dart';
import 'package:doctor_management_app/features/therapy/data/treatment_safety.dart';
import 'package:doctor_management_app/features/therapy/domain/hep_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/send_session_dialog.dart';
import 'package:doctor_management_app/features/therapy/presentation/supplies_dialog.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/health_check_card.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/treatment_safety_view.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/stage_page.dart';

/// The full screen is open. One 3D page at a time: a body inside another page
/// closes until it comes back.
final bodyStudioOpen = ValueNotifier(false);

/// How long the card takes to grow into the full screen.
const bodyGrowTime = Duration(milliseconds: 500);

/// The same curve as studio.js, so the body and its frame move as one.
const _growCurve = Cubic(0.32, 0.72, 0, 1);

/// What the card in the patient's page lends to the full screen: its live
/// body, and where to put it back.
class BodyCardHandover {
  const BodyCardHandover({
    required this.body,
    required this.viewKey,
    required this.boxKey,
    required this.saved,
    required this.time,
    required this.padTop,
    required this.padBottom,
    required this.whole,
    required this.beside,
    required this.controls,
  });

  final BodyController body;
  final GlobalKey viewKey;

  /// The part of the card the body fills.
  final GlobalKey boxKey;

  /// Done when the card's last change is stored.
  final Future<void> saved;
  final Duration time;
  final double padTop;
  final double padBottom;

  /// The page has the full screen's size in the card too.
  final bool whole;

  /// The rest of the card is beside the body, not under it.
  final bool beside;

  /// The card's name and buttons, which fade as it grows.
  final WidgetBuilder controls;
}

/// The bar over the 3D body on a PC or tablet.
const double _barHeight = 52;

bool _phoneStage(Size size) => size.width <= 820 || size.height <= 500;

/// Where the 3D body sits in the full screen, in the navigator's own space.
Rect? bodyStageRect(BuildContext context) {
  final box =
      Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
  if (box == null || !box.hasSize) return null;
  return _stageRect(
    box.size,
    MediaQuery.sizeOf(context),
    MediaQuery.paddingOf(context),
  );
}

Rect _stageRect(Size space, Size window, EdgeInsets pad) => _phoneStage(window)
    ? Offset.zero & space
    : Rect.fromLTRB(
        pad.left,
        pad.top + _barHeight,
        space.width - pad.right,
        space.height - pad.bottom,
      );

/// Opens the full-screen 3D body, on [visitId]'s session or today's. With
/// [card], that card grows into it and goes back into itself.
Future<void> openBodyStudio(
  BuildContext context,
  Patient patient, {
  String? visitId,
  BodyCardHandover? card,
}) async {
  if (ScreenWindows.showIfOpen(context, 'body:${patient.id}')) return;
  if (card != null) {
    final theme = Theme.of(context);
    bodyStudioOpen.value = true;
    await Navigator.of(context).push(
      _BodyGrowRoute(
        card: card,
        page: Theme(
          data: theme,
          child: BodyStudioScreen(
            patient: patient,
            visitId: visitId,
            card: card,
          ),
        ),
      ),
    );
    return;
  }
  final theme = Theme.of(context);
  bodyStudioOpen.value = true;
  try {
    await Navigator.of(context).push(
      StageRoute<void>(
        builder: (_) => Theme(
          data: theme,
          child: BodyStudioScreen(patient: patient, visitId: visitId),
        ),
      ),
    );
  } finally {
    bodyStudioOpen.value = false;
  }
}

/// The patient's page stays behind until the card has grown over it.
///
/// Not a [PageRoute]: those are hidden for their first frame, to look for
/// heroes, and the body would be gone from the screen for that frame.
class _BodyGrowRoute extends ModalRoute<void> {
  _BodyGrowRoute({required this.card, required this.page});

  final BodyCardHandover card;
  final Widget page;

  bool _gone = false;

  @override
  bool get opaque => true;

  @override
  bool get barrierDismissible => false;

  @override
  Color? get barrierColor => null;

  @override
  String? get barrierLabel => null;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => card.time;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => page;

  @override
  void install() {
    super.install();
    // In the same frame as this page goes, the card has its body back.
    controller!.addStatusListener((s) {
      if (s == AnimationStatus.dismissed) bodyStudioOpen.value = false;
    });
  }

  @override
  TickerFuture didPush() {
    final pushed = super.didPush();
    if (card.time > Duration.zero) {
      // Still, until the 3D page has the whole screen and moves too.
      controller!.stop();
      unawaited(
        card.body.grown.then((_) {
          if (isActive && controller?.status == AnimationStatus.forward) {
            controller!.forward();
          }
        }),
      );
    }
    return pushed;
  }

  @override
  bool didPop(void result) {
    final popped = super.didPop(result);
    final at = controller!;
    if (popped && card.time > Duration.zero && at.value > 0) {
      // Still, until the 3D page goes back too.
      at.stop();
      unawaited(
        card.body.shrinking.then((_) {
          if (!_gone) at.reverse();
        }),
      );
    }
    return popped;
  }

  @override
  void dispose() {
    _gone = true;
    super.dispose();
    // Taken away without going back, as when the app signs out.
    if (bodyStudioOpen.value) {
      scheduleMicrotask(() => bodyStudioOpen.value = false);
    }
  }
}

/// The full-screen 3D body. The physio charts what is wrong, and gives the
/// exercises and treatments of one session. Every change saves at once.
class BodyStudioScreen extends ConsumerStatefulWidget {
  const BodyStudioScreen({
    super.key,
    required this.patient,
    this.visitId,
    this.card,
  });

  final Patient patient;
  final String? visitId;
  final BodyCardHandover? card;

  @override
  ConsumerState<BodyStudioScreen> createState() => _BodyStudioScreenState();
}

class _BodyStudioScreenState extends ConsumerState<BodyStudioScreen> {
  late final BodyController _body = widget.card?.body ?? BodyController();
  late final BodySessionBook _book;
  late final SupplyStore _supplies = ref.read(supplyStoreProvider);
  late String? _key = widget.visitId;
  late HealthCheck _health;
  bool _loaded = false;
  (bool, EdgeInsets)? _frame;

  /// 0 in the card, 1 in the full screen.
  Animation<double> _grow = kAlwaysCompleteAnimation;
  Animation<double>? _route;
  Rect? _from, _shown;
  bool _left = false;

  @override
  void initState() {
    super.initState();
    _book = BodySessionBook(
      repo: ref.read(dentalRecordsRepoProvider),
      doctorId: ref.read(dentalDoctorIdProvider),
      patientId: widget.patient.id,
      clock: DateTime.now,
      supplies: _supplies,
      machines: SessionMachineLog(
        repo: ref.read(dentalRecordsRepoProvider),
        doctorId: ref.read(dentalDoctorIdProvider),
        patientId: widget.patient.id,
      ),
      onError: (_) {
        if (mounted) recToast(context, 'Could not save. Try again.');
      },
    );
    _body.onPage = _onPage;
    _changes;
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (widget.card == null || route == null || route == _route) return;
    _route?.removeStatusListener(_onRoute);
    _route = route..addStatusListener(_onRoute);
    _grow = CurvedAnimation(
      parent: route,
      curve: _growCurve,
      reverseCurve: _growCurve.flipped,
    );
  }

  /// Going back: the body turns to the chart and shrinks with the frame.
  void _onRoute(AnimationStatus s) {
    final card = widget.card!;
    if (_left ||
        s != AnimationStatus.reverse && s != AnimationStatus.dismissed) {
      return;
    }
    _left = true;
    _body.onPage = null;
    if (_loaded && _session.key != _book.today.key) {
      _body.call('findings', [
        for (final f in _book.findings(_book.today)) f.toJson(),
      ]);
    }
    final box = card.boxKey.currentContext?.findRenderObject() as RenderBox?;
    final stage = bodyStageRect(context);
    if (box == null || !box.hasSize || stage == null) return;
    final mini = {
      't': card.padTop,
      'b': card.padBottom,
      if (card.whole) ...{
        'w': box.size.width / stage.width,
        'h': box.size.height / stage.height,
      },
    };
    _body.shrink({
      ...mini,
      'w': box.size.width / stage.width,
      'h': box.size.height / stage.height,
      'ms': card.time.inMilliseconds,
      'whole': card.whole,
    });
    _body.keep('mini', mini);
  }

  @override
  void dispose() {
    unawaited(_changes.cancel());
    _route?.removeStatusListener(_onRoute);
    if (_grow case final CurvedAnimation g) g.dispose();
    if (widget.card == null) {
      _body.dispose();
    } else if (_body.onPage == _onPage) {
      _body.onPage = null;
    }
    super.dispose();
  }

  /// Changed by voice while this is open: read it again, or the next save
  /// here would undo it.
  late final _changes = sessionChanged.stream
      .where((id) => id == widget.patient.id)
      .listen((_) async {
        await _book.saved;
        await _book.load();
        if (mounted && _loaded) _show();
      });

  Future<void> _load() async {
    await widget.card?.saved;
    await _book.load();
    if (!mounted) return;
    _health = await readHealthCheck(ref, widget.patient);
    if (!mounted) return;
    _loaded = true;
    _body.call('safety', safetyTable(_health));
    _show();
  }

  /// Asks what nobody asked yet and treatment [t] needs to know.
  Future<void> _checkHealth(Map<String, dynamic> t) async {
    final id = t['id'] as String? ?? '';
    final unasked = treatmentSafety(
      _health,
      id,
      BodyPlace.ofTreatment(t),
    ).unasked;
    if (unasked.isEmpty) return;
    final asked = await askHealthFor(
      context,
      ref,
      widget.patient,
      about: kSafetyTreatments[id] ?? '',
      ids: {for (final h in unasked) h.id},
    );
    if (!asked || !mounted) return;
    _health = await readHealthCheck(ref, widget.patient);
    if (mounted) _body.call('safety', safetyTable(_health));
  }

  /// Choosing a treatment asks what it needs to know. One the answers speak
  /// against needs a reason before it is written down.
  Future<void> _treatments(
    BodySession s,
    List<Map<String, dynamic>> list,
  ) async {
    final had = {for (final t in s.treatments) t.key};
    final keep = <Map<String, dynamic>>[], reasons = <String, String>{};
    for (final t in list) {
      final key = treatmentKey(t);
      if (!had.contains(key)) {
        await _checkHealth(t);
        if (!mounted) return;
      }
      final safety = treatmentSafety(
        _health,
        t['id'] as String? ?? '',
        BodyPlace.ofTreatment(t),
      );
      if (had.contains(key) || safety.level != SafetyLevel.avoid) {
        keep.add(t);
        continue;
      }
      final why = await askSafetyReason(
        context,
        treatment: SessionTreatment(t).name,
        safety: safety,
      );
      if (!mounted) return;
      if (why == null) continue;
      reasons[key] = why;
      keep.add(t);
    }
    _book.setTreatments(s, keep, reasons: reasons);
    if (keep.length != list.length) return _show();
    _body.keep('session', _payload(_session));
    _showSupplies();
    setState(() {});
  }

  bool get _canEdit =>
      ref.read(clinicCanProvider(ClinicPermission.clinicalEdit));

  BodySession get _session => _book.byKey(_key);

  Map<String, dynamic> _payload(BodySession s) => {
    'title': s.label,
    'edit': _canEdit,
    'findings': [for (final f in _book.findings(s)) f.toJson()],
    'exercises': [for (final e in s.exercises) e.toJson()],
    'treatments': [for (final t in s.treatments) t.data],
  };

  /// Puts the chosen session on the body.
  void _show() {
    setState(() {});
    _body.call('session', _payload(_session));
    _suggest();
    _showSupplies();
  }

  /// Offers what the patient had last time, to be taken one by one.
  void _suggest() {
    final last = _canEdit ? _book.lastTime(_session) : null;
    _body.call('suggest', {
      'title': last?.label ?? '',
      'exercises': [
        for (final e in last?.exercises ?? const <HepItem>[])
          {...e.toJson(), 'text': e.doseText},
      ],
      'treatments': [
        for (final t in last?.treatments ?? const <SessionTreatment>[]) t.data,
      ],
    });
  }

  void _showSupplies() {
    final s = _session;
    _body.call('supplies', {
      for (final e in s.supplies.entries)
        if (suppliesLine(e.value) case final line when line.isNotEmpty)
          e.key: [
            line,
            // Needs one tap, once, before it can come off the stock.
            if (_canEdit &&
                _supplies.canCount &&
                e.value.any((x) => x.itemId.isEmpty))
              'tap to count stock',
          ].join(' · '),
    });
  }

  void _onPage(String type, List<Map<String, dynamic>> list) {
    if (!mounted) return;
    if (type == 'back') {
      Navigator.of(context).maybePop();
      return;
    }
    if (type == 'sessions') {
      unawaited(_pickOnPhone());
      return;
    }
    if (!_loaded || !_canEdit) return;
    if (type == 'send') {
      unawaited(_send());
      return;
    }
    if (type == 'supplies') {
      unawaited(_editSupplies(list.firstOrNull));
      return;
    }
    if (type == 'health') {
      unawaited(_checkHealth(list.firstOrNull ?? const {}));
      return;
    }
    final s = _session;
    // From here on it is this session, even if today gains a visit.
    _key = s.key;
    switch (type) {
      case 'findings':
        _book.setFindings(s, list);
      case 'exercises':
        _book.setExercises(s, list);
      case 'treatments':
        unawaited(_treatments(s, list));
        return;
    }
    _body.keep('session', _payload(_session));
    setState(() {});
  }

  Future<void> _send() async {
    final s = _session;
    if (s.isEmpty) return;
    await showSendSession(
      context,
      patient: widget.patient,
      session: s,
      onSent: (at) => _book.setSent(s, at),
    );
  }

  Future<void> _editSupplies(Map<String, dynamic>? t) async {
    if (t == null) return;
    final s = _session, key = treatmentKey(t);
    final next = await showSuppliesDialog(
      context,
      store: _supplies,
      treatment: SessionTreatment(t),
      supplies: s.supplies[key] ?? const [],
    );
    if (next == null || !mounted) return;
    _book.setSupplies(s, key, next);
    _showSupplies();
  }

  void _choose(BodySession s) {
    _key = s.key;
    _show();
  }

  Future<void> _pickOnPhone() async {
    final picked = await showCruSheet<BodySession>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.cru.surface,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.6,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s8,
              0,
              CruSpace.s8,
              CruSpace.s16,
            ),
            children: [
              for (final s in _book.sessions)
                ListTile(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(CruRadius.control),
                  ),
                  title: Text(
                    s.label,
                    style: CruType.text.w600.tint(ctx.cru.label),
                  ),
                  subtitle: s.summary.isEmpty
                      ? null
                      : Text(
                          s.summary,
                          style: CruType.caption.tint(ctx.cru.label2),
                        ),
                  trailing: s.key == _session.key
                      ? CruIcon(
                          CruIcons.check,
                          size: 18,
                          color: ctx.cru.accentText,
                        )
                      : null,
                  onTap: () => Navigator.pop(ctx, s),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) _choose(picked);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    ref.listen(patientSummaryProvider(widget.patient.id), (_, next) {
      final visits = next.value?.visits;
      if (visits != null) _useVisits(visits);
    });
    if (_book.visits.isEmpty) {
      _book.visits =
          ref.read(patientSummaryProvider(widget.patient.id)).value?.visits ??
          const [];
    }
    // The page's own phone layout starts at the same sizes (studio.css).
    final size = MediaQuery.sizeOf(context);
    final phone = _phoneStage(size);
    final pad = MediaQuery.paddingOf(context);
    if (_frame != (phone, pad)) {
      _frame = (phone, pad);
      _body.call('frame', {
        'own': phone,
        'send': phone && _canEdit,
        'top': phone ? pad.top : 0,
        'bottom': phone ? pad.bottom : 0,
        'lite': LowEndMode.enabled.value,
      });
    }

    final card = widget.card;
    if (card != null) {
      final view = BodyView(key: card.viewKey, controller: _body, studio: true);
      return _growing(context, card, phone, pad, view);
    }

    final view = ListenableBuilder(
      listenable: _body,
      builder: (context, _) => StagePage(
        ready: _body.ready || _body.error != null,
        label: 'Preparing 3D view',
        // On a phone the page draws the way back, once it is there.
        back: phone ? _back(context) : null,
        builder: (context, start) => _loaded && start
            ? BodyView(controller: _body, studio: true)
            : ColoredBox(color: c.inset),
      ),
    );

    if (phone) {
      return Scaffold(
        backgroundColor: c.inset,
        // The page keeps its size; the search box is near the top.
        resizeToAvoidBottomInset: false,
        body: view,
      );
    }

    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _bar(context),
            Expanded(child: view),
          ],
        ),
      ),
    );
  }

  Widget _bar(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      height: _barHeight,
      child: Padding(
        padding: const EdgeInsets.only(left: CruSpace.s8, right: CruSpace.s16),
        child: Row(
          children: [
            _back(context),
            const SizedBox(width: CruSpace.s8),
            Expanded(
              child: Text(
                '3D body · ${widget.patient.fullName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CruType.headline.tint(c.label),
              ),
            ),
            if (_loaded && _canEdit && !_session.isEmpty) ...[
              CruCapsuleButton(
                label: 'Send',
                semanticLabel: 'Send this session to the patient',
                icon: CruIcons.send,
                onPressed: _send,
              ),
              const SizedBox(width: CruSpace.s8),
            ],
            if (_loaded)
              _SessionMenu(
                sessions: _book.sessions,
                selected: _session,
                onSelected: _choose,
              ),
            if (MoveToScreenButton.shownIn(context)) ...[
              const SizedBox(width: CruSpace.s8),
              _moveToScreen(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _moveToScreen() {
    final patient = widget.patient;
    // The session on screen, not only the one it was opened on.
    final visitId = _key;
    return MoveToScreenButton(
      id: 'body:${patient.id}',
      title: '3D body: ${patient.fullName}',
      page: (_) => BodyStudioScreen(patient: patient, visitId: visitId),
      leave: () => leaveRoute(context),
    );
  }

  /// The card's frame grows from where it is in the patient's page to the
  /// whole stage, and the page in it moves from the card's corner to the
  /// stage's. studio.js grows the body inside it.
  Widget _growing(
    BuildContext context,
    BodyCardHandover card,
    bool phone,
    EdgeInsets pad,
    Widget view,
  ) {
    final c = context.cru;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, space) => AnimatedBuilder(
          animation: _grow,
          builder: (context, _) {
            final stage = _stageRect(
              space.biggest,
              MediaQuery.sizeOf(context),
              pad,
            );
            final k = _grow.value;
            if (k < 1) _findCard(card);
            final from = _from ?? stage, shown = _shown ?? stage;
            final corner = Offset.lerp(from.topLeft, stage.topLeft, k)!;
            final box = corner & Size.lerp(from.size, stage.size, k)!;
            final clip = Rect.lerp(shown, stage, k)!;
            // The rest of the screen comes in over the last part.
            final rest = ((k - 0.5) / 0.5).clamp(0.0, 1.0);
            final own = (1 - k / 0.3).clamp(0.0, 1.0);
            return Stack(
              fit: StackFit.expand,
              children: [
                if (!phone) ...[
                  Opacity(
                    opacity: rest,
                    child: ColoredBox(color: c.canvas),
                  ),
                  Positioned(
                    left: pad.left,
                    right: pad.right,
                    top: pad.top,
                    child: Opacity(opacity: rest, child: _bar(context)),
                  ),
                ],
                Positioned.fromRect(
                  rect: clip,
                  child: ClipPath(
                    clipper: ShapeBorderClipper(
                      shape: _frameShape(k, card.beside),
                    ),
                    clipBehavior: k < 1 ? Clip.antiAlias : Clip.none,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned.fromRect(
                          rect: (corner - clip.topLeft) & stage.size,
                          child: IgnorePointer(ignoring: k < 1, child: view),
                        ),
                        if (own > 0)
                          Positioned.fromRect(
                            rect: box.shift(-clip.topLeft),
                            child: IgnorePointer(
                              child: ExcludeSemantics(
                                child: Opacity(
                                  opacity: own,
                                  child: card.controls(context),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// Rounded where the card is. The corners that meet the rest of the card are
  /// only rounded while they are away from it.
  static ShapeBorder _frameShape(double k, bool beside) {
    final card = Radius.circular(CruRadius.card * (1 - k));
    final inner = Radius.circular(CruRadius.card * 4 * k * (1 - k));
    return RoundedSuperellipseBorder(
      borderRadius: BorderRadius.only(
        topLeft: card,
        topRight: beside ? inner : card,
        bottomLeft: beside ? card : inner,
        bottomRight: inner,
      ),
    );
  }

  /// Where the card is now, and how much of it the page behind shows.
  void _findCard(BodyCardHandover card) {
    final at = card.boxKey.currentContext;
    final box = at?.findRenderObject() as RenderBox?;
    final space =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (at == null ||
        box == null ||
        !box.attached ||
        !box.hasSize ||
        space == null) {
      return;
    }
    Rect rect(RenderBox b) => MatrixUtils.transformRect(
      b.getTransformTo(space),
      Offset.zero & b.size,
    );
    final from = rect(box);
    final page =
        Scrollable.maybeOf(at)?.context.findRenderObject() as RenderBox?;
    final seen = page != null && page.hasSize
        ? from.intersect(rect(page))
        : from;
    _from = from;
    _shown = seen.isEmpty ? from : seen;
  }

  /// Visits can arrive after the records, and today's may be booked while
  /// the page is open.
  void _useVisits(List<Visit> visits) {
    final before = _loaded ? _session.key : null;
    _book.visits = visits;
    if (!_loaded) return;
    if (_session.key != before) {
      _show();
    } else {
      setState(() {});
    }
  }

  Widget _back(BuildContext context) => CruIconButton(
    icon: CruIcons.chevronLeft,
    semanticLabel: 'Back',
    tooltip: 'Back',
    onPressed: () => Navigator.of(context).maybePop(),
  );
}

class _SessionMenu extends StatelessWidget {
  const _SessionMenu({
    required this.sessions,
    required this.selected,
    required this.onSelected,
  });

  final List<BodySession> sessions;
  final BodySession selected;
  final ValueChanged<BodySession> onSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return MenuAnchor(
      // The 3D page is a web view: taps on it do not reach Flutter's menu.
      consumeOutsideTap: true,
      alignmentOffset: const Offset(0, CruSpace.s6),
      style: MenuStyle(
        backgroundColor: WidgetStatePropertyAll(c.surface),
        surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
        maximumSize: const WidgetStatePropertyAll(Size(320, 420)),
        padding: const WidgetStatePropertyAll(EdgeInsets.all(CruSpace.s6)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CruRadius.control),
            side: BorderSide(color: c.cardBorder),
          ),
        ),
      ),
      menuChildren: [
        for (final s in sessions)
          MenuItemButton(
            style: ButtonStyle(
              overlayColor: WidgetStatePropertyAll(c.hoverFill),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(
                  horizontal: CruSpace.s14,
                  vertical: CruSpace.s8,
                ),
              ),
              shape: WidgetStatePropertyAll(
                RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(CruRadius.keycap),
                ),
              ),
            ),
            onPressed: () => onSelected(s),
            trailingIcon: s.key == selected.key
                ? CruIcon(CruIcons.check, size: 16, color: c.accentText)
                : null,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(s.label, style: CruType.text.w600.tint(c.label)),
                if (s.summary.isNotEmpty)
                  Text(s.summary, style: CruType.caption.tint(c.label2)),
              ],
            ),
          ),
      ],
      builder: (context, menu, _) => CruCapsuleButton(
        label: selected.label,
        semanticLabel: 'Session: ${selected.label}. Change session',
        icon: CruIcons.chevronDown,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}
