import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/screens/screen_windows.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/dental/data/models/treatment_plan_line_item_model.dart';
import 'package:doctor_management_app/features/dental/domain/dental_chart.dart';
import 'package:doctor_management_app/features/dental/domain/tooth_numbering.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_records.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_server.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/tooth_detail_view.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/chart_session_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patients_list_providers.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/stage_page.dart';

/// Interactive 3D dental view (the web app in `assets/dental3d/`).
/// Embedded directly in cards or used inside [Dental3dScreen].
class Dental3dView extends ConsumerStatefulWidget {
  const Dental3dView({
    super.key,
    required this.patientId,
    this.patientName,
    this.showPlan = true,
    this.onToothSelected,
    this.onToothTapped,
    this.compact = false,
    this.selectedFdi,
    this.fitRequest,
    this.onFitRefused,
    this.frame,
    this.onPageMessage,
    this.onReadyChanged,
    this.settled,
    this.onShown,
    this.start = true,
  });

  final String patientId;
  final String? patientName;
  final bool showPlan;
  final ValueChanged<int?>? onToothSelected;

  /// A tap (not a drag) on a tooth in 3D: the host opens that tooth's form.
  final ValueChanged<int>? onToothTapped;
  final bool compact;
  final int? selectedFdi;

  /// Tooth positions marked on this patient's CBCT (`{marks, missing}`): the
  /// mouth takes them once the page is up. [onFitRefused] gets the reason
  /// when they do not make a mouth.
  final Map<String, dynamic>? fitRequest;
  final ValueChanged<String>? onFitRefused;

  /// What the page needs to know about the screen around it (setFrame).
  final Map<String, Object>? frame;

  /// What the full-screen page asks the app to do.
  final void Function(String type, Map<dynamic, dynamic> payload)?
  onPageMessage;

  /// Whether the page is up and draws its own controls.
  final ValueChanged<bool>? onReadyChanged;

  /// Waited for before the chart is read again, so the page is not shown a
  /// change half saved.
  final Future<void> Function()? settled;

  /// Whether this patient's own chart is on the page's screen (or the reason
  /// it cannot be). With this, the host covers the wait, so the view shows no
  /// progress of its own.
  final ValueChanged<bool>? onShown;

  /// False while the screen is still arriving: the chart is read, but the 3D
  /// page, which holds the app up as it starts, waits.
  final bool start;

  @override
  ConsumerState<Dental3dView> createState() => _Dental3dViewState();
}

class _Dental3dViewState extends ConsumerState<Dental3dView> {
  Uri? _url;
  String? _token;
  String? _error;
  bool _started = false;
  bool _ready = false;
  InAppWebViewController? _web;
  Map<String, dynamic>? _snapshot;
  Timer? _saveTimer;
  Timer? _refreshTimer;
  Object? _pendingPersist;
  // The saved view state as last read or written, so a refresh does not wait
  // for the debounced write to reach disk.
  String? _savedJson;
  // The tooth the page currently has selected (what it told us last, or what
  // we told it), so our own selection is not echoed back and flown to again.
  int? _webFdi;
  bool _fitDone = false;

  String _key(String patientId) => 'dental3d.saved.$patientId';

  @override
  void dispose() {
    _saveTimer?.cancel();
    _refreshTimer?.cancel();
    if (_pendingPersist != null) unawaited(_flush(widget.patientId));
    final token = _token;
    if (token != null) Dental3dServer.instance.revoke(token);
    _web = null;
    super.dispose();
  }

