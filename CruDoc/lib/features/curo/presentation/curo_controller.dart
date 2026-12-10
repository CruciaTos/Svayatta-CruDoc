import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/curo/data/curo_client.dart';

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
  });

  final int id;
  final CuroAuthor author;
  final String text;

  /// Curo declined an unrelated request.
  final bool refused;

  /// Something went wrong reaching Curo; shown, never sent as history.
  final bool failed;
  final List<CuroAction> actions;
}

class CuroChatState {
  const CuroChatState({
    this.messages = const [],
    this.sending = false,
    this.conversationId,
    this.actionStates = const {},
  });

  final List<CuroMessage> messages;
  final bool sending;
  final String? conversationId;
  final Map<String, CuroActionState> actionStates;

  CuroActionState stateOf(CuroAction a) =>
      actionStates[a.id] ?? CuroActionState.pending;

  CuroChatState copyWith({
    List<CuroMessage>? messages,
    bool? sending,
    String? conversationId,
    Map<String, CuroActionState>? actionStates,
  }) => CuroChatState(
    messages: messages ?? this.messages,
    sending: sending ?? this.sending,
    conversationId: conversationId ?? this.conversationId,
    actionStates: actionStates ?? this.actionStates,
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

  @override
  CuroChatState build() => const CuroChatState();

  CuroMessage _say(
    String text, {
    bool refused = false,
    bool failed = false,
    List<CuroAction> actions = const [],
  }) => CuroMessage(
    id: _nextId++,
    author: CuroAuthor.curo,
    text: text,
    refused: refused,
    failed: failed,
    actions: actions,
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
      final reply = await _client.send(
        conversationId: state.conversationId,
        message: text,
      );
      state = state.copyWith(
        sending: false,
        conversationId: reply.conversationId,
        messages: [
          ...state.messages,
          _say(reply.reply, refused: reply.refused, actions: reply.actions),
        ],
      );
    } on CuroException catch (e) {
      state = state.copyWith(sending: false);
      _add(_say(e.message, failed: true));
    }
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
