import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool_executor.dart';
import 'package:doctor_management_app/features/ai_tools/tools/all_tools.dart';
import 'package:doctor_management_app/features/curo/data/curo_client.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_tool_host.dart';

enum CuroAuthor { person, curo }

enum CuroActionState { pending, working, done, dismissed }

class CuroMessage {
  const CuroMessage({
    required this.id,
    required this.author,
    required this.text,
    this.refused = false,
    this.failed = false,
    this.actions = const [],
    this.undo,
    this.undoLabel,
  });

  final int id;
  final CuroAuthor author;
  final String text;

  /// Curo declined an unrelated request.
  final bool refused;

  /// Something went wrong reaching Curo; shown, never sent as history.
  final bool failed;
  final List<CuroAction> actions;

  /// Reverses the app changes Curo made this turn (phone tools with undo).
  final Future<void> Function()? undo;
  final String? undoLabel;
}

/// A phone tool waiting for the person's tap before it runs.
class CuroToolConfirm {
  const CuroToolConfirm(this.text);
  final String text;
}

class CuroChatState {
  const CuroChatState({
    this.messages = const [],
    this.sending = false,
    this.conversationId,
    this.actionStates = const {},
    this.working,
    this.confirming,
    this.undone = const {},
  });

  final List<CuroMessage> messages;
  final bool sending;
  final String? conversationId;
  final Map<String, CuroActionState> actionStates;

  /// The app tool running for Curo right now ("Working… Find patient").
  final String? working;

  /// An app action that needs the person's Confirm first.
  final CuroToolConfirm? confirming;

  /// Messages whose changes were undone.
  final Set<int> undone;

  CuroActionState stateOf(CuroAction a) =>
      actionStates[a.id] ?? CuroActionState.pending;

  CuroChatState copyWith({
    List<CuroMessage>? messages,
    bool? sending,
    String? conversationId,
    Map<String, CuroActionState>? actionStates,
    String? Function()? working,
    CuroToolConfirm? Function()? confirming,
    Set<int>? undone,
  }) => CuroChatState(
    messages: messages ?? this.messages,
    sending: sending ?? this.sending,
    conversationId: conversationId ?? this.conversationId,
    actionStates: actionStates ?? this.actionStates,
    working: working != null ? working() : this.working,
    confirming: confirming != null ? confirming() : this.confirming,
    undone: undone ?? this.undone,
  );
}

final curoClientProvider = Provider<CuroClient>((ref) => CuroClient());

/// Whether the person allowed AI features (Settings > AI assistance).
final curoConsentProvider = Provider<Future<bool> Function()>(
  (ref) => () => AiConsent.granted,
);

/// Curo's conversation for this app session: it stays while the panel is
/// closed and reopened, and ends with "New conversation" or sign-out.
final curoChatProvider = NotifierProvider<CuroChatController, CuroChatState>(
  CuroChatController.new,
);

class CuroChatController extends Notifier<CuroChatState> {
  int _nextId = 0;

  CuroClient get _client => ref.read(curoClientProvider);

  /// Set by the open chat panel: lets Curo run the app's tools.
  CuroToolHost? _host;
  Completer<bool>? _confirm;

  void attach(CuroToolHost? host) {
    _host = host;
    if (host != null) _client.warmUp();
  }

  @override
  CuroChatState build() {
    // The chat bar is on Home: wake the server as soon as Curo is in view.
    Future.microtask(() => _client.warmUp());
    return const CuroChatState();
  }

  CuroMessage _say(
    String text, {
    bool refused = false,
    bool failed = false,
    List<CuroAction> actions = const [],
    Future<void> Function()? undo,
    String? undoLabel,
  }) => CuroMessage(
    id: _nextId++,
    author: CuroAuthor.curo,
    text: text,
    refused: refused,
    failed: failed,
    actions: actions,
    undo: undo,
    undoLabel: undoLabel,
  );

  void _add(CuroMessage m) =>
      state = state.copyWith(messages: [...state.messages, m]);

