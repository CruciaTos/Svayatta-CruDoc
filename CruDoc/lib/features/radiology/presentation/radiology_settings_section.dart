import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/devices/presentation/devices_dialog.dart';
import 'package:doctor_management_app/features/mobile/mobile_more.dart';
import 'package:doctor_management_app/features/radiology/data/pacs_connection.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_prefs.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/pacs_dialogs.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_dialogs.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/settings/presentation/desktop_settings_screen.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings → Radiology (radiologists only): the report signature,
/// fees, PACS, the scanner receiver, AI switches,
/// storage and the audit log.
class RadSettingsSection extends ConsumerWidget {
  const RadSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(radSettingsProvider).value;
    final fees = ref.watch(radFeesProvider).value ?? const <RadFee>[];
    final servers =
        ref.watch(radPacsServersProvider).value ?? const <RadPacsServer>[];
    final receiver = ref.watch(radReceiverProvider);
    if (settings == null) return const SizedBox(height: 200);

    const gap = SizedBox(height: CruSpace.cardGap);
    final viewer = RadViewerPrefs.from(settings.viewer);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SignatureCard(settings: settings),
        gap,
        SettingsGroup(
          title: 'Work',
          children: [
            SettingsRow(
              icon: CruIcons.rupee,
              title: 'Reading fees',
              detail: fees.isEmpty
                  ? 'None set'
                  : '${fees.length} study types · from ${RadFormat.rupees(fees.map((f) => f.amount).reduce((a, b) => a < b ? a : b))}',
              chevron: true,
              onTap: () => showRadFeesDialog(context),
            ),
            SettingsRow(
              icon: const CruIconData.glyph(PhosphorIconsRegular.hardDrives),
              title: 'PACS',
              detail: servers.isEmpty
                  ? 'None added'
                  : servers.map((s) => s.name).join(', '),
              chevron: true,
              onTap: () => showRadPacsServersDialog(context),
            ),
            if (devicesSupported)
              SettingsRow(
                icon: const CruIconData.glyph(PhosphorIconsRegular.plugs),
                title: 'Scanners and sensors',
                detail: devicesDetail(
                  ref.watch(
                    deviceFoldersProvider.select((s) => s.folders.length),
                  ),
                ),
                chevron: true,
                onTap: () => showDevicesDialog(context),
              ),
            SettingsRow(
              icon: const CruIconData.glyph(PhosphorIconsRegular.scan),
              title: 'Receive from scanners',
              detail: !settings.dicomReceiverOn
                  ? 'Off'
                  : receiver.error != null
                  ? 'Not listening'
                  : receiver.listening
                  ? 'Listening'
                  : 'Starting',
              chevron: true,
              onTap: () => showRadDicomReceiverDialog(context),
            ),
            SettingsRow(
              icon: CruIcons.sparkle,
              tone: TileTone.ai,
              title: 'AI assistance',
              chevron: true,
              onTap: () {
                ref.read(settingsSectionProvider.notifier).state =
                    SettingsSection.aiAssistance;
                if (cruIsPhone(context)) {
                  openMobileSettings(
                    context,
                    ref,
                    SettingsSection.aiAssistance,
                  );
                }
              },
            ),
          ],
        ),
        gap,
        SettingsGroup(
          title: 'Viewer',
          children: [
            SettingsRow(
              title: 'Always open scans at full quality',
              detail:
                  'Off: scans open as a quick preview and sharpen when you '
                  'zoom or measure.',
              on: viewer.fullQuality,
              onTap: () => ref.read(radiologyProvider).saveViewerPrefs({
                RadViewerPrefs.fullQualityKey: !viewer.fullQuality,
              }),
            ),
            SettingsRow(
              title: 'Cursor offset on touch screens',
              detail:
                  'Offset the cursor 48 px above your finger so drawing and '
                  'measuring are not blocked.',
              on: viewer.cursorOffset,
              onTap: () => ref.read(radiologyProvider).saveViewerPrefs({
                RadViewerPrefs.cursorOffsetKey: !viewer.cursorOffset,
              }),
            ),
          ],
        ),
        gap,
        const _StorageCard(),
      ],
    );
  }
}

// ============================================================ signature

class _SignatureCard extends ConsumerStatefulWidget {
  const _SignatureCard({required this.settings});

  final RadSettings settings;

  @override
  ConsumerState<_SignatureCard> createState() => _SignatureCardState();
}

class _SignatureCardState extends ConsumerState<_SignatureCard> {
  late final _name = TextEditingController(text: widget.settings.signatureName);
  late final _qual = TextEditingController(text: widget.settings.qualification);
  late final _reg = TextEditingController(text: widget.settings.regNo);
  bool _dirty = false;
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _qual.dispose();
    _reg.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final s = await ref.read(radSettingsProvider.future);
    await ref
        .read(radiologyProvider)
        .saveSettings(
          s.copyWith(
            signatureName: _name.text.trim(),
            qualification: _qual.text.trim(),
            regNo: _reg.text.trim(),
          ),
        );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _dirty = false;
    });
    radToast(context, 'Signature saved');
  }

  @override
  Widget build(BuildContext context) {
    void edited(String _) {
      if (!_dirty) setState(() => _dirty = true);
    }

    return SettingsCard(
      icon: const CruIconData.glyph(PhosphorIconsRegular.signature),
      tone: TileTone.opinion,
      title: 'Report signature',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CruFieldRow(
            children: [
              CruTextField(
                label: 'Name',
                controller: _name,
                hint: 'Dr. Meera Kulkarni',
                textCapitalization: TextCapitalization.words,
                onChanged: edited,
              ),
              CruTextField(
                label: 'Registration no.',
                controller: _reg,
                onChanged: edited,
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s12),
          CruTextField(
            label: 'Qualification',
            controller: _qual,
            hint: 'MDS (Oral Medicine & Radiology)',
            onChanged: edited,
          ),
          if (_dirty) ...[
            const SizedBox(height: CruSpace.s16),
            Align(
              alignment: Alignment.centerRight,
              child: CruButton(
                label: _saving ? 'Saving…' : 'Save',
                onPressed: _saving ? null : _save,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

// ============================================================ storage

class _StorageCard extends ConsumerStatefulWidget {
  const _StorageCard();

  @override
  ConsumerState<_StorageCard> createState() => _StorageCardState();
}

class _StorageCardState extends ConsumerState<_StorageCard> {
  int? _bytes;

  @override
  void initState() {
    super.initState();
    ref.read(radiologyProvider).storageBytes().then((b) {
      if (mounted) setState(() => _bytes = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final studies = ref.watch(radStudiesProvider).value ?? const <RadStudy>[];
    return SettingsGroup(
      title: 'Storage and records',
      children: [
        SettingsRow(
          icon: const CruIconData.glyph(PhosphorIconsRegular.folder),
          title: 'Scans on this device',
          detail: _bytes == null
              ? 'Adding up…'
              : '${RadFormat.bytes(_bytes!)} · ${studies.length} studies',
          chevron: true,
          onTap: () async {
            final studyDir = await ref.read(radiologyProvider).studyDir('_');
            await launchUrl(Uri.directory(studyDir.parent.path));
          },
        ),
        SettingsRow(
          icon: CruIcons.warning,
          title: 'Radiation dose log',
          chevron: true,
          onTap: () => showRadDoseLogDialog(context),
        ),
        SettingsRow(
          icon: CruIcons.clock,
          title: 'Audit log',
          chevron: true,
          onTap: () => showRadAuditDialog(context),
        ),
      ],
    );
  }
}
