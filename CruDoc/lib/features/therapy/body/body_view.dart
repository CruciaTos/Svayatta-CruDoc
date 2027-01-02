import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'package:doctor_management_app/features/therapy/body/body_asset_server.dart';
import 'package:doctor_management_app/features/therapy/body/body_figure.dart';
import 'package:doctor_management_app/features/therapy/body/body_models.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Drives one 3D body. Every control is a Flutter widget; the viewer only
/// draws the body and what sits on it, and answers through this.
class BodyController extends ChangeNotifier {
  BodyController() {
    BodyFigure.person.addListener(_figure);
    unawaited(BodyFigure.load());
  }

  /// The chosen figure is sent before anything else, so a body that opens on
  /// the person never shows the muscles for a moment.
  String get _opening =>
      'body.figure(${jsonEncode({'person': BodyFigure.person.value, 'quick': true})})';

  void _figure() => call('figure', {'person': BodyFigure.person.value});

  InAppWebViewController? _web;

  /// What the body should be showing, by kind of call and in the order last
  /// asked for. Sent when the viewer is ready, and again if it is rebuilt.
  final Map<String, String> _state = {};
  static const _passing = {
    'play',
    'seek',
    'clear',
    'select',
    'close',
    'depth',
    'shrink',
    'figure',
  };
  bool _disposed = false;

  /// The round window on the body that shows the other figure inside it.
  bool lens = false;

  bool ready = false;
  String? error;

  List<BodyOption> treatments = const [];
  List<BodyOption> areas = const [];
  BodyTreatment? treatment;

  /// The movement on screen has a left and a right version.
  bool oneSided = false;

  /// Ticks several times a second while playing, so it is its own notifier.
  final ValueNotifier<BodyPlay> play = ValueNotifier(const BodyPlay());

  /// A part was tapped, or null when empty space was.
  ValueChanged<BodyPart?>? onPick;

  /// The full-screen page changed something, or asks for the app: `findings`,
  /// `exercises` or `treatments` with the whole new list, `back`,
  /// `sessions`, `send`, or `supplies` with the treatment it is about.
  void Function(String type, List<Map<String, dynamic>> list)? onPage;

  /// Back in the patient's page: which side of the body faces out, and how it
  /// is drawn.
  void Function({required bool back, required bool seeThrough})? onFaced;

  Completer<void>? _grown, _faced;

  static Future<void> _within(Completer<void>? c, int ms) =>
      c?.future.timeout(Duration(milliseconds: ms), onTimeout: () {}) ??
      Future.value();

  /// Done once the page fills the screen it was given and starts to grow.
  Future<void> get grown => _within(_grown, 900);

  /// Done once the page starts to go back into the card.
  Future<void> get shrinking => _within(_faced, 700);

  /// Asks the page to go back into the card, as [arg] says.
  void shrink(Map<String, Object?> arg) {
    _faced = Completer<void>();
    call('shrink', arg);
  }

  /// Asked just before the page in a card gets the whole screen. When this
  /// returns the picture holds still, ready to be moved.
  Future<void> grow(Duration time) async {
    _state.remove('mini');
    _grown = Completer<void>();
    await _web
        ?.evaluateJavascript(source: 'body.grow({"ms":${time.inMilliseconds}})')
        .timeout(const Duration(milliseconds: 400), onTimeout: () => null);
  }

  /// Runs `body.[fn]([arg])` in the viewer, now or once it is ready.
  void call(String fn, [Object? arg = const _None()]) {
    final js = 'body.$fn(${arg is _None ? '' : jsonEncode(arg)})';
    if (!_passing.contains(fn)) {
      _state.remove(fn);
      _state[fn] = js;
    }
    if (ready) _web?.evaluateJavascript(source: js);
  }

  /// Remembers what the viewer already shows, for when it is rebuilt.
  void keep(String fn, Object arg) =>
      _state[fn] = 'body.$fn(${jsonEncode(arg)})';

  void togglePlay() => call('play', !play.value.playing);

  void _attach(InAppWebViewController web) {
    _web = web;
    web.addJavaScriptHandler(
      handlerName: 'body',
      callback: (args) {
        if (_disposed || args.isEmpty) return;
        _onMessage(jsonDecode(args.first as String) as Map<String, dynamic>);
      },
    );
  }

