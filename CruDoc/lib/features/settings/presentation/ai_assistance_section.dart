import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/services/speech_style.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/doctor_feature_guard.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/ai_showcase/showcase_screen.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ai/ai_panels.dart';
import 'package:doctor_management_app/features/scan/presentation/powered_by_sarvam.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → AI assistance: clinical AI companion, ambient medical scribe,
/// autonomous voice calling receptionist, and imaging & radiology AI tools.
class AiAssistanceSection extends ConsumerWidget {
  const AiAssistanceSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final modules =
        ref.watch(doctorEnabledModulesStreamProvider).value ??
        DoctorFeatureGuard.offlineFallback;
    final isScribeEnabled = DoctorFeatureGuard.isEnabled(
      modules,
      'ai_assistant',
    );
    final isCallingEnabled = ref.watch(isAiCallingFeatureEnabledProvider);

    const gap = SizedBox(height: CruSpace.cardGap);
    Widget pill(bool on, String word) => CruPill(
      text: on ? word : 'Add-on',
      background: on ? c.greenTint : c.inset,
      foreground: on ? c.greenText : c.label2,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _SafetyBanner(),
        gap,

        // Cloud AI consent switch
        const _CloudAiSwitchCard(),
        gap,

        const _SpeechStyleCard(),
        gap,

        SettingsGroup(
          title: 'Medical scribe',
          children: [
            SettingsRow(
              icon: CruIcons.mic,
              tone: TileTone.ai,
              title: 'Ambient consultation scribe',
              trailing: pill(isScribeEnabled, 'Active'),
            ),
            SettingsRow(
              icon: CruIcons.pen,
              tone: TileTone.ai,
              title: 'Digital Rx pre-filling',
              trailing: pill(isScribeEnabled, 'Active'),
            ),
            SettingsRow(
              icon: CruIcons.sparkle,
              tone: TileTone.ai,
              title: 'Clinical differentials & red flags',
              trailing: pill(isScribeEnabled, 'Active'),
            ),
          ],
        ),
        gap,

        SettingsGroup(
          title: 'AI receptionist',
          children: [
            SettingsRow(
              icon: CruIcons.phone,
              title: 'Call forwarding',
              trailing: pill(isCallingEnabled, 'Connected'),
              chevron: true,
              onTap: () {
                ref.read(settingsSectionProvider.notifier).state =
                    SettingsSection.callForwarding;
                if (cruIsPhone(context)) {
                  openMobileSettings(
                    context,
                    ref,
                    SettingsSection.callForwarding,
                  );
                }
              },
            ),
          ],
        ),
        gap,

        // Shows nothing until its settings have loaded.
        if (ref.watch(radSettingsProvider).value != null) ...[
          SettingsCard(
            icon: const CruIconData.glyph(PhosphorIconsRegular.image),
            tone: TileTone.tests,
            title: 'Imaging AI',
            child: const RadAiSwitches(),
          ),
          gap,
          // Never in a build that ships without X-ray AI.
          if (!XrayAiServer.off) ...[
            SettingsGroup(
              children: [
                SettingsRow(
                  icon: CruIcons.sparkle,
                  tone: TileTone.ai,
                  title: 'See what is coming (sample)',
                  chevron: true,
                  onTap: () => Navigator.of(context).push(
                    CruPageRoute<void>(
                      builder: (_) => const AiShowcaseScreen(),
                    ),
                  ),
                ),
              ],
            ),
            gap,
          ],
        ],

        SettingsGroup(
          title: 'Privacy',
          children: [
            SettingsRow(
              icon: const CruIconData.glyph(PhosphorIconsRegular.lockSimple),
              title: 'Never used to train public models',
            ),
            SettingsRow(
              icon: const CruIconData.glyph(PhosphorIconsRegular.eyeSlash),
              title: 'Identifiers stripped on this device',
            ),
          ],
        ),
        gap,

        // Sarvam AI reads scanned photos and handwritten notes.
        const SettingsCard(
          icon: CruIconData.glyph(PhosphorIconsRegular.scan),
          tone: TileTone.ai,
          title: 'Reading photos and notes',
          description:
              'A photo you choose to read with Sarvam AI is sent to it, '
              'and you check what comes back before saving.',
          child: Align(
            alignment: Alignment.centerLeft,
            child: PoweredBySarvam(link: true),
          ),
        ),
      ],
    );
  }
}

/// Reminds the doctor that AI is assistive.
class _SafetyBanner extends StatelessWidget {
  const _SafetyBanner();

  @override
  Widget build(BuildContext context) => const SettingsCard(
    icon: CruIcons.sparkle,
    tone: TileTone.ai,
    title: 'You confirm every suggestion',
    description:
        'Every suggestion needs your confirmation. It is not a diagnosis.',
  );
}

class _CloudAiSwitchCard extends StatefulWidget {
  const _CloudAiSwitchCard();

  @override
  State<_CloudAiSwitchCard> createState() => _CloudAiSwitchCardState();
}

class _CloudAiSwitchCardState extends State<_CloudAiSwitchCard> {
  bool _granted = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final v = await AiConsent.read();
    if (mounted) {
      setState(() {
        _granted = v == true;
        _loaded = true;
      });
    }
  }

  Future<void> _toggle(bool value) async {
    await AiConsent.set(value);
    if (mounted) {
      setState(() => _granted = value);
    }
  }

  @override
  Widget build(BuildContext context) => SettingsGroup(
    children: [
      SettingsRow(
        icon: const CruIconData.glyph(PhosphorIconsRegular.cloud),
        tone: TileTone.ai,
        title: 'Use cloud AI',
        detail:
            "Sends data to Google's Gemini, Sarvam AI, and CruDoc's "
            'assistant server.',
        on: _granted,
        onTap: _loaded ? () => _toggle(!_granted) : null,
      ),
    ],
  );
}

/// How Sarvam writes down speech in Indian languages.
class _SpeechStyleCard extends StatefulWidget {
  const _SpeechStyleCard();

  @override
  State<_SpeechStyleCard> createState() => _SpeechStyleCardState();
}

class _SpeechStyleCardState extends State<_SpeechStyleCard> {
  SpeechStyle _style = SpeechStyle.translit;

  @override
  void initState() {
    super.initState();
    SpeechStyle.read().then((v) {
      if (mounted) setState(() => _style = v);
    });
  }

  void _choose(SpeechStyle v) {
    setState(() => _style = v);
    SpeechStyle.save(v);
  }

  @override
  Widget build(BuildContext context) => SettingsCard(
    icon: CruIcons.mic,
    tone: TileTone.ai,
    title: 'Speech in Indian languages',
    description: switch (_style) {
      SpeechStyle.translit =>
        'Written as spoken, in English letters: "do din se dard hai".',
      SpeechStyle.translate =>
        'Written in English: "There has been pain for two days".',
    },
    child: Align(
      alignment: Alignment.centerLeft,
      child: CruSegmentedControl<SpeechStyle>(
        semanticLabel: 'Speech in Indian languages',
        segments: [for (final v in SpeechStyle.values) CruSegment(v, v.label)],
        selected: _style,
        onChanged: _choose,
      ),
    ),
  );
}