  @override
  void didUpdateWidget(Dental3dView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.patientId != oldWidget.patientId) {
      _restart(oldWidget.patientId);
      return;
    }
    if (widget.showPlan != oldWidget.showPlan) {
      unawaited(_updateSnapshot());
    }
    if (widget.selectedFdi != oldWidget.selectedFdi) {
      _selectToothInWeb(widget.selectedFdi);
    }
    if (!mapEquals(widget.frame, oldWidget.frame)) _sendFrame();
  }

  void _sendFrame() {
    final frame = widget.frame;
    if (!_ready || frame == null) return;
    unawaited(
      _callWeb('window.App3DBridge.setFrame(frame);', {'frame': frame}),
    );
  }

  void _setReady(bool ready) {
    _ready = ready;
    widget.onReadyChanged?.call(ready);
    if (!ready) widget.onShown?.call(false);
  }

  /// Sends the page the records as they are now.
  void refresh() => _scheduleRefresh();

  /// Another patient: save the old one's view, drop the page and start over.
  void _restart(String oldPatientId) {
    _saveTimer?.cancel();
    _refreshTimer?.cancel();
    if (_pendingPersist != null) unawaited(_flush(oldPatientId));
    final token = _token;
    if (token != null) Dental3dServer.instance.revoke(token);
    setState(() {
      _token = null;
      _url = null;
      _error = null;
      _web = null;
      _ready = false;
      _snapshot = null;
      _savedJson = null;
      _webFdi = null;
      _started = false;
    });
  }

  /// The app's own colours for the page: its background, cards and markers.
  void _sendTheme() {
    if (!_ready) return;
    final c = context.cru;
    String hex(Color v) {
      final solid = Color.alphaBlend(v, c.surface);
      return '#${(solid.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    }

    unawaited(
      _callWeb('window.App3DBridge.setTheme(theme);', {
        'theme': {
          'ink': hex(c.label),
          'soft': hex(c.label2),
          'panel': hex(c.surface),
          'inset': hex(c.inset),
          'line': hex(c.track),
          'sel': hex(c.segmentSelected),
          'accent': hex(c.accent),
          'accentText': hex(c.accentText),
          'tint': hex(c.accentTint),
          'bad': hex(c.amberText),
          'mid': hex(c.amberText),
          'ok': hex(c.greenText),
          'stop': hex(c.redText),
          'top': hex(c.inset),
          'bottom': hex(Color.lerp(c.inset, c.track, 0.6)!),
        },
      }),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sendTheme();
  }

  void _selectToothInWeb(int? fdi) {
    if (!_ready || fdi == _webFdi) return;
    _webFdi = fdi;
    final id = fdi == null ? null : 'tooth_$fdi';
    unawaited(_callWeb('window.App3DBridge.selectPart(id);', {'id': id}));
  }

  Future<void> _callWeb(String body, Map<String, dynamic> args) async {
    try {
      await _web?.callAsyncJavaScript(functionBody: body, arguments: args);
    } on Object catch (e) {
      // The view may have been closed while the call was in flight.
      debugPrint('[dental3d] web call failed: $e');
    }
  }

  RecKey get _perioKey => (patientId: widget.patientId, kind: RecKind.perio);

  RecKey get _mouthKey =>
      (patientId: widget.patientId, kind: RecKind.mouthExam);

  /// The newest exam of [key] from before [cutoff] (null: the newest of all).
  Future<DentalRecord?> _exam(RecKey key, DateTime? cutoff) async {
    final exams = await ref.read(patientRecordsProvider(key).future);
    return exams
        .where((e) => cutoff == null || e.recordedAt.isBefore(cutoff))
        .firstOrNull;
  }

  /// This patient's studies from before [cutoff], as far as they are loaded:
  /// the page does not wait for them, and opens without them if they fail.
  List<RadStudy> _xrays(DateTime? cutoff) => [
    for (final s in ref.read(radStudiesProvider).value ?? const <RadStudy>[])
      if (s.patientId == widget.patientId &&
          (cutoff == null || s.studyDate.isBefore(cutoff)))
        s,
  ];

  /// The chart (and plan, when shown) as the page's snapshot, plus the saved
  /// view. The chart is as the visit loaded in Charting shows it.
  Future<Map<String, dynamic>> _buildSnapshot() async {
    await ref.read(patientToothChartProvider(widget.patientId).future);
    var plan = const <TreatmentPlanLineItemModel>[];
    if (widget.showPlan) {
      try {
        plan = await ref.read(
          patientTreatmentPlanProvider(widget.patientId).future,
        );
      } on Object {
        // The chart alone is still worth showing.
      }
    }
    final timeline = ref.read(chartTimelineProvider(widget.patientId));
    final loaded = ref.read(chartSessionProvider(widget.patientId));
    final session = timeline.isSession(loaded) ? loaded : null;
    DentalRecord? perio, mouth;
    try {
      perio = await _exam(_perioKey, timeline.cutoff(session));
      mouth = await _exam(_mouthKey, timeline.cutoff(session));
    } on Object {
      // The chart alone is still worth showing.
    }
    var saved = _pendingPersist != null
        ? jsonEncode(_pendingPersist)
        : _savedJson;
    if (saved == null) {
      try {
        saved = (await SharedPreferences.getInstance()).getString(
          _key(widget.patientId),
        );
      } on Object {
        saved = null;
      }
    }
    _savedJson = saved;
    return buildDental3dSnapshot(
      timeline.visibleAt(session),
      latest: timeline.latestAt(session),
      plan: plan,
      savedJson: saved,
      perioExam: perio,
      mouthExam: mouth,
      xrays: _xrays(timeline.cutoff(session)),
    );
  }

  /// Chart or plan changed (layer switch, a finding added): feed the page the
  /// new snapshot without reloading it.
  Future<void> _updateSnapshot() async {
    final patientId = widget.patientId;
    try {
      await widget.settled?.call();
      if (!mounted) return;
      final snapshot = await _buildSnapshot();
      if (!mounted || patientId != widget.patientId) return;
      _snapshot = snapshot;
      if (_ready) {
        await _callWeb('window.App3DBridge.applyStateSnapshot(snapshot);', {
          'snapshot': snapshot,
        });
      }
    } on Object catch (e) {
      debugPrint('[dental3d] update snapshot failed: $e');
    }
  }

  void _scheduleRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer(
      const Duration(milliseconds: 300),
      () => unawaited(_updateSnapshot()),
    );
  }

  Future<void> _load() async {
    final patientId = widget.patientId;
    try {
      // The page is bundled by the build; without it there is nothing to show.
      await rootBundle.load('assets/dental3d/index.html');
      final snapshot = await _buildSnapshot();
      final opened = await Dental3dServer.instance.open();
      if (!mounted || patientId != widget.patientId) {
        Dental3dServer.instance.revoke(opened.token);
        return;
      }
      // A refresh that finished meanwhile is newer.
      _snapshot ??= snapshot;
      // app=1: the page hides its demo-patient picker (it would overwrite this
      // patient's chart); compact=1: no side panel (the card has its own).
      final uri = opened.page.replace(
        queryParameters: {
          'app': '1',
          if (widget.compact) 'compact': '1',
          if (Theme.of(context).brightness == Brightness.dark) 'theme': 'dark',
        },
      );
      setState(() {
        _token = opened.token;
        _url = uri;
      });
    } on Object catch (e) {
      debugPrint('[dental3d] open failed: $e');
      if (mounted && patientId == widget.patientId) {
        setState(() => _error = 'The 3D view could not be opened.');
        widget.onShown?.call(true);
      }
    }
  }

  Future<void> _flush(String patientId) async {
    final persist = _pendingPersist;
    _pendingPersist = null;
    if (persist == null) return;
    final json = jsonEncode(persist);
    _savedJson = json;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key(patientId), json);
    } on Object catch (e) {
      debugPrint('[dental3d] save failed: $e');
    }
  }

  /// The page is up: the patient's chart first, then the marked positions (once:
  /// after that they are part of the saved view).
  Future<void> _startPage() async {
    final snapshot = _snapshot;
    if (snapshot != null) {
      await _callWeb('window.App3DBridge.applyStateSnapshot(snapshot);', {
        'snapshot': snapshot,
      });
    }
    if (widget.onShown case final shown? when mounted) {
      // The page's own loader goes at once: the stage is still in front. Then
      // two quick frames in a row mean the chart is drawn, not still on its
      // way (or a second at most).
      await _callWeb('''
const loader = document.querySelector('.overlay.gone');
if (loader) loader.style.display = 'none';
await new Promise((done) => {
  const began = performance.now();
  let last = began, quick = -1;
  const frame = () => {
    const now = performance.now();
    quick = now - last < 60 ? quick + 1 : 0;
    last = now;
    if (quick >= 2 || now - began > 1000) done();
    else requestAnimationFrame(frame);
  };
  requestAnimationFrame(frame);
});
''', const {});
      if (!mounted) return;
      shown(true);
    }
    final request = widget.fitRequest;
    final web = _web;
    if (request == null || _fitDone || web == null || !mounted) return;
    _fitDone = true;
    var refused = 'The 3D mouth could not be fitted. Try again.';
    try {
      final result = await web.callAsyncJavaScript(
        functionBody: 'return await window.App3DBridge.fitPatient(from);',
        arguments: {
          'from': {...request, 'source': 'cbct'},
        },
      );
      final value = result?.value;
      if (value is Map) {
        if (value['ok'] == true) return;
        final error = value['error'];
        if (error is String && error.isNotEmpty) refused = error;
      }
    } on Object catch (e) {
      debugPrint('[dental3d] fit failed: $e');
    }
    if (mounted) widget.onFitRefused?.call(refused);
  }

  void _onMessage(List<dynamic> args) {
    if (!mounted) return;
    final msg = args.isNotEmpty && args.first is Map
        ? args.first as Map
        : const {};
    switch (msg['type']) {
      case 'READY':
        _setReady(true);
        _sendTheme();
        _sendFrame();
        unawaited(_startPage());
        if (widget.selectedFdi != null) {
          _selectToothInWeb(widget.selectedFdi);
        }
      case 'PART_SELECTED':
        final payload = msg['payload'];
        final nodeId = payload is Map ? payload['nodeId']?.toString() : null;
        final fdi = payload is Map ? (payload['fdi'] as num?)?.toInt() : null;
        final tooth = nodeId != null && nodeId.startsWith('tooth_')
            ? fdi
            : null;
        _webFdi = tooth;
        widget.onToothSelected?.call(tooth);
      case 'TOOTH_TAPPED':
        final payload = msg['payload'];
        final fdi = payload is Map ? (payload['fdi'] as num?)?.toInt() : null;
        if (fdi != null) widget.onToothTapped?.call(fdi);
      case 'BACK' ||
          'SESSIONS' ||
          'OPEN_TOOTH' ||
          'CHART_TOOTH' ||
          'CHART_MOUTH' ||
          'PLAN_ADD' ||
          'PLAN_REMOVE':
        final payload = msg['payload'];
        widget.onPageMessage?.call(
          '${msg['type']}',
          payload is Map ? payload : const {},
        );
      case 'STATE_UPDATED':
        final payload = msg['payload'];
        if (payload is Map && payload['persist'] != null) {
          _pendingPersist = payload['persist'];
          _saveTimer?.cancel();
          final patientId = widget.patientId;
          _saveTimer = Timer(
            const Duration(milliseconds: 800),
            () => unawaited(_flush(patientId)),
          );
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (!_started) {
      _started = true;
      unawaited(_load());
    }
    // A finding, visit, plan item, perio or mouth exam changed, or another visit was
    // loaded: update in place.
    ref.listen(
      chartTimelineProvider(widget.patientId),
      (previous, next) => _scheduleRefresh(),
    );
    ref.listen(
      chartSessionProvider(widget.patientId),
      (previous, next) => _scheduleRefresh(),
    );
    ref.listen(
      patientRecordsProvider(_perioKey),
      (previous, next) => _scheduleRefresh(),
    );
    ref.listen(
      patientRecordsProvider(_mouthKey),
      (previous, next) => _scheduleRefresh(),
    );
    ref.listen(radStudiesProvider, (previous, next) => _scheduleRefresh());
    if (widget.showPlan) {
      ref.listen(
        patientTreatmentPlanProvider(widget.patientId),
        (previous, next) => _scheduleRefresh(),
      );
    }
    final error = _error;
    final url = _url;
    if (error != null) {
      return Center(child: Text(error, style: CruType.callout.tint(c.label2)));
    }
    if (url == null || !widget.start) {
      if (widget.onShown != null) return const SizedBox.expand();
      return Center(
        child: SizedBox(
          width: 240,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Preparing 3D view',
                textAlign: TextAlign.center,
                style: CruType.callout.tint(c.label2),
              ),
              const SizedBox(height: CruSpace.s12),
              const LinearProgressIndicator(minHeight: 2),
            ],
          ),
        ),
      );
    }
    return InAppWebView(
      initialUrlRequest: URLRequest(url: WebUri.uri(url)),
      initialSettings: InAppWebViewSettings(
        disableContextMenu: true,
        isInspectable: kDebugMode,
        supportZoom: false,
        // The page owns every drag: no rubber-banding or scrolling around it.
        disallowOverScroll: true,
        overScrollMode: OverScrollMode.NEVER,
      ),
      // A phone can drop the page's process under memory pressure (216k
      // triangles): reload, and the READY packet feeds it the snapshot again.
      onWebContentProcessDidTerminate: (controller) {
        _setReady(false);
        controller.reload();
      },
      onRenderProcessGone: (controller, detail) {
        _setReady(false);
        controller.reload();
      },
      // Keep drags and the wheel inside the viewer instead of scrolling.
      gestureRecognizers: {
        Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
      },
      onWebViewCreated: (controller) {
        _web = controller;
        _ready = false;
        controller.addJavaScriptHandler(
          handlerName: 'dental3d',
          callback: _onMessage,
        );
      },
      onConsoleMessage: kDebugMode
          ? (_, m) => debugPrint('[dental3d web] ${m.message}')
          : null,
    );
  }
}

