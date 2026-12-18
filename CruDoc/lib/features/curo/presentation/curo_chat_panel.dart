import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';
import 'package:doctor_management_app/features/advisor/domain/advisor_models.dart';
import 'package:doctor_management_app/features/curo/data/curo_client.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_controller.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_hint_typer.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_tool_host.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Questions Curo handles, shown one at a time as the chat bar's hint.
const curoHintQuestions = [
  'How many appointments today?',
  "Tell me today's schedule",
  'Any free slots this evening?',
  'Book a visit for tomorrow morning',
  'How do I add a team member?',
  'What are the clinic hours?',
  'Who is on my team?',
];

/// The Curo conversation: the floating panel's content on a computer, the
/// sheet on a phone. Curo's words are violet (AI content); a booking or
/// cancellation it prepares waits for the person's Confirm.
class CuroChatPanel extends ConsumerStatefulWidget {
  const CuroChatPanel({
    super.key,
    required this.onClose,
    this.hint = 'Ask Curo…',
    this.morph,
  });

  final VoidCallback onClose;

  /// The composer's placeholder while it is empty.
  final String hint;

  /// 0 to 1 while a chat bar is growing into this chat (see
  /// [showCuroSheet]): the header and messages fade in above the composer,
  /// which starts flush with the bar and settles into its padding. Null
  /// (the computer's panel): fully shown.
  final Animation<double>? morph;

  @override
  ConsumerState<CuroChatPanel> createState() => _CuroChatPanelState();
}

class _CuroChatPanelState extends ConsumerState<CuroChatPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();
  late final CuroChatController _chat = ref.read(curoChatProvider.notifier);

  @override
  void initState() {
    super.initState();
    // Curo may ask the app to do things while this chat is open. Opening a
    // screen or patient closes the chat so it shows.
    _chat.attach(
      CuroToolHost.of(ref, () => context, onNavigated: widget.onClose),
    );
  }

  @override
  void dispose() {
    _chat.attach(null);
    _chat.answerConfirm(false);
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// A suggestion goes into the box, not straight to Curo: the person reads
  /// it, may change it, and sends it themself.
  void _fillPrompt(String prompt) {
    _input.value = TextEditingValue(
      text: prompt,
      selection: TextSelection.collapsed(offset: prompt.length),
    );
    _focus.requestFocus();
  }

  void _send() {
    final message = _input.text.trim();
    if (message.isEmpty || ref.read(curoChatProvider).sending) return;
    _input.clear();
    ref.read(curoChatProvider.notifier).send(message);
    _focus.requestFocus();
  }

  void _toEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final chat = ref.watch(curoChatProvider);
    ref.listen(curoChatProvider, (prev, next) {
      if (prev?.messages.length != next.messages.length ||
          prev?.sending != next.sending) {
        _toEnd();
      }
    });

    final morph = widget.morph;
    // Everything above the composer arrives in the second part of the morph.
    Widget reveal(Widget child) => morph == null
        ? child
        : FadeTransition(
            opacity: Tween<double>(begin: 0, end: 1)
                .chain(CurveTween(curve: const Interval(0.35, 1.0)))
                .animate(morph),
            child: child,
          );
    final composer = _Composer(
      controller: _input,
      focusNode: _focus,
      hint: widget.hint,
      sending: chat.sending,
      onSend: _send,
    );

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onClose,
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          reveal(
            _Header(
              onNew: chat.messages.isEmpty
                  ? null
                  : () => ref.read(curoChatProvider.notifier).newConversation(),
              onClose: widget.onClose,
            ),
          ),
          reveal(const CruSeparator()),
          Expanded(
            child: reveal(
              chat.messages.isEmpty
                  ? _Empty(onPick: _fillPrompt)
                  : ListView.builder(
                      controller: _scroll,
                      padding: const EdgeInsets.all(CruSpace.s16),
                      itemCount: chat.messages.length + (chat.sending ? 1 : 0),
                      itemBuilder: (context, i) => i < chat.messages.length
                          ? _Bubble(message: chat.messages[i], chat: chat)
                          : chat.confirming != null
                          ? _ToolConfirmCard(text: chat.confirming!.text)
                          : _Thinking(working: chat.working),
                    ),
            ),
          ),
          reveal(const CruSeparator()),
          // Clear of the home indicator: the bar needs room below it. With the
          // keyboard up the keyboard is the edge, so no extra inset there.
          Builder(
            builder: (context) {
              final c = context.cru;
              final viewPadBottom = MediaQuery.viewPaddingOf(context).bottom;
              final insetBottom = MediaQuery.viewInsetsOf(context).bottom;
              final home = (viewPadBottom - insetBottom).clamp(
                0.0,
                double.infinity,
              );
              final bottom = CruSpace.s12 + CruSpace.s8 + home;
              final disclaimer = reveal(
                Padding(
                  padding: const EdgeInsets.only(top: CruSpace.s6),
                  child: Center(
                    child: Text(
                      'AI draft. Review and correct before you use it.',
                      style: CruType.caption.tint(c.label3),
                    ),
                  ),
                ),
              );
              if (morph == null) {
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    CruSpace.s12,
                    CruSpace.s12,
                    CruSpace.s12,
                    bottom,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [composer, disclaimer],
                  ),
                );
              }
              return Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedBuilder(
                    animation: morph,
                    builder: (context, child) => Padding(
                      padding: EdgeInsets.fromLTRB(
                        CruSpace.s12 * morph.value,
                        CruSpace.s12 * morph.value,
                        CruSpace.s12 * morph.value,
                        bottom * morph.value,
                      ),
                      child: child,
                    ),
                    child: composer,
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      CruSpace.s12,
                      0,
                      CruSpace.s12,
                      CruSpace.s8 + home,
                    ),
                    child: disclaimer,
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.onNew, required this.onClose});

  final VoidCallback? onNew;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s16,
        CruSpace.s12,
        CruSpace.s8,
        CruSpace.s12,
      ),
      child: Row(
        children: [
          Container(
            width: CruSize.iconTile,
            height: CruSize.iconTile,
            decoration: BoxDecoration(
              color: c.aiTint,
              borderRadius: BorderRadius.circular(CruRadius.iconTile),
            ),
            child: Center(child: CruIcon(CruIcons.sparkle, color: c.ai)),
          ),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text('Curo AI', style: CruType.headline.tint(c.label)),
                ),
                Text(
                  'Your CruDoc assistant',
                  style: CruType.caption.tint(c.label2),
                ),
              ],
            ),
          ),
          if (onNew != null)
            CruIconButton(
              icon: CruIcons.plus,
              semanticLabel: 'New conversation',
              tooltip: 'New conversation',
              onPressed: onNew!,
            ),
          CruIconButton(
            icon: CruIcons.close,
            semanticLabel: 'Close Curo',
            tooltip: 'Close',
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

/// The empty chat: what Curo can do, then the clinic's top suggestions as
/// ready-made prompts.
class _Empty extends ConsumerWidget {
  const _Empty({required this.onPick});

  final ValueChanged<String> onPick;

  /// The few most important, as on Home (early guesses left out).
  static const _shown = 3;

  /// What Curo is asked when a suggestion is picked.
  static String promptFor(Advice a) =>
      'Help me with this: ${a.title}. ${a.reason}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final top = [
      for (final a in ref.watch(adviceProvider))
        if (a.confidenceLevel != ConfidenceLevel.earlyGuess) a,
    ].take(_shown).toList();
    return ListView(
      padding: const EdgeInsets.all(CruSpace.s20),
      children: [
        Text(
          'Ask about appointments, patients, their records and prescriptions, '
          'lab values, or how to do something in CruDoc.',
          style: CruType.text.tint(c.label2),
        ),
        if (top.isNotEmpty) ...[
          const SizedBox(height: CruSpace.s20),
          Text('Suggestions', style: CruType.caption.w600.tint(c.label3)),
          const SizedBox(height: CruSpace.s8),
          for (final a in top) ...[
            _SuggestionPrompt(advice: a, onTap: () => onPick(promptFor(a))),
            const SizedBox(height: CruSpace.s8),
          ],
        ],
      ],
    );
  }
}

