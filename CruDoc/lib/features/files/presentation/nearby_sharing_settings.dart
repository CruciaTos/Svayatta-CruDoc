import 'dart:io' show Platform;
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/files/lan/device_identity.dart';
import 'package:doctor_management_app/features/files/lan/device_registry_service.dart';
import 'package:doctor_management_app/features/files/lan/lan_device_model.dart';
import 'package:doctor_management_app/features/settings/presentation/settings_kit.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Settings UI for Nearby Sharing (Task K4).
class NearbySharingSettingsCard extends ConsumerStatefulWidget {
  const NearbySharingSettingsCard({super.key});

  @override
  ConsumerState<NearbySharingSettingsCard> createState() =>
      _NearbySharingSettingsCardState();
}

class _NearbySharingSettingsCardState
    extends ConsumerState<NearbySharingSettingsCard> {
  bool _nearbyEnabled = true;
  String _deviceName = '';

  @override
  void initState() {
    super.initState();
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    await DeviceIdentity.instance.initialize();
    if (mounted) {
      setState(() {
        _nearbyEnabled = prefs.getBool('crudoc.lan.enabled') ?? true;
        _deviceName = DeviceIdentity.instance.deviceName;
      });
    }
  }

  Future<void> _toggleNearby(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('crudoc.lan.enabled', value);
    setState(() => _nearbyEnabled = value);
  }

  Future<void> _renameDevice() async {
    final controller = TextEditingController(text: _deviceName);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename this device'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Device name',
            hintText: 'e.g. Reception PC, Dr Mehta’s Pixel',
          ),
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );

    if (newName != null && newName.isNotEmpty && newName != _deviceName) {
      await DeviceIdentity.instance.setDeviceName(newName);
      final clinicId = FilesRepository.instance.doctorId;
      final myUid = FilesRepository.instance.uid;
      if (clinicId.isNotEmpty) {
        await DeviceRegistryService.instance.ensureRegistered(
          clinicId: clinicId,
          myUid: myUid,
        );
      }
      setState(() => _deviceName = newName);
    }
  }

  Future<void> _removeDevice(LanDevice device) async {
    final ok = await showCruConfirm(
      context,
      title: 'Remove “${device.name}”?',
      message:
          'It will no longer be trusted for direct Wi-Fi transfers until registered again.',
      confirmLabel: 'Remove',
      destructive: true,
    );

    if (ok) {
      final clinicId = FilesRepository.instance.doctorId;
      await DeviceRegistryService.instance.removeDevice(
        clinicId: clinicId,
        deviceId: device.id,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final clinicId = FilesRepository.instance.doctorId;
    final myUid = FilesRepository.instance.uid;
    final myDeviceId = DeviceIdentity.instance.deviceId;

    return SettingsGroup(
      title: 'Sharing on this Wi-Fi',
      children: [
        SettingsRow(
          icon: const CruIconData.glyph(PhosphorIconsRegular.wifiHigh),
          title: 'Nearby sharing',
          on: _nearbyEnabled,
          onTap: () => _toggleNearby(!_nearbyEnabled),
        ),
        SettingsRow(
          icon: CruIcons.pen,
          tone: TileTone.nerves,
          title: 'Name of this device',
          detail: _deviceName.isEmpty ? 'Loading…' : _deviceName,
          chevron: true,
          onTap: _renameDevice,
        ),
        StreamBuilder<List<LanDevice>>(
          stream: DeviceRegistryService.instance.watchDevices(clinicId),
          builder: (context, snapshot) {
            final devices = snapshot.data ?? const <LanDevice>[];
            if (devices.isEmpty) {
              return SettingsRow(
                title: 'No other devices in this clinic yet',
                titleColor: c.label2,
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final (i, dev) in devices.indexed) ...[
                  if (i > 0) const CruSeparator(indent: 64),
                  SettingsRow(
                    icon: CruIconData.glyph(
                      (dev.platform == 'android' || dev.platform == 'ios')
                          ? PhosphorIconsRegular.deviceMobile
                          : PhosphorIconsRegular.desktop,
                    ),
                    tone: dev.id == myDeviceId
                        ? TileTone.story
                        : TileTone.tests,
                    title: dev.name,
                    detail: dev.hasLanEndpoint
                        ? 'Available on Wi-Fi (${dev.ips.first}:${dev.port})'
                        : 'Offline',
                    trailing: dev.id == myDeviceId
                        ? CruPill(
                            text: 'This device',
                            background: c.accentTint,
                            foreground: c.accentText,
                          )
                        : dev.uid == myUid
                        ? CruCapsuleButton(
                            label: 'Remove',
                            semanticLabel: 'Remove ${dev.name}',
                            onPressed: () => _removeDevice(dev),
                          )
                        : null,
                  ),
                ],
              ],
            );
          },
        ),
        if (Platform.isIOS || Platform.isMacOS)
          SettingsRow(
            icon: CruIcons.settings,
            tone: TileTone.tests,
            title: 'Colleagues not showing up?',
            detail:
                'Turn on Local Network for CruDoc in Settings. Both devices '
                "must be on the same Wi-Fi, and the clinic's Wi-Fi must let "
                'devices see each other (guest Wi-Fi often does not).',
            chevron: true,
            onTap: () => launchUrl(Uri.parse('app-settings:')),
          ),
      ],
    );
  }
}
