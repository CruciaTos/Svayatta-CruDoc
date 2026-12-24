import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/services/auth_providers.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/subscription/presentation/payment_checkout_sheet.dart';
import 'package:doctor_management_app/features/subscription/data/plan_payment.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/settings/data/call_forwarding_platform.dart';
import 'package:doctor_management_app/features/settings/domain/call_forwarding.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → Call forwarding: sends the doctor's own number to the clinic's
/// AI receptionist in one tap.
///
/// Android opens the dialler with the code filled in, so the doctor only
/// presses call. iOS will not open dialler links containing * or #, so the
/// iPhone gets the code with a copy button. Jio blocks the code for
/// forwarding every call, so Jio gets the phone-settings steps for that one.
class CallForwardingSection extends ConsumerStatefulWidget {
  const CallForwardingSection({super.key, this.platform});

  /// For tests; this device otherwise.
  final ForwardPlatform? platform;

  @override
  ConsumerState<CallForwardingSection> createState() =>
      _CallForwardingSectionState();
}

class _CallForwardingSectionState extends ConsumerState<CallForwardingSection> {
  ForwardMode _mode = ForwardMode.all;

  /// The doctor's own pick; until then, what the SIM says.
  PhoneNetwork? _network;

  ForwardPlatform get _platform => widget.platform ?? currentForwardPlatform;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final line = ref.watch(clinicVoiceLineProvider);
    return line.when(
      loading: () => SettingsCard(
        icon: CruIcons.phone,
        tone: TileTone.treat,
        title: 'AI receptionist',
        child: Text('Loading…', style: CruType.text.tint(c.label2)),
      ),
      error: (_, _) => SettingsCard(
        icon: CruIcons.phone,
        tone: TileTone.treat,
        title: 'AI receptionist',
        child: Text(
          "Couldn't load your AI number. Check the connection.",
          style: CruType.text.tint(c.label2),
        ),
      ),
      // Each clinic gets its own AI number: bought here, set up by CruDoc.
      data: (line) => line == null ? const _GetNumber() : _body(line),
    );
  }

  Widget _body(VoiceLine line) {
    final sim = ref.watch(callingSimProvider).value;
    final network = _network ?? sim?.network ?? PhoneNetwork.other;
    final method = forwardMethod(
      platform: _platform,
      network: network,
      mode: _mode,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LineCard(line: line),
        if (line.waitingForTestCall) ...[
          const SizedBox(height: CruSpace.cardGap),
          _TestCallCard(line: line, platform: _platform),
        ],
        const SizedBox(height: CruSpace.cardGap),
        SettingsCard(
          icon: const CruIconData.glyph(PhosphorIconsRegular.phoneOutgoing),
          tone: TileTone.treat,
          title: 'Turn on forwarding',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Choice<ForwardMode>(
                label: 'Forward',
                values: ForwardMode.values,
                labelOf: (m) => m.label,
                selected: _mode,
                onChanged: (m) => setState(() => _mode = m),
              ),
              const SizedBox(height: CruSpace.s20),
              _Choice<PhoneNetwork>(
                label: 'Your network',
                values: PhoneNetwork.values,
                labelOf: (n) => n.label,
                selected: network,
                onChanged: (n) => setState(() => _network = n),
              ),
              const SizedBox(height: CruSpace.s20),
              const CruSeparator(),
              const SizedBox(height: CruSpace.s20),
              _TurnOn(
                method: method,
                mode: _mode,
                line: line,
                platform: _platform,
                primary: !line.waitingForTestCall,
              ),
            ],
          ),
        ),
        const SizedBox(height: CruSpace.cardGap),
        SettingsCard(
          icon: const CruIconData.glyph(PhosphorIconsRegular.phoneSlash),
          tone: TileTone.tests,
          title: 'Turn off forwarding',
          child: _TurnOff(method: method, mode: _mode, platform: _platform),
        ),
      ],
    );
  }
}

// =============================================================================
// THE LINE
// =============================================================================

class _LineCard extends StatelessWidget {
  const _LineCard({required this.line});

  final VoiceLine line;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final (text, bg, fg) = line.paused
        ? ('Paused', c.inset, c.label2)
        : line.waitingForTestCall
        ? ('Waiting for test call', c.amberTint, c.amberText)
        : ('Active', c.greenTint, c.greenText);
    return SettingsCard(
      icon: CruIcons.phone,
      tone: TileTone.treat,
      title: 'AI receptionist',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      formatIndianNumber(line.aiNumber),
                      style: CruType.callout.tabular.tint(c.label),
                    ),
                    const SizedBox(height: CruSpace.s2),
                    Text('AI number', style: CruType.caption.tint(c.label2)),
                  ],
                ),
              ),
              const SizedBox(width: CruSpace.s12),
              _CopyButton(
                text: dialableIndianNumber(line.aiNumber),
                done: 'AI number copied',
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          CruPill(text: text, background: bg, foreground: fg),
          if (line.paused) ...[
            const SizedBox(height: CruSpace.s8),
            Text(
              'The AI is paused, so forwarded callers hear that it is not '
              'available. Keep forwarding off until it is back on.',
              style: CruType.caption.tint(c.label2),
            ),
          ],
        ],
      ),
    );
  }
}