/// How long the card takes to grow into the full screen.
const _growTime = Duration(milliseconds: 500);

/// The same curve as the physio 3D body.
const _growCurve = Cubic(0.32, 0.72, 0, 1);

/// The bar over the 3D teeth on a PC or tablet.
const double _barHeight = 52;

/// The page's own phone layout starts at the same sizes (its stylesheet).
bool _phoneStage(Size size) => size.width <= 820 || size.height <= 500;

/// "Today, 25 Dec", or the date of an older visit; with the time when that
/// day has more than one.
String _visitLabel(Visit v, List<Visit> all, DateTime now) {
  final d = v.scheduledStart;
  final text = DateUtils.isSameDay(d, now)
      ? 'Today, ${DateFormat('d MMM').format(d)}'
      : DateFormat(d.year == now.year ? 'EEE d MMM' : 'd MMM yyyy').format(d);
  final several =
      all.where((o) => DateUtils.isSameDay(o.scheduledStart, d)).length > 1;
  return several ? '$text, ${DateFormat('h:mm a').format(d)}' : text;
}

const _latestLabel = 'Latest chart';

/// Opens the full-screen 3D teeth and returns once it has gone from the
/// screen. On a phone the empty stage fades in and the teeth appear on it. On
/// a computer or tablet, with [cardKey], that card grows into it and goes back
/// into itself.
Future<void> openDental3d(
  BuildContext context, {
  required Patient patient,
  GlobalKey? cardKey,
}) async {
  if (ScreenWindows.showIfOpen(context, 'teeth:${patient.id}')) return;
  final theme = Theme.of(context);
  final box = cardKey?.currentContext?.findRenderObject() as RenderBox?;
  final grows =
      box != null && box.hasSize && !_phoneStage(MediaQuery.sizeOf(context));
  final page = Theme(
    data: theme,
    child: Dental3dScreen(
      patientId: patient.id,
      patientName: patient.fullName,
      patient: patient,
      cardKey: grows ? cardKey : null,
    ),
  );
  final TransitionRoute<void> route = grows
      ? _Dental3dGrowRoute(time: CruMotion.of(context, _growTime), page: page)
      : StageRoute<void>(builder: (_) => page);
  unawaited(Navigator.of(context).push(route));
  await route.completed;
}

