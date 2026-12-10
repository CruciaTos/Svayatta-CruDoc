import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/curo/data/curo_client.dart';
import 'package:doctor_management_app/features/curo/presentation/curo_controller.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What to ask when the conversation is empty.
const curoSuggestions = [
  "Who's booked today?",
  'Free slots tomorrow',
  'How do I add a team member?',
  'Explain an HbA1c of 7.2%',
];

/// The Curo conversation: the floating panel's content on a computer, the
/// sheet on a phone. Curo's words are violet (AI content); a booking or
/// cancellation it prepares waits for the person's Confirm.
class CuroChatPanel extends ConsumerStatefulWidget {
  const CuroChatPanel({super.key, required this.onClose});

  final VoidCallback onClose;

  @override
  ConsumerState<CuroChatPanel> createState() => _CuroChatPanelState();
}

class _CuroChatPanelState extends ConsumerState<CuroChatPanel> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _focus = FocusNode();

  @override
  void dispose() {
    _input.dispose();
    _scroll.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _send([String? text]) {
    final message = (text ?? _input.text).trim();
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

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): widget.onClose},
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Header(
            onNew: chat.messages.isEmpty
                ? null
                : () => ref.read(curoChatProvider.notifier).newConversation(),
            onClose: widget.onClose,
          ),
          const CruSeparator(),
          Expanded(
            child: chat.messages.isEmpty
                ? _Empty(onPick: _send)
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(CruSpace.s16),
                    itemCount: chat.messages.length + (chat.sending ? 1 : 0),
                    itemBuilder: (context, i) => i == chat.messages.length
                        ? const _Thinking()
                        : _Bubble(message: chat.messages[i], chat: chat),
                  ),
          ),
          const CruSeparator(),
          Padding(
            padding: const EdgeInsets.all(CruSpace.s12),
            child: _Composer(
              controller: _input,
              focusNode: _focus,
              sending: chat.sending,
              onSend: _send,
            ),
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

class _Empty extends StatelessWidget {
  const _Empty({required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return ListView(
      padding: const EdgeInsets.all(CruSpace.s20),
      children: [
        Text(
          'Ask about appointments, patients, their records and prescriptions, '
          'lab values, or how to do something in CruDoc.',
          style: CruType.text.tint(c.label2),
        ),
        const SizedBox(height: CruSpace.s16),
        Wrap(
          spacing: CruSpace.s8,
          runSpacing: CruSpace.s8,
          children: [
            for (final s in curoSuggestions)
              CruPressable(
                onTap: () => onPick(s),
                semanticLabel: s,
                builder: (context, hovered) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CruSpace.s12,
                    vertical: CruSpace.s8,
                  ),
                  decoration: BoxDecoration(
                    color: hovered ? c.hoverFill : c.inset,
                    borderRadius: BorderRadius.circular(CruRadius.full),
                  ),
                  child: Text(s, style: CruType.subhead.tint(c.label)),
                ),
              ),
          ],
        ),
      ],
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
          Semantics(
            label: mine ? 'You said' : 'Curo said',
            child: bubble,
          ),
          for (final a in message.actions)
            Padding(
              padding: const EdgeInsets.only(top: CruSpace.s8),
              child: _ActionCard(action: a, state: chat.stateOf(a)),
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

class _Thinking extends StatelessWidget {
  const _Thinking();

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
            Text('Curo is thinking…', style: CruType.subhead.tint(c.label2)),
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
    required this.sending,
    required this.onSend,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final bool sending;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          // Enter sends; Shift+Enter starts a new line.
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.enter): onSend},
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              minLines: 1,
              maxLines: 4,
              maxLength: 2000,
              textCapitalization: TextCapitalization.sentences,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => onSend(),
              style: CruType.body.tint(c.label),
              decoration: InputDecoration(
                hintText: 'Ask Curo…',
                hintStyle: CruType.body.tint(c.label3),
                counterText: '',
                filled: true,
                fillColor: c.inset,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: CruSpace.s12,
                  vertical: CruSpace.s12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(CruRadius.control),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: CruSpace.s8),
        CruIconButton(
          icon: CruIcons.send,
          semanticLabel: 'Send',
          tooltip: 'Send',
          onPressed: sending ? null : onSend,
        ),
      ],
    );
  }
}