/// A new line starts as "pending test": the doctor calls the AI once from
/// their own number, the AI confirms, and the line turns active.
class _TestCallCard extends StatelessWidget {
  const _TestCallCard({required this.line, required this.platform});

  final VoiceLine line;
  final ForwardPlatform platform;

  @override
  Widget build(BuildContext context) {
    return SettingsCard(
      icon: CruIcons.phone,
      tone: TileTone.safety,
      title: 'First, a test call',
      child: platform == ForwardPlatform.other
          ? const SizedBox.shrink()
          : Align(
              alignment: Alignment.centerLeft,
              child: CruButton(
                label: 'Call AI number',
                icon: CruIcons.phone,
                onPressed: () async {
                  final ok = await CallForwardingPlatform.dial(
                    dialableIndianNumber(line.aiNumber),
                  );
                  if (!ok && context.mounted) {
                    _toast(context, "Couldn't open the dialler.");
                  }
                },
              ),
            ),
    );
  }
}

// =============================================================================
// TURN ON / OFF
// =============================================================================

class _TurnOn extends StatelessWidget {
  const _TurnOn({
    required this.method,
    required this.mode,
    required this.line,
    required this.platform,
    required this.primary,
  });

  final ForwardMethod method;
  final ForwardMode mode;
  final VoiceLine line;
  final ForwardPlatform platform;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final code = forwardOnCode(mode, line.aiNumber)!;
    final number = formatIndianNumber(line.aiNumber);
    switch (method) {
      case ForwardMethod.dial:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CruButton(
              label: 'Turn on: ${mode.label.toLowerCase()}',
              icon: CruIcons.phone,
              large: true,
              kind: primary ? CruButtonKind.primary : CruButtonKind.inset,
              onPressed: () => _dial(context, code),
            ),
          ],
        );
      case ForwardMethod.copyCode:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _CodeBox(code: code),
            const SizedBox(height: CruSpace.s16),
            _Steps([
              'Tap Copy.',
              platform == ForwardPlatform.ios
                  ? 'Open the Phone app and go to Keypad.'
                  : 'On your phone, open the Phone app keypad.',
              'Paste the code (or type it) and press call.',
            ]),
          ],
        );
      case ForwardMethod.phoneSettings:
        final ios = platform == ForwardPlatform.ios;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Jio blocks the code for forwarding every call, so set it in '
              "your phone's settings instead.",
              style: CruType.text.tint(c.label2),
            ),
            const SizedBox(height: CruSpace.s16),
            _Steps(
              ios
                  ? [
                      'Open Settings, then Apps, then Phone (on older '
                          'iPhones, Settings, then Phone).',
                      'Tap Call Forwarding and switch it on.',
                      'Tap Forward To and enter $number.',
                    ]
                  : [
                      platform == ForwardPlatform.android
                          ? 'Tap Open call settings below.'
                          : 'Open the Phone app, tap ⋮, then Settings.',
                      'Open Call forwarding (on some phones it is under '
                          'Supplementary services or More settings).',
                      'Pick your Jio SIM, then Voice calls.',
                      'Tap Always forward, enter $number and tap '
                          'Turn on (or Enable).',
                    ],
            ),
            const SizedBox(height: CruSpace.s16),
            Wrap(
              spacing: CruSpace.s12,
              runSpacing: CruSpace.s12,
              children: [
                if (platform == ForwardPlatform.android)
                  CruButton(
                    label: 'Open call settings',
                    kind: primary ? CruButtonKind.primary : CruButtonKind.inset,
                    onPressed: () => _openCallSettings(context),
                  ),
                _CopyButton(
                  text: dialableIndianNumber(line.aiNumber),
                  label: 'Copy AI number',
                  done: 'AI number copied',
                ),
              ],
            ),
          ],
        );
    }
  }
}

class _TurnOff extends StatelessWidget {
  const _TurnOff({
    required this.method,
    required this.mode,
    required this.platform,
  });