  void _onMessage(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'ready':
        List<BodyOption> options(String k) => [
          for (final o in m[k] as List)
            BodyOption(o['id'] as String, o['name'] as String),
        ];
        treatments = options('treatments');
        areas = options('areas');
        ready = true;
        error = null;
        _web?.evaluateJavascript(source: _opening);
        for (final js in _state.values) {
          _web?.evaluateJavascript(source: js);
        }
        notifyListeners();
      case 'pick':
        final p = m['part'] as Map<String, dynamic>?;
        onPick?.call(p == null ? null : BodyPart.fromJson(p));
      case 'play':
        play.value = BodyPlay(
          at: (m['at'] as num).toDouble(),
          playing: m['playing'] == true,
          step: (m['step'] as num?)?.toInt() ?? 0,
          rep: (m['rep'] as num?)?.toInt() ?? 1,
          reps: (m['reps'] as num?)?.toInt() ?? 0,
        );
      case 'exercise':
        oneSided = m['oneSided'] == true;
        notifyListeners();
      case 'figure':
        // Chosen on the page itself, or it could not be shown.
        lens = m['lens'] == true;
        BodyFigure.choose(m['person'] == true);
        notifyListeners();
      case 'treat':
        treatment = BodyTreatment.fromJson(m);
        notifyListeners();
      case 'grown':
        if (_grown?.isCompleted == false) _grown!.complete();
      case 'faced':
        if (_faced?.isCompleted == false) _faced!.complete();
        onFaced?.call(
          back: m['back'] == true,
          seeThrough: m['look'] == 'focus',
        );
      case 'findings' ||
          'exercises' ||
          'treatments' ||
          'back' ||
          'sessions' ||
          'send' ||
          'health' ||
          'supplies':
        onPage?.call(m['type'] as String, [
          for (final e in (m['list'] as List? ?? const []))
            Map<String, dynamic>.from(e as Map),
        ]);
      case 'error':
        debugPrint('3D body: ${m['message']}');
        _fail();
    }
  }

  void _fail() {
    if (_disposed || ready) return;
    error = 'The 3D body could not load.';
    notifyListeners();
  }

  void _reset() {
    _detach();
    notifyListeners();
  }

  void _detach() {
    ready = false;
    error = null;
    lens = false;
    _web = null;
  }

  @override
  void dispose() {
    _disposed = true;
    BodyFigure.person.removeListener(_figure);
    play.dispose();
    super.dispose();
  }
}

class _None {
  const _None();
}

/// The live 3D body: drag to turn, pinch or scroll to zoom.
class BodyView extends StatefulWidget {
  const BodyView({
    super.key,
    required this.controller,
    this.inPage = false,
    this.studio = false,
  });

  final BodyController controller;

  /// The full-screen page with its own controls, instead of only the body.
  final bool studio;

  /// Sits in a scrolling page: on touch, an up or down drag scrolls the page
  /// and a sideways drag or a pinch moves the body. Otherwise the body takes
  /// every drag.
  final bool inPage;

  static bool get supported =>
      !kIsWeb &&
      (Platform.isWindows ||
          Platform.isMacOS ||
          Platform.isIOS ||
          Platform.isAndroid);

  /// The drags the body takes for itself. Each is named by its own type:
  /// Flutter allows one of a type, and refuses to draw the body otherwise.
  @visibleForTesting
  static Set<Factory<OneSequenceGestureRecognizer>> gestures({
    required bool inPage,
  }) => inPage
      ? {
          Factory<HorizontalDragGestureRecognizer>(
            HorizontalDragGestureRecognizer.new,
          ),
          Factory<ScaleGestureRecognizer>(ScaleGestureRecognizer.new),
        }
      : {Factory<EagerGestureRecognizer>(EagerGestureRecognizer.new)};

  @override
  State<BodyView> createState() => _BodyViewState();
}

class _BodyViewState extends State<BodyView> {
  late final Future<Uri> _url = BodyAssetServer.ensureStarted();
  int _attempt = 0;

