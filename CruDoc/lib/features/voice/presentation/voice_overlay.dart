import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/app_lock/app_lock_controller.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/router/app_router.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/services/demo_session_service.dart';
import 'package:doctor_management_app/core/theme/cru_colors.dart';
import 'package:doctor_management_app/core/theme/cru_tokens.dart';
import 'package:doctor_management_app/core/theme/cru_type.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/utils/countdown_edge.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/mobile/display_corners.dart';
import 'package:doctor_management_app/features/mobile/island_geometry.dart';
import 'package:doctor_management_app/features/mobile/mobile_island.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_controller.dart';
import 'package:doctor_management_app/features/tutorial/presentation/tutorial_target.dart';

import 'package:doctor_management_app/features/voice/services/speech_engine.dart';
import 'package:doctor_management_app/features/voice/voice_controller.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_hold.dart';
import 'package:crudoc_shared/widgets/cru/phosphor_icons.dart';

/// Hold F2 anywhere in the app to talk. A pill at the top shows the words
/// live while talking, then what the app understood, and prompts for
/// "confirm" once a form is ready.
class VoiceOverlay extends ConsumerStatefulWidget {
  const VoiceOverlay({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<VoiceOverlay> createState() => _VoiceOverlayState();
}

class _VoiceOverlayState extends ConsumerState<VoiceOverlay> {
  final _engine = SpeechEngine.instance;
  // This overlay sits above the app's Navigator (MaterialApp.builder), so
  // forms and screens are opened from the router's navigator instead.
  late final VoiceController _voice = VoiceController(
    ref,
    () => appRouter.routerDelegate.navigatorKey.currentContext ?? context,
  );
  StreamSubscription<VoiceTranscript>? _sub;
  String _heard = '';
  int? _ms;
  bool _loaded = false;
  String? _error;
  bool _listening = false;
  bool _isDuplicate = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The shell can mount a second copy; only the outermost one listens.
    final hasAncestor =
        context.findAncestorStateOfType<_VoiceOverlayState>() != null;
    if (hasAncestor && !_isDuplicate) {
      _isDuplicate = true;
      HardwareKeyboard.instance.removeHandler(_onKey);
      _sub?.cancel();
    }
  }

  @override
  void initState() {
    super.initState();
    if (!voiceInputSupported) return;
    HardwareKeyboard.instance.addHandler(_onKey);
    _voice.understood.addListener(_onUnderstood);
    // Every utterance, key-held or hands-free, starts here.
    _startSub = _engine.utteranceStarts.listen((_) {
      // The scribe is writing down a consultation: not a command.
      if (_engine.isDictating) return;
      _voice.beginUtterance();
      if (mounted) {
        setState(() {
          _listening = true;
          _heard = '';
        });
      }
    });
    _problemSub = _engine.problems.listen(
      (why) => _voice.understood.value = why,
    );
    _sub = _engine.transcripts.listen((t) {
      if (t.dictation) return;
      if (t.isFinal) VoiceHold.ended();
      // Heard while locked (hands-free left on): not a command.
      if (AppLockController.active?.locked ?? false) return;
      _voice.onTranscript(t);
      if (mounted) {
        setState(() {
          _heard = t.text;
          _ms = t.latencyMs ?? _ms;
          if (t.isFinal) _listening = false;
        });
      }
    });
    // Phones use their own recognizer, set up on the first hold so the
    // microphone prompt comes when the doctor first talks.
    if (SpeechEngine.onPhone) {
      _loaded = true;
      unawaited(_engine.wake());
      _lifecycle = AppLifecycleListener(
        onResume: () => unawaited(_engine.wake()),
      );
      return;
    }
    _engine.init().then(
      (_) => mounted ? setState(() => _loaded = true) : null,
      onError: (Object e, StackTrace st) {
        debugPrint('Voice engine failed to start: $e\n$st');
        if (mounted) {
          setState(
            () => _error =
                'Voice is off. Check that a microphone is '
                'connected and allowed for CruDoc in system settings.',
          );
        }
      },
    );
  }

  AppLifecycleListener? _lifecycle;
  StreamSubscription<void>? _startSub;
  StreamSubscription<String>? _problemSub;
  DateTime? _keyDownAt;

  /// The last result stays up a few seconds, then the pill shrinks back
  /// to its resting size, like the iPhone's island.
  bool _showResult = true;
  Timer? _shrink;

  void _onUnderstood() {
    _shrink?.cancel();
    if (mounted && !_showResult) setState(() => _showResult = true);
    _shrink = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      // Still in use: a form waiting for "confirm", a missing field, an
      // open question, or speech. Check again later.
      final busy =
          _voice.ready.value ||
          _voice.hint.value != null ||
          _voice.asking.value != null ||
          _listening;
      if (busy) {
        _onUnderstood();
      } else {
        setState(() => _showResult = false);
      }
    });
  }

  /// Space held while typing: the field and what it held before the key.
  EditableText? _field;
  TextEditingValue? _fieldBefore;
  bool _fromField = false;

  /// The text field being typed in, if any.
  static EditableText? _typingField() {
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx == null) return null;
    final w = ctx.widget;
    if (w is EditableText) return w;
    return ctx.findAncestorWidgetOfExactType<EditableText>();
  }

  /// Hold Space (or F2): push-to-talk. Tap it: hands-free on or off. In a
  /// text field a tap still types a space; holding it switches to voice.
  bool _onKey(KeyEvent e) {
    // Nothing may be spoken or confirmed behind the app lock.
    if (AppLockController.active?.locked ?? false) return false;
    // The tour takes Enter, Space and the arrows while it is up.
    if (TutorialController.isShowing) return false;
    final ask = _voice.asking.value;

    // Enter confirms an active form or answers an open question on the pill.
    if (e is KeyDownEvent) {
      final isEnter =
          e.logicalKey == LogicalKeyboardKey.enter ||
          e.logicalKey == LogicalKeyboardKey.numpadEnter;
      if (isEnter) {
        final field = _typingField();
        final isMultiline =
            field != null && (field.maxLines == null || field.maxLines! > 1);
        final isControl =
            HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed;

        // In a multiline text area, allow normal Enter for newline unless Ctrl is held.
        // In all other cases (single-line fields, or outside fields), Enter confirms.
        if (!isMultiline || isControl) {
          if (ask != null && ask.options.isNotEmpty) {
            _voice.pickChoice(0);
            return true;
          }
          if (_voice.canConfirm) {
            _voice.confirm();
            return true;
          }
        }
      }
    }

    // 1–4 answer the question on the pill.
    if (ask != null && e is KeyDownEvent && _typingField() == null) {
      const keys = [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
      ];
      final i = keys.indexOf(e.logicalKey);
      if (i >= 0 && i < ask.options.length) {
        _voice.pickChoice(i);
        return true;
      }
    }
    final space = e.logicalKey == LogicalKeyboardKey.space;
    if (!space && e.logicalKey != LogicalKeyboardKey.f2) return false;
    if (!_loaded) return false;

    if (e is KeyDownEvent) {
      final field = space ? _typingField() : null;
      _keyDownAt = DateTime.now();
      _fromField = field != null;
      if (field != null) {
        // Might just be typing a space: wait to see if it's held.
        _field = field;
        _fieldBefore = field.controller.value;
        return false;
      }
      if (!_engine.handsFree) _talk();
      return true;
    }
    if (e is KeyRepeatEvent) {
      if (_fromField && !_engine.isListening && !_engine.handsFree) {
        // Held in a text field: talk instead of typing. Leave the field
        // and take back the spaces the hold typed.
        FocusManager.instance.primaryFocus?.unfocus();
        final before = _fieldBefore;
        if (before != null) _field?.controller.value = before;
        _talk();
      }
      return _keyDownAt != null;
    }
    if (e is KeyUpEvent && _keyDownAt != null) {
      final held = DateTime.now().difference(_keyDownAt!);
      _keyDownAt = null;
      _field = null;
      _fieldBefore = null;
      if (_fromField) {
        _fromField = false;
        if (_engine.isListening && !_engine.handsFree) _engine.stop();
        return false;
      }
      if (held < const Duration(milliseconds: 300)) {
        _toggleHandsFree();
      } else if (!_engine.handsFree) {
        _engine.stop();
      }
      return true;
    }
    return false;
  }

  void _talk() {
    _stopHint = 'Release to send';
    _engine.start().catchError(_onTalkFailed);
  }

  /// How the island says to finish what is being said.
  String _stopHint = 'Release to send';

  /// Phones: a hold on the bottom bar or the page. It listens on after the
  /// finger lifts, until a tap or a silence.
  void _holdTalk() {
    setState(() {
      _stopHint = 'Tap to stop';
      _heard = '';
    });
    _engine
        .start(untilQuiet: true)
        .then(
          (_) {
            // The scribe has the mic, or a tap came first.
            if (!_engine.isListening) VoiceHold.ended();
          },
          onError: (Object e) {
            VoiceHold.ended();
            _onTalkFailed(e);
          },
        );
  }

  /// Tablets: a tap on the pill's mic listens until the doctor pauses.
  void _talkOnce() {
    _engine.listenOnce().catchError(_onTalkFailed);
  }

  void _onTalkFailed(Object err) {
    if (!mounted) return;
    // On a phone it's shown in the island, and the next hold tries again
    // (the mic may have been refused once).
    if (SpeechEngine.onPhone) {
      _voice.understood.value = err is StateError ? err.message : '$err';
      return;
    }
    setState(() => _error = 'Microphone failed: $err');
  }

  Future<void> _toggleHandsFree() async {
    final on = !_engine.handsFree;
    // A tap also started push-to-talk; drop that sliver of audio.
    if (_engine.isListening) await _engine.stop();
    await _engine.setHandsFree(on);
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    _lifecycle?.dispose();
    _sub?.cancel();
    _startSub?.cancel();
    _problemSub?.cancel();
    _shrink?.cancel();
    _voice.understood.removeListener(_onUnderstood);
    _voice.dispose();
    if (!_isDuplicate) VoiceHold.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isDuplicate) return widget.child;
    // Phone-sized: the island in the status bar instead of the pill.
    if (!usesDesktopLayout(context)) {
      AppNotices.hosted = false; // MobileIsland sets it when signed in
      final signedIn =
          ref.watch(authStateProvider).value != null ||
          DemoSessionService.isDemoMode;
      if (voiceInputSupported && signedIn && _loaded && _error == null) {
        VoiceHold.attach(
          start: _holdTalk,
          prepare: _engine.prepare,
          stop: _engine.stop,
          level: _engine.level,
        );
      } else {
        VoiceHold.detach();
      }
      final page = ListenableBuilder(
        listenable: Listenable.merge([
          DisplayCorners.android,
          DisplayCorners.cutouts,
          DisplayCorners.model,
        ]),
        child: widget.child,
        builder: (context, child) {
          final media = MediaQuery.of(context);
          final extra = signedIn ? IslandGeometry.of(context).reserveTop : 0.0;
          return MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(top: media.padding.top + extra),
              viewPadding: media.viewPadding.copyWith(
                top: media.viewPadding.top + extra,
              ),
            ),
            child: child!,
          );
        },
      );
      return Stack(
        children: [
          // Pages start below the resting island where it reaches past the
          // system's own top inset (notch lip, phones with no cutout).
          voiceInputSupported ? VoiceHoldPage(child: page) : page,
          if (voiceInputSupported)
            const Positioned.fill(child: VoiceHoldScrim()),
          Positioned.fill(
            child: ListenableBuilder(
              listenable: Listenable.merge([
                VoiceHold.session,
                _voice.understood,
                _voice.ready,
                _voice.hint,
                _voice.asking,
              ]),
              builder: (context, _) => MobileIsland(
                navContext: () =>
                    appRouter.routerDelegate.navigatorKey.currentContext ??
                    context,
                voice: IslandVoice(
                  available: voiceInputSupported && _loaded && _error == null,
                  listening: _listening || VoiceHold.session.value != null,
                  stopHint: _stopHint,
                  heard: _heard,
                  understood: _showResult ? _voice.understood.value : null,
                  ready: _voice.ready.value,
                  need: _voice.hint.value,
                  error: _error,
                  ask: _voice.asking.value,
                  level: _engine.level,
                  onTalkStart: _talk,
                  onTalkEnd: () {
                    if (!_engine.handsFree) _engine.stop();
                  },
                  onPick: (i) => _voice.pickChoice(i),
                ),
              ),
            ),
          ),
        ],
      );
    }
    AppNotices.hosted = true;
    VoiceHold.detach();
    final listenable = Listenable.merge([
      _voice.understood,
      _voice.ready,
      _voice.hint,
      _voice.asking,
      AppNotices.current,
      VoicePillAvoid._clearances,
    ]);
    return Stack(
      children: [
        widget.child,
        ListenableBuilder(
          listenable: listenable,
          builder: (context, _) {
            final notice = AppNotices.current.value;
            if (!voiceInputSupported && notice == null) {
              return const SizedBox.shrink();
            }
            final understood = _showResult ? _voice.understood.value : null;
            // The island: always at the top of the window, small at rest and
            // growing downwards while talking.
            return Positioned(
              left: CruSpace.s16,
              right: CruSpace.s16,
              top: CruSpace.s8,
              child: Center(
                child: Material(
                  type: MaterialType.transparency,
                  child: TutorialAnchor(
                    target: TutorialTarget.voicePill,
                    shape: TutorialShape.stadium,
                    child: _Strip(
                      listening: _listening,
                      loaded: _loaded,
                      error: _error,
                      understood: understood,
                      notice: notice,
                      ready: _voice.ready.value,
                      need: _voice.hint.value,
                      heard: _heard,
                      ms: _ms,
                      handsFree: _engine.handsFree,
                      tapToTalk: SpeechEngine.onPhone,
                      onMic: !_loaded
                          ? null
                          : SpeechEngine.onPhone
                          ? _talkOnce
                          : _toggleHandsFree,
                      ask: _voice.asking.value,
                      level: _engine.level,
                      onPick: (i) => _voice.pickChoice(i),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// The island's colours: dark with white text in the light theme, white with
/// dark text in the evening theme.
class _Ink {
  _Ink(CruColors c)
    : bg = c.isEvening ? c.label : c.ink,
      fg = c.isEvening ? c.canvas : c.surface,
      ai = c.isEvening ? c.ai : c.aiTint,
      amber = c.isEvening ? c.amber : c.amberTint;

  final Color bg;
  final Color fg;
  final Color ai;
  final Color amber;

  Color get fg2 => fg.withValues(alpha: 0.72);
  Color get fg3 => fg.withValues(alpha: 0.55);
  Color get row => fg.withValues(alpha: 0.10);
  Color get rowHover => fg.withValues(alpha: 0.18);
}

/// What the pill is doing; each has its own contents and size.
enum _Mode { resting, listening, result, question, notice }

/// The voice pill: one rounded surface that grows and shrinks to fit what
/// it is doing, like the iPhone's island. At rest it is a small capsule;
/// while listening it widens with the words and sound bars; with a result
/// it shows one line; with a question it opens into a card of choices
/// (say one, tap it, or press its number). The old contents fade out
/// inside while the new ones fade and settle in, so it reads as the same
/// object changing shape rather than one widget swapped for another.
class _Strip extends StatelessWidget {
  const _Strip({
    required this.listening,
    required this.loaded,
    required this.error,
    required this.understood,
    required this.notice,
    required this.ready,
    required this.need,
    required this.heard,
    required this.ms,
    required this.handsFree,
    required this.tapToTalk,
    required this.onMic,
    required this.ask,
    required this.onPick,
    required this.level,
  });

  /// Always listening; utterances end at pauses.
  final bool handsFree;

  /// Tapping the mic switches hands-free on or off; with [tapToTalk] it
  /// listens until the doctor pauses.
  final VoidCallback? onMic;

  /// A tablet: no Space key to hold, so the mic is tapped instead.
  final bool tapToTalk;

  final bool listening;
  final bool loaded;
  final String? error;
  final String? understood;

  /// A message from the app (a saved/moved/failed line, maybe with Undo).
  final AppNotice? notice;
  final bool ready;

  /// Required fields the open form still needs.
  final String? need;
  final String heard;
  final int? ms;

  /// The question waiting for an answer, if any.
  final VoiceAsk? ask;
  final void Function(int index) onPick;

  /// Mic loudness while listening, for the sound bars.
  final ValueListenable<double> level;

  /// Shape changes: a little longer than a fade so the resize reads as
  /// one continuous movement.
  static const _morph = Duration(milliseconds: 280);

  /// Contents never overlap: the old ones are gone in [_fadeOut], and
  /// the new ones only start appearing after that ([_fadeIn]).
  static const _fadeIn = Duration(milliseconds: 260);
  static const _fadeOut = Duration(milliseconds: 90);
  static const _inCurve = Interval(0.35, 1, curve: Curves.easeOutCubic);

  /// Half the capsule's height, so it stays a true capsule, and close to
  /// the card radius so the corners ease rather than snap.
  static const _capsuleRadius = 20.0;
  static const _maxWidth = 560.0;
  static const _cardWidth = 400.0;

  /// Keeps the newest words in view, like a live caption.
  static String _tail(String s, int max) =>
      s.length <= max ? s : '…${s.substring(s.length - max)}';

  _Mode get _mode {
    if (ask != null) return _Mode.question;
    if (listening) return _Mode.listening;
    if (notice != null) return _Mode.notice;
    final hasLine = understood != null && understood!.isNotEmpty;
    // A failed voice set-up rests as a small "Voice off" pill rather
    // than a long error across the top of every page.
    if (error != null) return _Mode.resting;
    if (!loaded || hasLine) return _Mode.result;
    return _Mode.resting;
  }

  @override
  Widget build(BuildContext context) {
    final k = _Ink(context.cru);
    final mode = _mode;

    final Widget contents = switch (mode) {
      _Mode.resting => _resting(k),
      _Mode.listening => _listening(k),
      _Mode.result => _result(k),
      _Mode.question => _question(k),
      _Mode.notice => _notice(k),
    };

    final counting = (notice?.countdown ?? false) ? notice : null;
    return CountdownBorder(
      notice: counting,
      time: counting?.duration ?? Duration.zero,
      visible: mode == _Mode.notice,
      radius: _capsuleRadius,
      color: CruBrand.ink300,
      child: _surface(k, mode, contents),
    );
  }

  Widget _surface(_Ink k, _Mode mode, Widget contents) {
    return AnimatedContainer(
      duration: _morph,
      curve: Curves.easeOutCubic,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: k.bg,
        borderRadius: BorderRadius.circular(
          mode == _Mode.question ? CruRadius.card : _capsuleRadius,
        ),
        border: listening || ready || ask != null
            ? Border.all(color: k.ai)
            : null,
      ),
      child: AnimatedSize(
        duration: _morph,
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: _fadeIn,
          reverseDuration: _fadeOut,
          switchInCurve: _inCurve,
          switchOutCurve: Curves.easeOutCubic,
          // The new contents set the size; the old ones fade out on top
          // without holding the surface at their size.
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [
              for (final p in previous)
                Positioned.fill(
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minWidth: 0,
                    maxWidth: _maxWidth,
                    minHeight: 0,
                    maxHeight: double.infinity,
                    child: p,
                  ),
                ),
              ?current,
            ],
          ),
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              alignment: Alignment.topCenter,
              scale: Tween(begin: 0.96, end: 1.0).animate(animation),
              child: child,
            ),
          ),
          child: KeyedSubtree(
            key: ValueKey(
              mode == _Mode.question
                  ? 'question:${ask!.prompt}'
                  : mode == _Mode.notice
                  ? 'notice:${identityHashCode(notice)}'
                  : mode,
            ),
            child: contents,
          ),
        ),
      ),
    );
  }

  Widget _micIcon(_Ink c, IconData icon, {required bool lit}) =>
      GestureDetector(
        onTap: onMic,
        child: MouseRegion(
          cursor: onMic == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: Icon(icon, size: 18, color: lit ? c.ai : c.fg3),
        ),
      );

  TextStyle _lineStyle(_Ink c) => CruType.callout.copyWith(
    color: c.fg,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// Small capsule: how to start.
  Widget _resting(_Ink c) {
    final pill = Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s12,
        CruSpace.s8,
        CruSpace.s16,
        CruSpace.s8,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _micIcon(
            c,
            error != null
                ? PhosphorIconsRegular.microphoneSlash
                : handsFree
                ? PhosphorIconsRegular.ear
                : PhosphorIconsRegular.microphone,
            lit: handsFree && error == null,
          ),
          const SizedBox(width: CruSpace.s8),
          Text(
            error != null
                ? 'Voice off'
                : handsFree
                ? 'Hands-free'
                : tapToTalk
                ? 'Tap to talk'
                : 'Hold Space',
            style: CruType.callout.copyWith(color: c.fg2),
          ),
        ],
      ),
    );
    if (error == null) return pill;
    // Why it's off, on hover or tap. Not a Tooltip: the pill sits above the
    // Navigator, so there is no Overlay for a tooltip to float in.
    return _OffReason(
      reason: error!.replaceFirst('Bad state: ', ''),
      style: CruType.caption.copyWith(color: c.fg3),
      child: pill,
    );
  }

  /// A message from the app. A change (a visit moved) shows what it was
  /// and what it is now; the action (Undo) is a bright button on the right.
  Widget _notice(_Ink c) {
    final n = notice!;
    final change = n.from != null && n.to != null;
    return ConstrainedBox(
      constraints: BoxConstraints(
        minWidth: change ? 400 : 260,
        maxWidth: _maxWidth,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          CruSpace.s20,
          CruSpace.s12,
          CruSpace.s12,
          CruSpace.s12,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    n.text,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: _lineStyle(
                      c,
                    ).copyWith(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  if (change) ...[
                    const SizedBox(height: CruSpace.s4),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            n.from!,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.caption.copyWith(
                              color: c.fg3,
                              decoration: TextDecoration.lineThrough,
                              decorationColor: c.fg3,
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: CruSpace.s8,
                          ),
                          child: Icon(
                            PhosphorIconsRegular.arrowRight,
                            size: 14,
                            color: c.fg2,
                          ),
                        ),
                        Flexible(
                          child: Text(
                            n.to!,
                            overflow: TextOverflow.ellipsis,
                            style: CruType.caption.copyWith(
                              color: c.fg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (n.secondLabel != null) ...[
              const SizedBox(width: CruSpace.s20),
              _noticeButton(c, n.secondLabel!, n.onSecond, filled: false),
            ],
            if (n.actionLabel != null) ...[
              SizedBox(
                width: n.secondLabel != null ? CruSpace.s8 : CruSpace.s20,
              ),
              _noticeButton(c, n.actionLabel!, n.onAction),
            ],
          ],
        ),
      ),
    );
  }

  Widget _noticeButton(
    _Ink c,
    String label,
    VoidCallback? run, {
    bool filled = true,
  }) => GestureDetector(
    onTap: () {
      AppNotices.clear();
      run?.call();
    },
    child: MouseRegion(
      cursor: SystemMouseCursors.click,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s20,
          vertical: CruSpace.s10,
        ),
        decoration: BoxDecoration(
          color: filled ? c.fg : c.row,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: CruType.callout.copyWith(
            color: filled ? c.bg : c.fg,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
  );

  /// Wider capsule: sound bars and the words as they come, and under
  /// them, live, what the app makes of them.
  Widget _listening(_Ink c) {
    final response = understood;
    final hasResponse = response != null && response.isNotEmpty;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 280, maxWidth: _maxWidth),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s16,
          vertical: CruSpace.s10,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _Bars(level: level, color: c.ai),
                const SizedBox(width: CruSpace.s12),
                Flexible(
                  child: Text(
                    heard.isEmpty ? 'Listening…' : _tail(heard, 56),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: hasResponse
                        ? CruType.caption.copyWith(color: c.fg3)
                        : _lineStyle(c),
                  ),
                ),
              ],
            ),
            if (hasResponse) ...[
              const SizedBox(height: CruSpace.s4),
              Padding(
                // Lines up with the words, past the sound bars.
                padding: const EdgeInsets.only(left: 18 + CruSpace.s12),
                child: Text(
                  response,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _lineStyle(c),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Capsule with what happened, and what's next ("say confirm").
  Widget _result(_Ink c) {
    final String line;
    if (error != null) {
      line = error!;
    } else if (!loaded) {
      line = 'Loading voice model…';
    } else {
      line = understood!;
    }
    final hint = ready
        ? 'say "confirm" or press Enter'
        : need ?? (ms != null && loaded && error == null ? '$ms ms' : null);
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: _maxWidth),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s16,
          vertical: CruSpace.s10,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _micIcon(
              c,
              handsFree
                  ? PhosphorIconsRegular.ear
                  : PhosphorIconsRegular.microphone,
              lit: ready || handsFree,
            ),
            const SizedBox(width: CruSpace.s8),
            Flexible(
              // A new result fades in over the last one.
              child: AnimatedSwitcher(
                duration: _fadeIn,
                reverseDuration: _fadeOut,
                switchInCurve: _inCurve,
                switchOutCurve: Curves.easeOutCubic,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.centerLeft,
                  children: [...previous, ?current],
                ),
                child: Text(
                  line,
                  key: ValueKey(line),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: _lineStyle(c),
                ),
              ),
            ),
            if (hint != null) ...[
              const SizedBox(width: CruSpace.s12),
              Text(
                hint,
                style: CruType.caption.copyWith(
                  color: ready
                      ? c.ai
                      : need != null
                      ? c.amber
                      : c.fg3,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Card: the question and its choices.
  Widget _question(_Ink c) => SizedBox(
    width: _cardWidth,
    child: Padding(
      padding: const EdgeInsets.all(CruSpace.s12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CruSpace.s4),
            child: Row(
              children: [
                Icon(PhosphorIconsRegular.question, size: 18, color: c.ai),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: Text(
                    ask!.prompt,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.headline.copyWith(color: c.fg),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: CruSpace.s12),
          for (var i = 0; i < ask!.options.length; i++) ...[
            if (i > 0) const SizedBox(height: CruSpace.s4),
            _ChoiceRow(
              ink: c,
              index: i,
              choice: ask!.options[i],
              onTap: () => onPick(i),
            ),
          ],
          const SizedBox(height: CruSpace.s8),
          Text(
            'Say it, tap it, or press its number',
            textAlign: TextAlign.center,
            style: CruType.caption.copyWith(color: c.fg3),
          ),
        ],
      ),
    ),
  );
}

/// One answer in the open pill: its number, what it is, and a detail line.
class _ChoiceRow extends StatefulWidget {
  const _ChoiceRow({
    required this.ink,
    required this.index,
    required this.choice,
    required this.onTap,
  });

  final _Ink ink;
  final int index;
  final VoiceChoice choice;
  final VoidCallback onTap;

  @override
  State<_ChoiceRow> createState() => _ChoiceRowState();
}

class _ChoiceRowState extends State<_ChoiceRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.ink;
    final detail = widget.choice.detail;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s12,
            vertical: CruSpace.s8,
          ),
          decoration: BoxDecoration(
            color: _hover ? c.rowHover : c.row,
            borderRadius: BorderRadius.circular(CruRadius.control),
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: c.ai.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(CruRadius.full),
                ),
                child: Text(
                  '${widget.index + 1}',
                  style: CruType.caption.copyWith(
                    color: c.ai,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: CruSpace.s12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.choice.label,
                      style: CruType.callout.copyWith(color: c.fg),
                    ),
                    if (detail != null)
                      Text(
                        detail,
                        style: CruType.caption.copyWith(
                          color: c.fg3,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Four bars that rise and fall with the doctor's voice.
class _Bars extends StatelessWidget {
  const _Bars({required this.level, required this.color});

  final ValueListenable<double> level;
  final Color color;

  static const _shape = [0.55, 1.0, 0.75, 0.4];
  static const _height = 16.0;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: _height,
      child: ValueListenableBuilder<double>(
        valueListenable: level,
        builder: (context, v, _) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < _shape.length; i++) ...[
              if (i > 0) const SizedBox(width: CruSpace.s2),
              AnimatedContainer(
                duration: const Duration(milliseconds: 90),
                curve: Curves.easeOutCubic,
                width: 3,
                height: 4 + (_height - 4) * (0.2 + 0.8 * v) * _shape[i],
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(CruRadius.full),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The "Voice off" pill; hovering or tapping it shows why underneath.
class _OffReason extends StatefulWidget {
  const _OffReason({
    required this.reason,
    required this.style,
    required this.child,
  });

  final String reason;
  final TextStyle style;
  final Widget child;

  @override
  State<_OffReason> createState() => _OffReasonState();
}

class _OffReasonState extends State<_OffReason> {
  bool _hover = false;
  bool _pinned = false;

  @override
  Widget build(BuildContext context) {
    final open = _hover || _pinned;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _pinned = !_pinned),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            widget.child,
            if (open)
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    CruSpace.s16,
                    0,
                    CruSpace.s16,
                    CruSpace.s8,
                  ),
                  child: Text(
                    widget.reason,
                    style: widget.style,
                    textAlign: TextAlign.center,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Wrap a bar fixed to the bottom of a page (Save / Book buttons): while it
/// is on screen, the resting voice pill sits just above it instead of on
/// top of its buttons.
class VoicePillAvoid extends StatefulWidget {
  const VoicePillAvoid({super.key, required this.child});

  final Widget child;

  /// Height of each mounted bar, by its state.
  static final ValueNotifier<Map<Object, double>> _clearances = ValueNotifier(
    const {},
  );

  /// How far the resting pill must rise: the tallest bar on screen.
  static double get clearance =>
      _clearances.value.values.fold(0.0, (a, b) => a > b ? a : b);

  @override
  State<VoicePillAvoid> createState() => _VoicePillAvoidState();
}

class _VoicePillAvoidState extends State<VoicePillAvoid> {
  final _key = GlobalKey();

  void _measure(Duration _) {
    if (!mounted) return;
    final box = _key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final height = box.size.height;
    final current = VoicePillAvoid._clearances.value;
    if (current[this] == height) return;
    VoicePillAvoid._clearances.value = {...current, this: height};
  }

  @override
  void dispose() {
    final self = this;
    // Not during the frame that tears this page down; drop only this bar,
    // so a bar measured in the meantime is kept.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final current = VoicePillAvoid._clearances.value;
      if (!current.containsKey(self)) return;
      VoicePillAvoid._clearances.value = Map.of(current)..remove(self);
    });
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback(_measure);
    return KeyedSubtree(key: _key, child: widget.child);
  }
}