  final ForwardMethod method;
  final ForwardMode mode;
  final ForwardPlatform platform;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final code = forwardOffCode(mode);
    switch (method) {
      case ForwardMethod.dial:
        return Align(
          alignment: Alignment.centerLeft,
          child: CruButton(
            label: 'Turn off',
            kind: CruButtonKind.inset,
            onPressed: () => _dial(context, code),
          ),
        );
      case ForwardMethod.copyCode:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _CodeBox(code: code),
            const SizedBox(height: CruSpace.s12),
            Text(
              'Copy, paste in the Phone keypad and press call.',
              style: CruType.caption.tint(c.label2),
            ),
          ],
        );
      case ForwardMethod.phoneSettings:
        final ios = platform == ForwardPlatform.ios;
        final how = ios
            ? 'Open Settings, then Phone, then Call Forwarding, and switch '
                  'it off.'
            : 'Go back to Call forwarding, tap Always forward and tap Turn off '
                  '(or Disable).';
        return platform == ForwardPlatform.android
            ? _OffRow(
                detail: how,
                action: CruButton(
                  label: 'Open call settings',
                  kind: CruButtonKind.inset,
                  onPressed: () => _openCallSettings(context),
                ),
              )
            : Text(how, style: CruType.text.tint(c.label2));
    }
  }
}

class _OffRow extends StatelessWidget {
  const _OffRow({required this.detail, required this.action});

  final String detail;
  final Widget action;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(detail, style: CruType.text.tint(c.label2)),
        const SizedBox(height: CruSpace.s12),
        action,
      ],
    );
  }
}

Future<void> _dial(BuildContext context, String code) async {
  final ok = await CallForwardingPlatform.dial(code);
  if (!ok && context.mounted) {
    await Clipboard.setData(ClipboardData(text: code));
    if (context.mounted) {
      _toast(
        context,
        "Couldn't open the dialler. The code is copied: paste it in the "
        'Phone keypad and press call.',
      );
    }
  }
}

Future<void> _openCallSettings(BuildContext context) async {
  final ok = await CallForwardingPlatform.openCallSettings();
  if (!ok && context.mounted) {
    _toast(context, 'Open the Phone app, tap ⋮, then Settings.');
  }
}

// =============================================================================
// PIECES
// =============================================================================

/// A labelled segmented choice .
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.values,
    required this.labelOf,
    required this.selected,
    required this.onChanged,
  });

  final String label;
  final List<T> values;
  final String Function(T) labelOf;
  final T selected;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: CruType.caption.w600.tint(c.label2)),
        const SizedBox(height: CruSpace.s8),
        CruSegmentedControl<T>(
          semanticLabel: label,
          segments: [for (final v in values) CruSegment(v, labelOf(v))],
          selected: selected,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

/// The code, large enough to read back, with Copy beside it.
class _CodeBox extends StatelessWidget {
  const _CodeBox({required this.code});

  final String code;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s16,
        CruSpace.s12,
        CruSpace.s12,
        CruSpace.s12,
      ),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.control),
      ),
      child: Row(
        children: [
          Expanded(
            child: SelectableText(
              code,
              style: CruType.headline.tabular.tint(c.label),
            ),
          ),
          const SizedBox(width: CruSpace.s12),
          _CopyButton(text: code, done: 'Code copied'),
        ],
      ),
    );
  }
}

class _CopyButton extends StatelessWidget {
  const _CopyButton({required this.text, required this.done, this.label});

  final String text;
  final String done;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return CruCapsuleButton(
      label: label ?? 'Copy',
      kind: CruCapsuleKind.inset,
      height: CruSize.control,
      onPressed: () {
        Clipboard.setData(ClipboardData(text: text));
        _toast(context, done);
      },
    );
  }
}