/// The patient's page stays behind until the card has grown over it.
class _Dental3dGrowRoute extends ModalRoute<void> with PacedRoute<void> {
  _Dental3dGrowRoute({required this.time, required this.page});

  final Duration time;
  final Widget page;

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
  Duration get transitionDuration => time;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) => page;
}

/// The patient's teeth as an interactive 3D model (the web page in
/// `assets/dental3d/`) on the whole screen, served over loopback. The dentist
/// charts what is wrong and plans the work there; every change saves at once.
class Dental3dScreen extends ConsumerStatefulWidget {
  const Dental3dScreen({
    super.key,
    required this.patientId,
    this.patientName,
    this.patient,
    this.showPlan = true,
    this.fitRequest,
    this.cardKey,
  });

  final String patientId;
  final String? patientName;

  /// For the tooth's full record; without it the page cannot open one.
  final Patient? patient;
  final bool showPlan;

  /// See [Dental3dView.fitRequest]. When refused, the screen closes and
  /// returns the reason (a String).
  final Map<String, dynamic>? fitRequest;

  /// The card this screen grows out of.
  final GlobalKey? cardKey;

  @override
  ConsumerState<Dental3dScreen> createState() => _Dental3dScreenState();
}

class _Dental3dScreenState extends ConsumerState<Dental3dScreen> {
  final _view = GlobalKey<_Dental3dViewState>();
  late final _records = Dental3dRecords(
    repo: ref.read(dentalRepositoryProvider),
    records: ref.read(dentalRecordsRepoProvider),
    doctorId: ref.read(dentalDoctorIdProvider),
    patientId: widget.patientId,
  );
  bool _shown3d = false;
  bool _picking = false;
  bool _toothOpen = false;