/// One suggestion: its title and reason; a tap puts it in the box.
class _SuggestionPrompt extends StatelessWidget {
  const _SuggestionPrompt({required this.advice, required this.onTap});

  final Advice advice;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Material(
      color: c.aiTint,
      shape: cruShape(CruRadius.control),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: CruSpace.s12,
            vertical: CruSpace.s10,
          ),
          child: Row(
            children: [
              CruIcon(CruIcons.sparkle, size: 16, color: c.ai),
              const SizedBox(width: CruSpace.s10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      advice.title,
                      style: CruType.subhead.w600.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text(
                      advice.reason,
                      style: CruType.caption.tint(c.label2),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.s8),
              CruIcon(CruIcons.chevronRight, size: 14, color: c.label3),
            ],
          ),
        ),
      ),
    );
  }
}

class _Bubble extends ConsumerWidget {
  const _Bubble({required this.message, required this.chat});

  final CuroMessage message;
  final CuroChatState chat;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final mine = message.author == CuroAuthor.person;
    final bubble = Container(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.symmetric(
        horizontal: CruSpace.s12,
        vertical: CruSpace.s10,
      ),
      decoration: BoxDecoration(
        color: mine || message.failed ? c.inset : c.aiTint,
        borderRadius: BorderRadius.circular(CruRadius.control),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (message.failed) ...[
            CruIcon(CruIcons.warning, size: 16, color: c.label2),
            const SizedBox(width: CruSpace.s8),
          ],
          Flexible(
            child: SelectableText(
              message.text,
              style: CruType.body.tabular.tint(
                message.failed ? c.label2 : c.label,
              ),
            ),
          ),
        ],
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s12),
      child: Column(
        crossAxisAlignment: mine
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          Semantics(label: mine ? 'You said' : 'Curo said', child: bubble),
          for (final a in message.actions)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s8),
              child: _ActionCard(action: a, state: chat.stateOf(a)),
            ),
          if (message.undo != null)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s8),
              child: chat.undone.contains(message.id)
                  ? Text('Undone', style: CruType.subhead.tint(c.label3))
                  : CruButton(
                      label: 'Undo',
                      kind: CruButtonKind.inset,
                      onPressed: () =>
                          ref.read(curoChatProvider.notifier).undo(message),
                    ),
            ),
        ],
      ),
    );
  }
}