  Future<void> send(String raw) async {
    final text = raw.trim();
    if (text.isEmpty || state.sending) return;
    _add(CuroMessage(id: _nextId++, author: CuroAuthor.person, text: text));
    if (!await ref.read(curoConsentProvider)()) {
      _add(
        _say(
          'Curo uses Google Gemini. Turn on AI features in '
          'Settings > AI assistance to use it.',
          failed: true,
        ),
      );
      return;
    }
    state = state.copyWith(sending: true);
    try {
      final host = _host;
      final ctx = host?.context();
      var reply = await _client.send(
        conversationId: state.conversationId,
        message: text,
        clientTools: ctx == null
            ? const []
            : ref.read(aiToolRegistryProvider).manifestFor(ctx),
        screen: ctx?.screen,
      );
      state = state.copyWith(conversationId: reply.conversationId);
      final undos = <Future<void> Function()>[];
      String? undoLabel;
      // Curo paused for the phone's tools: run them, answer, until it replies.
      while (reply.clientCalls.isNotEmpty) {
        final results = <CuroToolResult>[];
        for (final call in reply.clientCalls) {
          final r = await _runTool(call);
          if (r.undo != null) {
            undos.add(r.undo!);
            undoLabel = r.summary ?? undoLabel;
          }
          results.add(
            CuroToolResult(
              callId: call.callId,
              ok: r.ok,
              result: r.ok ? r.toModelJson() : null,
              error: r.ok ? null : (r.error ?? 'It failed.'),
            ),
          );
        }
        state = state.copyWith(working: () => null);
        reply = await _client.sendToolResults(
          conversationId: reply.conversationId,
          results: results,
        );
      }
      Future<void> undoAll() async {
        for (final u in undos.reversed) {
          try {
            await u();
          } catch (e) {
            debugPrint('[Curo] undo failed: $e');
          }
        }
      }

      state = state.copyWith(
        sending: false,
        working: () => null,
        conversationId: reply.conversationId,
        messages: [
          ...state.messages,
          _say(
            reply.reply,
            refused: reply.refused,
            actions: reply.actions,
            undo: undos.isEmpty ? null : undoAll,
            undoLabel: undoLabel,
          ),
        ],
      );
    } on CuroException catch (e) {
      state = state.copyWith(
        sending: false,
        working: () => null,
        confirming: () => null,
      );
      _add(_say(e.message, failed: true));
    }
  }

  /// Runs one tool Curo asked for, through the same executor voice uses
  /// (permissions, argument checks, audit). Confirm-level tools wait for the
  /// person's tap on the card in the chat.
  Future<AiToolResult> _runTool(CuroClientCall call) async {
    final host = _host;
    if (host == null) {
      return AiToolResult.error('The chat was closed, so the app could not do it.');
    }
    final registry = ref.read(aiToolRegistryProvider);
    final tool = registry[call.name];
    state = state.copyWith(
      working: () => tool?.name.replaceAll('_', ' ') ?? call.name,
    );
    final executor = AiToolExecutor(
      registry,
      confirm: (tool, text) {
        final done = _confirm = Completer<bool>();
        state = state.copyWith(confirming: () => CuroToolConfirm(text));
        return done.future;
      },
    );
    final result = await executor.execute(host.context(), call.name, call.args);
    if (result.ok && const {'open_screen', 'open_patient', 'open_file'}.contains(call.name)) {
      host.onNavigated();
    }
    return result;
  }

  /// The person answered the confirm card.
  void answerConfirm(bool yes) {
    final done = _confirm;
    _confirm = null;
    state = state.copyWith(confirming: () => null);
    if (done != null && !done.isCompleted) done.complete(yes);
  }

  Future<void> undo(CuroMessage m) async {
    final u = m.undo;
    if (u == null || state.undone.contains(m.id)) return;
    state = state.copyWith(undone: {...state.undone, m.id});
    await u();
  }

  void _setAction(CuroAction a, CuroActionState s) =>
      state = state.copyWith(actionStates: {...state.actionStates, a.id: s});

  /// The person pressed Confirm: the server makes the change, not the AI.
  Future<void> confirm(CuroAction a) async {
    final conversation = state.conversationId;
    if (conversation == null || state.stateOf(a) != CuroActionState.pending) {
      return;
    }
    _setAction(a, CuroActionState.working);
    try {
      final reply = await _client.confirm(
        conversationId: conversation,
        actionId: a.id,
      );
      _setAction(a, CuroActionState.done);
      _add(_say(reply.reply));
    } on CuroException catch (e) {
      // Gone (expired or already used) can't be tried again; anything else can.
      _setAction(
        a,
        e.status == 404 ? CuroActionState.dismissed : CuroActionState.pending,
      );
      _add(_say(e.message, failed: true));
    }
  }

  Future<void> dismiss(CuroAction a) async {
    final conversation = state.conversationId;
    if (state.stateOf(a) != CuroActionState.pending) return;
    _setAction(a, CuroActionState.dismissed);
    if (conversation == null) return;
    try {
      await _client.dismiss(conversationId: conversation, actionId: a.id);
    } on CuroException catch (_) {
      // It expires on the server anyway.
    }
  }

  /// Starts over; the server forgets the old conversation.
  Future<void> newConversation() async {
    answerConfirm(false);
    final old = state.conversationId;
    state = const CuroChatState();
    if (old == null) return;
    try {
      await _client.forget(old);
    } on CuroException catch (_) {
      // Forgotten on the server after a few hours regardless.
    }
  }
}