  /// 0 in the card, 1 in the full screen.
  Animation<double> _grow = kAlwaysCompleteAnimation;
  Animation<double>? _route;
  Rect? _from, _shown;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context)?.animation;
    if (widget.cardKey == null || route == null || route == _route) return;
    _route = route;
    if (_grow case final CurvedAnimation g) g.dispose();
    _grow = CurvedAnimation(
      parent: route,
      curve: _growCurve,
      reverseCurve: _growCurve.flipped,
    );
  }

  @override
  void dispose() {
    if (_grow case final CurvedAnimation g) g.dispose();
    super.dispose();
  }

  void _onPageMessage(String type, Map<dynamic, dynamic> payload) {
    switch (type) {
      case 'BACK':
        unawaited(Navigator.of(context).maybePop());
      case 'SESSIONS':
        unawaited(_pickOnPhone());
      case 'OPEN_TOOTH':
        unawaited(_openTooth((payload['fdi'] as num?)?.toInt()));
      default:
        unawaited(_edit(type, payload));
    }
  }

  Future<void> _openTooth(int? fdi) async {
    final patient = widget.patient;
    if (patient == null ||
        fdi == null ||
        !DentalChart.isValid('$fdi') ||
        _toothOpen) {
      return;
    }
    _toothOpen = true;
    await showToothDetail(context, patient: patient, tooth: '$fdi');
    _toothOpen = false;
  }

  Future<void> _edit(String type, Map<dynamic, dynamic> payload) async {
    if (!ref.read(clinicCanProvider(ClinicPermission.clinicalEdit))) return;
    final id = widget.patientId;
    try {
      await _records.apply(
        type,
        payload,
        visit: chartWriteVisit(ref, id),
        visits:
            ref.read(patientSummaryProvider(id)).value?.visits ??
            const <Visit>[],
        numbering: ref.read(toothNumberingProvider).value ?? ToothNumbering.fdi,
        messenger: ScaffoldMessenger.maybeOf(context),
      );
    } on Object catch (e) {
      debugPrint('[dental3d] save failed: $e');
      if (mounted) {
        recToast(context, 'Could not save. Try again.');
        // The page already shows the change: put the truth back.
        _view.currentState?.refresh();
      }
    } finally {
      if (mounted) refreshDentalPatient(ref, id);
    }
  }

  void _load(String? visitId) =>
      ref.read(chartSessionProvider(widget.patientId).notifier).state = visitId;

  Future<void> _pickOnPhone() async {
    if (_picking) return;
    _picking = true;
    final timeline = ref.read(chartTimelineProvider(widget.patientId));
    final current = timeline
        .sessionOf(ref.read(chartSessionProvider(widget.patientId)))
        ?.id;
    final now = DateTime.now();
    final picked = await showCruSheet<({String? id})>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.cru.surface,
      builder: (ctx) {
        Widget tile(String? id, String label) => ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CruRadius.control),
          ),
          title: Text(label, style: CruType.text.w600.tint(ctx.cru.label)),
          trailing: id == current
              ? CruIcon(CruIcons.check, size: 18, color: ctx.cru.accentText)
              : null,
          onTap: () => Navigator.pop(ctx, (id: id)),
        );
        return SafeArea(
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
                tile(null, _latestLabel),
                for (final v in timeline.sessions.reversed)
                  tile(v.id, _visitLabel(v, timeline.sessions, now)),
              ],
            ),
          ),
        );
      },
    );
    _picking = false;
    if (picked != null && mounted) _load(picked.id);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final id = widget.patientId;
    final timeline = ref.watch(chartTimelineProvider(id));
    final loaded = timeline.sessionOf(ref.watch(chartSessionProvider(id)));
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final write = chartWriteVisit(ref, id);
    final now = DateTime.now();
    final phone = _phoneStage(MediaQuery.sizeOf(context));
    final pad = MediaQuery.paddingOf(context);

    Widget view(BuildContext context, bool start) => Dental3dView(
      key: _view,
      patientId: id,
      patientName: widget.patientName,
      showPlan: widget.showPlan,
      fitRequest: widget.fitRequest,
      onFitRefused: (reason) => Navigator.of(context).pop(reason),
      frame: {
        'own': phone,
        'top': phone ? pad.top : 0,
        'bottom': phone ? pad.bottom : 0,
        'edit': canEdit,
        'title': write == null
            ? 'Tooth chart'
            : _visitLabel(write, timeline.sessions, now),
        'choose': phone && timeline.sessions.isNotEmpty,
        'lite': LowEndMode.enabled.value,
      },
      onPageMessage: _onPageMessage,
      onShown: (shown) {
        if (mounted && shown != _shown3d) setState(() => _shown3d = shown);
      },
      start: start,
      settled: () => _records.idle,
    );
    final stage = StagePage(
      ready: _shown3d,
      label: 'Preparing 3D view',
      // On a phone the page draws the way back, once it is there.
      back: phone ? _back(context) : null,
      // A card takes the view with it as it shrinks.
      closes: widget.cardKey == null,
      builder: view,
    );

    final Widget screen;
    if (phone) {
      screen = Scaffold(
        backgroundColor: c.inset,
        // The page keeps its size when the keyboard opens.
        resizeToAvoidBottomInset: false,
        body: stage,
      );
    } else {
      final name = widget.patientName?.trim() ?? '';
      screen = Scaffold(
        backgroundColor: c.canvas,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: _barHeight,
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: CruSpace.s8,
                    right: CruSpace.s16,
                  ),
                  child: Row(
                    children: [
                      _back(context),
                      const SizedBox(width: CruSpace.s8),
                      Expanded(
                        child: Text(
                          name.isEmpty ? '3D teeth' : '3D teeth · $name',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CruType.headline.tint(c.label),
                        ),
                      ),
                      if (timeline.sessions.isNotEmpty)
                        _VisitMenu(
                          visits: timeline.sessions,
                          selected: loaded,
                          now: now,
                          onSelected: _load,
                        ),
                      // Not while marking teeth for the scan viewer, which
                      // waits for the answer.
                      if (widget.fitRequest == null &&
                          MoveToScreenButton.shownIn(context)) ...[
                        const SizedBox(width: CruSpace.s8),
                        _moveToScreen(name),
                      ],
                    ],
                  ),
                ),
              ),
              Expanded(child: stage),
            ],
          ),
        ),
      );
    }
    return widget.cardKey == null ? screen : _growing(context, screen);
  }

  Widget _moveToScreen(String name) {
    final patientId = widget.patientId;
    final patientName = widget.patientName;
    final patient = widget.patient;
    final showPlan = widget.showPlan;
    return MoveToScreenButton(
      id: 'teeth:$patientId',
      title: name.isEmpty ? '3D teeth' : '3D teeth: $name',
      page: (_) => Dental3dScreen(
        patientId: patientId,
        patientName: patientName,
        patient: patient,
        showPlan: showPlan,
      ),
      leave: () async {
        await _records.idle;
        return mounted && await leaveRoute(context);
      },
    );
  }

  Widget _back(BuildContext context) => CruIconButton(
    icon: CruIcons.chevronLeft,
    semanticLabel: 'Back',
    tooltip: 'Back',
    onPressed: () => Navigator.of(context).maybePop(),
  );

  /// The card's box grows from where it is to the whole screen. The screen
  /// inside has its final size from the start, so the 3D page is not resized
  /// on the way; it moves with the box's corner and fades in.
  Widget _growing(BuildContext context, Widget screen) {
    final c = context.cru;
    return Material(
      type: MaterialType.transparency,
      child: LayoutBuilder(
        builder: (context, space) => AnimatedBuilder(
          animation: _grow,
          child: screen,
          builder: (context, child) {
            final stage = Offset.zero & space.biggest;
            final k = _grow.value;
            if (k < 1) _findCard();
            final from = _from ?? stage, shown = _shown ?? stage;
            final corner = Offset.lerp(from.topLeft, stage.topLeft, k)!;
            final box = Rect.lerp(shown, stage, k)!;
            final shape = RoundedSuperellipseBorder(
              borderRadius: BorderRadius.circular(CruRadius.card * (1 - k)),
            );
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: box,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(color: c.surface, shape: shape),
                    child: ClipPath(
                      clipper: ShapeBorderClipper(shape: shape),
                      clipBehavior: k < 1 ? Clip.antiAlias : Clip.none,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          Positioned.fromRect(
                            rect: (corner - box.topLeft) & stage.size,
                            child: IgnorePointer(
                              ignoring: k < 1,
                              child: Opacity(
                                opacity: (k / 0.6).clamp(0.0, 1.0),
                                child: child,
                              ),
                            ),
                          ),
                        ],
                      ),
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

  /// Where the card is now, and how much of it the page behind shows.
  void _findCard() {
    final at = widget.cardKey?.currentContext;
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
}

/// Which visit's chart is shown, in the bar on a PC or tablet.
class _VisitMenu extends StatelessWidget {
  const _VisitMenu({
    required this.visits,
    required this.selected,
    required this.now,
    required this.onSelected,
  });

  final List<Visit> visits;

  /// Null shows the latest chart.
  final Visit? selected;
  final DateTime now;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final chosen = selected;
    final label = chosen == null
        ? _latestLabel
        : _visitLabel(chosen, visits, now);
    Widget item(String? id, String text) => MenuItemButton(
      style: ButtonStyle(
        overlayColor: WidgetStatePropertyAll(c.hoverFill),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: CruSpace.s14, vertical: CruSpace.s8),
        ),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(CruRadius.keycap),
          ),
        ),
      ),
      onPressed: () => onSelected(id),
      trailingIcon: id == chosen?.id
          ? CruIcon(CruIcons.check, size: 16, color: c.accentText)
          : null,
      child: Text(text, style: CruType.text.w600.tint(c.label)),
    );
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
        item(null, _latestLabel),
        for (final v in visits.reversed)
          item(v.id, _visitLabel(v, visits, now)),
      ],
      builder: (context, menu, _) => CruCapsuleButton(
        label: label,
        semanticLabel: 'Visit: $label. Change visit',
        icon: CruIcons.chevronDown,
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}