/// A change Curo prepared: it happens only on Confirm.
class _ActionCard extends ConsumerWidget {
  const _ActionCard({required this.action, required this.state});

  final CuroAction action;
  final CuroActionState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final controller = ref.read(curoChatProvider.notifier);
    return Container(
      constraints: const BoxConstraints(maxWidth: 520),
      padding: const EdgeInsets.all(CruSpace.s12),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(CruRadius.control),
        border: Border.all(color: c.separator),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            action.kind == 'cancel' ? 'CANCELLATION' : 'BOOKING',
            style: CruType.groupLabel.tint(c.label3),
          ),
          const SizedBox(height: CruSpace.s4),
          Text(action.summary, style: CruType.body.tabular.tint(c.label)),
          const SizedBox(height: CruSpace.s12),
          switch (state) {
            CuroActionState.pending || CuroActionState.working => Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: 'Dismiss',
                    kind: CruButtonKind.inset,
                    expand: true,
                    onPressed: state == CuroActionState.working
                        ? null
                        : () => controller.dismiss(action),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: CruButton(
                    label: state == CuroActionState.working
                        ? 'Working…'
                        : 'Confirm',
                    icon: CruIcons.check,
                    expand: true,
                    onPressed: state == CuroActionState.working
                        ? null
                        : () => controller.confirm(action),
                  ),
                ),
              ],
            ),
            CuroActionState.done => Row(
              children: [
                CruIcon(CruIcons.check, size: 16, color: c.greenText),
                const SizedBox(width: CruSpace.s8),
                Text('Done', style: CruType.subhead.tint(c.greenText)),
              ],
            ),
            CuroActionState.dismissed => Text(
              'Dismissed',
              style: CruType.subhead.tint(c.label3),
            ),
          },
        ],
      ),
    );
  }
}

/// An app action Curo asked for that needs the person's tap first (money,
/// messages, deleting, prescriptions). Nothing runs without Confirm.
class _ToolConfirmCard extends ConsumerWidget {
  const _ToolConfirmCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final controller = ref.read(curoChatProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(bottom: CruSpace.s12),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 520),
        padding: const EdgeInsets.all(CruSpace.s12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(CruRadius.control),
          border: Border.all(color: c.separator),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('NEEDS YOUR OK', style: CruType.groupLabel.tint(c.label3)),
            const SizedBox(height: CruSpace.s4),
            Text(text, style: CruType.body.tabular.tint(c.label)),
            const SizedBox(height: CruSpace.s12),
            Row(
              children: [
                Expanded(
                  child: CruButton(
                    label: 'Dismiss',
                    kind: CruButtonKind.inset,
                    expand: true,
                    onPressed: () => controller.answerConfirm(false),
                  ),
                ),
                const SizedBox(width: CruSpace.s8),
                Expanded(
                  child: CruButton(
                    label: 'Confirm',
                    icon: CruIcons.check,
                    expand: true,
                    onPressed: () => controller.answerConfirm(true),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking({this.working});

  /// The app tool running for Curo, if any.
  final String? working;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(
          horizontal: CruSpace.s12,
          vertical: CruSpace.s10,
        ),
        decoration: BoxDecoration(
          color: c.aiTint,
          borderRadius: BorderRadius.circular(CruRadius.control),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: c.ai),
            ),
            const SizedBox(width: CruSpace.s8),
            Text(
              working == null ? 'Curo is thinking…' : 'Working… $working',
              style: CruType.subhead.tint(c.label2),
            ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  const _Composer({
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // The same pill as the chat bar on Home: text from 16 px, the 40 px
    // violet send circle 8 px from the right.
    return CuroPill(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            // Enter sends; Shift+Enter starts a new line.
            child: CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.enter): onSend,
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
                child: TextField(
                  controller: controller,
                  focusNode: focusNode,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 4,
                  inputFormatters: [LengthLimitingTextInputFormatter(2000)],
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => onSend(),
                  style: CruType.body.tint(c.label),
                  cursorColor: c.ai,
                  decoration: InputDecoration.collapsed(
                    hintText: hint,
                    hintStyle: CruType.body
                        .tint(c.label3)
                        .copyWith(overflow: TextOverflow.ellipsis),
                  ).copyWith(hintMaxLines: 1),
                ),
              ),
            ),
          ),
          const SizedBox(width: CruSpace.s8),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
            child: CruPressable(
              onTap: sending ? null : onSend,
              semanticLabel: 'Send',
              tooltip: 'Send',
              builder: (context, hovered) => Opacity(
                opacity: sending ? 0.4 : 1,
                child: Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.ai,
                    shape: BoxShape.circle,
                  ),
                  child: CruIcon(
                    CruIcons.send,
                    size: 18,
                    color: c.primaryButtonText,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