  @override
  void dispose() {
    widget.controller._detach();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final c = context.cru;
    String hex(Color v) {
      final solid = Color.alphaBlend(v, c.surface);
      return '#${(solid.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';
    }

    widget.controller.call('theme', {
      'ink': hex(c.label),
      'soft': hex(c.label2),
      'panel': hex(c.surface),
      'bad': hex(c.amberText),
      'mid': hex(c.amberText),
      'ok': hex(c.greenText),
      'stop': hex(c.redText),
      // The full screen lights its own stage.
      'top': hex(widget.studio ? c.inset : c.accentTint),
      'bottom': hex(
        widget.studio ? Color.lerp(c.inset, c.track, 0.6)! : c.surface,
      ),
      if (widget.studio) ...{
        'inset': hex(c.inset),
        'line': hex(c.track),
        'sel': hex(c.segmentSelected),
        'accent': hex(c.accent),
        'accentText': hex(c.accentText),
        'tint': hex(c.accentTint),
        // And in the patient's page, the card's own colours.
        'cardTop': hex(c.accentTint),
        'cardBottom': hex(c.surface),
      },
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (!BodyView.supported) {
      return Center(
        child: Text(
          'The 3D body is not available on this device.',
          style: CruType.text.tint(c.label2),
        ),
      );
    }
    final body = widget.controller;
    return ColoredBox(
      color: c.inset,
      child: FutureBuilder<Uri>(
        future: _url,
        builder: (context, snap) => ListenableBuilder(
          listenable: body,
          builder: (context, _) {
            if (body.error != null) {
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(body.error!, style: CruType.text.tint(c.label2)),
                    const SizedBox(height: CruSpace.s12),
                    CruCapsuleButton(
                      label: 'Try again',
                      kind: CruCapsuleKind.surface,
                      onPressed: () {
                        _attempt++;
                        body._reset();
                      },
                    ),
                  ],
                ),
              );
            }
            final base = snap.data;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (base != null)
                  InAppWebView(
                    key: ValueKey(_attempt),
                    initialUrlRequest: URLRequest(
                      url: WebUri.uri(
                        base.replace(
                          path: widget.studio ? '/studio.html' : '/index.html',
                        ),
                      ),
                    ),
                    initialSettings: InAppWebViewSettings(
                      transparentBackground: true,
                      disableContextMenu: true,
                      isInspectable: kDebugMode,
                      supportZoom: false,
                    ),
                    gestureRecognizers: BodyView.gestures(
                      inPage: widget.inPage,
                    ),
                    onWebViewCreated: body._attach,
                    onReceivedError: (_, request, _) {
                      if (request.isForMainFrame ?? false) body._fail();
                    },
                    onConsoleMessage: kDebugMode
                        ? (_, m) => debugPrint('[body] ${m.message}')
                        : null,
                  ),
                IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: body.ready ? 0 : 1,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    child: ColoredBox(
                      color: c.inset,
                      child: body.ready
                          ? null
                          : const Center(
                              child: CircularProgressIndicator(strokeWidth: 2),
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
}

/// Person or muscles, and the lens, over a moving body. The choice holds for
/// every exercise and treatment.
class BodyFigureSwitch extends StatelessWidget {
  const BodyFigureSwitch({super.key, required this.controller});

  final BodyController controller;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return ListenableBuilder(
      listenable: Listenable.merge([controller, BodyFigure.person]),
      builder: (context, _) => !controller.ready
          ? const SizedBox.shrink()
          : DecoratedBox(
              decoration: ShapeDecoration(
                color: c.surface,
                shape: cruShape(CruRadius.control),
              ),
              child: Padding(
                padding: const EdgeInsets.all(CruSpace.s4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CruSegmentedControl<bool>(
                      semanticLabel: 'Show the body as',
                      segments: const [
                        CruSegment(true, 'Person'),
                        CruSegment(false, 'Muscles'),
                      ],
                      selected: BodyFigure.person.value,
                      onChanged: BodyFigure.choose,
                    ),
                    const SizedBox(width: CruSpace.s4),
                    CruIconButton(
                      size: CruSize.segmentHeight,
                      icon: CruIconData.glyph(
                        controller.lens
                            ? PhosphorIconsFill.magnifyingGlass
                            : PhosphorIconsRegular.magnifyingGlass,
                      ),
                      semanticLabel: controller.lens
                          ? 'Put the lens away'
                          : 'Look inside with a lens',
                      tooltip: controller.lens
                          ? 'Put the lens away'
                          : 'Look inside with a lens',
                      onPressed: () =>
                          controller.call('figure', {'lens': !controller.lens}),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// Play or pause, the place in the movement, and the speed. The same bar
/// under every moving body.
class BodyPlayBar extends StatefulWidget {
  const BodyPlayBar({super.key, required this.controller});

  final BodyController controller;

  @override
  State<BodyPlayBar> createState() => _BodyPlayBarState();
}

class _BodyPlayBarState extends State<BodyPlayBar> {
  static const _speeds = [1.0, 0.5, 0.25, 2.0];
  int _speed = 0;
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final body = widget.controller;
    return ValueListenableBuilder(
      valueListenable: body.play,
      builder: (context, p, _) => Row(
        children: [
          CruIconButton(
            icon: CruIconData.glyph(
              p.playing ? PhosphorIconsFill.pause : PhosphorIconsFill.play,
            ),
            semanticLabel: p.playing ? 'Pause' : 'Play',
            onPressed: body.togglePlay,
          ),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 4,
                activeTrackColor: c.label,
                inactiveTrackColor: c.track,
                thumbColor: c.label,
                overlayShape: SliderComponentShape.noOverlay,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: CruSpace.s12),
                child: Slider(
                  value: (_dragging ?? p.at).clamp(0, 1),
                  semanticFormatterCallback: (v) => '${(v * 100).round()}%',
                  onChanged: (v) {
                    setState(() => _dragging = v);
                    body.call('seek', v);
                  },
                  onChangeEnd: (_) => setState(() => _dragging = null),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 64,
            child: CruCapsuleButton(
              label: '${_speeds[_speed]}×'.replaceFirst('.0', ''),
              semanticLabel: 'Speed',
              onPressed: () {
                setState(() => _speed = (_speed + 1) % _speeds.length);
                body.call('speed', _speeds[_speed]);
              },
            ),
          ),
        ],
      ),
    );
  }
}