class _Steps extends StatelessWidget {
  const _Steps(this.steps);

  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < steps.length; i++)
          Padding(
            padding: EdgeInsets.only(top: i == 0 ? 0 : CruSpace.s8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: CruSpace.s20,
                  child: Text(
                    '${i + 1}.',
                    style: CruType.text.tabular.tint(c.label3),
                  ),
                ),
                Expanded(
                  child: Text(steps[i], style: CruType.text.tint(c.label)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// No AI number yet: buy one (a one-time fee), or follow the one on its way.
/// Once paid, CruDoc puts a number on the AI by itself and this section
/// turns into the forwarding steps as soon as the line exists.
class _GetNumber extends ConsumerStatefulWidget {
  const _GetNumber();

  @override
  ConsumerState<_GetNumber> createState() => _GetNumberState();
}

class _GetNumberState extends ConsumerState<_GetNumber> {
  final _published = TextEditingController();
  final _transfer = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _published.dispose();
    _transfer.dispose();
    super.dispose();
  }

  Future<void> _buy() async {
    final published = indianNumberDigits(_published.text);
    final transferText = _transfer.text.trim();
    final transfer = transferText.isEmpty
        ? null
        : indianNumberDigits(transferText);
    setState(() {
      _error = published == null
          ? "Enter your clinic's 10-digit phone number."
          : transferText.isNotEmpty && transfer == null
          ? "The reception number isn't a 10-digit phone number."
          : transfer != null && transfer == published
          ? 'Use a different number for reception: calls to your clinic '
                'number will go to the AI.'
          : null;
    });
    if (_error != null) return;
    final uid = ref.read(authStateProvider).value?.uid;
    final clinicId = ref.read(clinicAccessProvider).value?.clinicId;
    setState(() => _busy = true);
    try {
      await PaymentCheckoutSheet.show(
        context,
        selectedModules: const [],
        totalAmount: 60,
        voiceNumber: VoiceNumberOrder(
          publishedNumber: published!,
          transferNumber: transfer,
          clinicId: clinicId != null && clinicId != uid ? clinicId : null,
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final request = ref.watch(clinicVoiceRequestProvider).value;
    if (request != null &&
        (request.settingUp || request.status == 'provisioned')) {
      return SettingsCard(
        icon: CruIcons.phone,
        tone: TileTone.treat,
        title: 'Setting up your AI number',
        child: Row(
          children: [
            const SizedBox.square(
              dimension: CruSpace.s20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: Text(
                'Payment received. CruDoc is putting your number on the AI; '
                'this takes about a minute and updates here by itself.',
                style: CruType.text.tint(c.label2),
              ),
            ),
          ],
        ),
      );
    }
    if (request != null && request.waitingForNumber) {
      return SettingsCard(
        icon: CruIcons.phone,
        tone: TileTone.treat,
        title: 'Your number is on its way',
        child: Text(
          'Payment received. CruDoc is getting a new number for your clinic; '
          "it's usually ready within a working day and shows here with the "
          'steps to forward your calls.',
          style: CruType.text.tint(c.label2),
        ),
      );
    }
    if (request != null && request.failed) {
      return SettingsCard(
        icon: CruIcons.phone,
        tone: TileTone.treat,
        title: 'Your number needs a hand',
        child: Text(
          "Payment received, but setting up your number didn't finish. "
          "CruDoc has been told and will finish it; you won't be charged "
          'again. Reference: ${request.id}',
          style: CruType.text.tint(c.label2),
        ),
      );
    }

    if (!storePurchasesAllowed) {
      return SettingsCard(
        icon: CruIcons.phone,
        tone: TileTone.treat,
        title: 'No AI number yet',
        child: Text(
          'Get your clinic its AI receptionist number from CruDoc on Android, '
          'Windows or the web. It shows here once it is set up.',
          style: CruType.text.tint(c.label2),
        ),
      );
    }

    return SettingsCard(
      icon: CruIcons.phone,
      tone: TileTone.treat,
      title: 'Get your AI receptionist number',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Your clinic gets its own number that the AI answers. You keep '
            'your clinic number: calls to it forward to the AI. One-time '
            'fee, paid by UPI; it is ready about a minute after you pay.',
            style: CruType.text.tint(c.label2),
          ),
          const SizedBox(height: CruSpace.s20),
          CruTextField(
            label: 'Clinic phone number',
            controller: _published,
            hint: '98220 11111',
            help: 'The number patients call today. It will forward to the AI.',
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          CruTextField(
            label: 'Reception number',
            controller: _transfer,
            optional: true,
            hint: '98220 22222',
            help:
                'When a caller asks for a person, the AI transfers them '
                'here. Not your clinic number.',
            keyboardType: TextInputType.phone,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
            ],
          ),
          if (_error case final error?) ...[
            const SizedBox(height: CruSpace.s12),
            Text(error, style: CruType.caption.tint(c.redText)),
          ],
          const SizedBox(height: CruSpace.s20),
          Align(
            alignment: Alignment.centerLeft,
            child: CruButton(
              label: _busy ? 'Opening payment…' : 'Get my AI number',
              icon: CruIcons.phone,
              large: true,
              onPressed: _busy ? null : _buy,
            ),
          ),
        ],
      ),
    );
  }
}

void _toast(BuildContext context, String message) {
  final c = context.cru;
  ScaffoldMessenger.maybeOf(context)?.showIsland(
    SnackBar(
      content: Text(message, style: CruType.text.tint(c.surface)),
      backgroundColor: c.label,
      behavior: SnackBarBehavior.floating,
      shape: cruShape(CruRadius.control),
      margin: const EdgeInsets.all(CruSpace.s16),
      duration: const Duration(seconds: 3),
    ),
  );
}
