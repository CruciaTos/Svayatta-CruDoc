import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/features/devices/device_folders.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_cloud_sync.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_dialogs.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/services/rvg_sensor_service.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// One film position in a full-mouth series mount.
class FmxSlot {
  const FmxSlot(this.label, this.teeth, {this.bitewing = false});
  final String label;
  final List<int> teeth;
  final bool bitewing;
}

class FmxTemplate {
  const FmxTemplate(this.name, this.rows);
  final String name;

  /// Upper row, bitewing row, lower row (empty rows are skipped).
  final List<List<FmxSlot>> rows;

  List<FmxSlot> get slots => [for (final r in rows) ...r];
}

const _paUpper = [
  FmxSlot('PA 16-18', [16, 17, 18]),
  FmxSlot('PA 14-15', [14, 15]),
  FmxSlot('PA 13', [13]),
  FmxSlot('PA 11-21', [12, 11, 21, 22]),
  FmxSlot('PA 23', [23]),
  FmxSlot('PA 24-25', [24, 25]),
  FmxSlot('PA 26-28', [26, 27, 28]),
];
const _paLower = [
  FmxSlot('PA 46-48', [46, 47, 48]),
  FmxSlot('PA 44-45', [44, 45]),
  FmxSlot('PA 43', [43]),
  FmxSlot('PA 31-41', [42, 41, 31, 32]),
  FmxSlot('PA 33', [33]),
  FmxSlot('PA 34-35', [34, 35]),
  FmxSlot('PA 36-38', [36, 37, 38]),
];
const _bw = [
  FmxSlot('BW right molar', [16, 17, 46, 47], bitewing: true),
  FmxSlot('BW right premolar', [14, 15, 44, 45], bitewing: true),
  FmxSlot('BW left premolar', [24, 25, 34, 35], bitewing: true),
  FmxSlot('BW left molar', [26, 27, 36, 37], bitewing: true),
];

const fmxTemplates = <FmxTemplate>[
  FmxTemplate('FMX 18', [_paUpper, _bw, _paLower]),
  FmxTemplate('FMX 14', [_paUpper, _paLower]),
  FmxTemplate('4 bitewings', [_bw]),
];

class _Shot {
  _Shot(this.bytes, this.at);
  Uint8List bytes;
  DateTime at;
}

/// Full-mouth X-ray series: the mount fills in as each film is captured.
class FmxSeriesScreen extends ConsumerStatefulWidget {
  const FmxSeriesScreen({super.key, this.patient});
  final Patient? patient;

  @override
  ConsumerState<FmxSeriesScreen> createState() => _FmxSeriesScreenState();
}

class _FmxSeriesScreenState extends ConsumerState<FmxSeriesScreen> {
  final _service = RvgSensorService.instance;
  // As in the capture window: an unsaved picture waits with the new files
  // once this screen closes.
  late final _folders = ref.read(deviceFoldersProvider.notifier);
  final _seriesId = radId('fmx_');
  // The whole series is one study; each capture adds or replaces an image.
  final _studyId = radId('study_');
  DateTime? _startedAt;

  Patient? _patient;
  FmxTemplate _template = fmxTemplates.first;
  final Map<String, _Shot> _shots = {};
  final List<_Shot> _log = [];
  final List<String> _logLabels = [];
  int _current = 0;
  bool _busy = false;
  String _message = '';
  List<RvgDevice> _devices = [];
  RvgDevice? _device;
  bool _loading = true;
  Completer<bool>? _wait;
  String? _failure;
  StreamSubscription<RvgStatus>? _sub;

  List<FmxSlot> get _slots => _template.slots;
  bool get _complete => _slots.every((s) => _shots.containsKey(s.label));
  bool get _canCapture =>
      !_loading && (Platform.isWindows || (_device?.isSimulator ?? false));

  @override
  void initState() {
    super.initState();
    _patient = widget.patient;
    _folders.holdCaptures(true);
    _sub = _service.statusStream.listen((s) {
      if (!mounted || !_busy) return;
      setState(() => _message = s.message);
      _failure = s.state == RvgState.error ? s.message : null;
      final w = _wait;
      if (w == null || w.isCompleted) return;
      if (s.state == RvgState.done && s.hasImage) w.complete(true);
      // A real sensor goes idle when its own window was closed; the
      // simulator is also idle before it starts.
      if (s.state == RvgState.error ||
          s.state == RvgState.idle && !(_device?.isSimulator ?? true)) {
        w.complete(false);
      }
    });
    _init();
  }

  Future<void> _init() async {
    unawaited(_service.ensureBridgeRunning());
    final devs = await _service.listDevices();
    final device = await _service.preferred(devs);
    if (!mounted) return;
    setState(() {
      _devices = devs;
      _device = device;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_busy) _service.disarm();
    Future.microtask(() => _folders.holdCaptures(false));
    super.dispose();
  }

  void _setTemplate(FmxTemplate t) {
    if (_busy || t == _template || _shots.isNotEmpty) return;
    setState(() {
      _template = t;
      _current = _firstEmpty(0);
    });
  }

  int _firstEmpty(int from) {
    final n = _slots.length;
    for (var i = 0; i < n; i++) {
      final idx = (from + i) % n;
      if (!_shots.containsKey(_slots[idx].label)) return idx;
    }
    return from.clamp(0, n - 1);
  }

  Future<bool> _confirm(String title, String yes) => showCruConfirm(
    context,
    title: title,
    confirmLabel: yes,
    destructive: true,
  );

  String _hhmm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  /// Dose log lines: slot, time, exposure (kVp/mA/s are not exposed by the
  /// sensor service, so they are recorded as unknown).
  String _logText() {
    final lines = <String>[];
    for (var i = 0; i < _log.length; i++) {
      lines.add('${_logLabels[i]} ${_hhmm(_log[i].at)} exposure n/a');
    }
    return 'Dose log (${_log.length} exposures): ${lines.join('; ')}';
  }

  Future<void> _capture() async {
    if (_busy || !_canCapture) return;
    final slot = _slots[_current];
    if (_shots.containsKey(slot.label) &&
        !await _confirm('Replace the image for ${slot.label}?', 'Retake')) {
      return;
    }
    if (!mounted) return;
    if (_patient == null) {
      final picked = await pickRadPatient(context);
      if (picked == null || !mounted) return;
      _patient = picked;
    }
    final device = _device!;
    final wait = Completer<bool>();
    setState(() {
      _busy = true;
      _wait = wait;
      _message = 'Arming sensor...';
    });
    try {
      final armed = await _service.armSensor(
        device: device,
        toothNumber: slot.teeth.first,
        patientId: _patient!.id,
        patientName: _patient!.fullName,
      );
      // A real sensor waits as long as the dentist needs to place it.
      final ok =
          armed &&
          await wait.future.timeout(
            Duration(minutes: device.isSimulator ? 2 : 15),
            onTimeout: () => false,
          );
      if (!ok) {
        final failed = _failure;
        await _service.disarm();
        if (mounted) {
          setState(() => _message = failed ?? 'Capture cancelled.');
        }
        return;
      }
      final res = await _service.fetchLatestImage(
        toothNumber: slot.teeth.first,
        device: device,
      );
      if (res == null || !mounted) return;
      await _store(slot, res, device.name);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel() async {
    final w = _wait;
    if (w != null && !w.isCompleted) w.complete(false);
  }

  Future<void> _store(FmxSlot slot, RvgCaptureResult res, String device) async {
    final shot = _Shot(res.imageBytes, res.capturedAt);
    final isNew = !_shots.containsKey(slot.label);
    _log.add(shot);
    _logLabels.add(slot.label);

    final idx = _slots.indexOf(slot);
    final ctrl = ref.read(radiologyProvider);
    final dir = await ctrl.studyDir(_studyId);
    Directory(dir.path).createSync(recursive: true);
    // One file per slot: a retake overwrites it.
    final storedName = 'img_${idx.toString().padLeft(4, '0')}.png';
    File(p.join(dir.path, storedName)).writeAsBytesSync(res.imageBytes);

    final image = RadImageRef(
      id: 'img_$idx',
      path: storedName,
      kind: RadFileKind.raster,
      seriesDescription: slot.label,
      instanceNumber: idx + 1,
      width: res.width,
      height: res.height,
      dicomModality: 'IO',
    );
    final meta = <String, dynamic>{
      'imageId': image.id,
      'slot': slot.label,
      'teeth': slot.teeth,
      'bitewing': slot.bitewing,
      'exposedAt': res.capturedAt.toIso8601String(),
      'kvp': null,
      'ma': null,
      'exposureSeconds': null,
    };

    // Merge onto the saved copy: uploads that finished meanwhile have
    // written their storage paths into it.
    final saved = await ref.read(radiologyRepositoryProvider).study(_studyId);
    final images = <RadImageRef>[
      for (final i in saved?.images ?? const <RadImageRef>[])
        if (i.id != image.id) i,
      image,
    ]..sort((a, b) => a.instanceNumber.compareTo(b.instanceNumber));
    final metas = <Map<String, dynamic>>[
      for (final m in _imageMetas(saved))
        if (m['imageId'] != image.id) m,
      meta,
    ]..sort((a, b) => _slotOf(a).compareTo(_slotOf(b)));

    final savedFmx = saved?.extras['fmx'];
    final savedLog = savedFmx is Map ? savedFmx['doseLog'] : null;
    final doseLog = <Map<String, dynamic>>[
      if (savedLog is List)
        for (final m in savedLog)
          if (m is Map) Map<String, dynamic>.from(m),
      {
        'slot': slot.label,
        'at': res.capturedAt.toIso8601String(),
        'kvp': null,
        'ma': null,
        'exposureSeconds': null,
      },
    ];

    final count = _shots.length + (isNew ? 1 : 0);
    final desc =
        'Full-mouth series (${_template.name}) · $count/${_slots.length}';
    final now = DateTime.now();
    _startedAt ??= saved?.studyDate ?? now;
    final study = RadStudy(
      id: _studyId,
      patientId: _patient!.id,
      patientName: _patient!.fullName,
      patientExternalId: _patient!.id,
      modality: RadModality.iopa,
      studyDate: _startedAt!,
      receivedAt: saved?.receivedAt ?? now,
      description: desc,
      clinicalQuestion: '$desc · series $_seriesId · ${_logText()}',
      images: images,
      bodyPart: 'Mouth / teeth',
      equipment: device,
      extras: {
        'fmx': {
          'seriesId': _seriesId,
          'template': _template.name,
          'slots': _slots.length,
          'images': metas,
          'doseLog': doseLog,
        },
      },
      createdAt: saved?.createdAt ?? now,
      updatedAt: now,
    );
    await ctrl.saveStudy(
      study,
      auditAction: 'RVG FMX capture',
      detail: '$desc · ${slot.label}',
    );
    // Saved. Any further picture the driver sent stays with the new files.
    if (res.files.isNotEmpty) await res.files.first.delete();
    unawaited(
      RadiologyCloudSync.enqueueStudyImages(
        ctrl: ctrl,
        study: study,
        studyDir: dir.path,
      ),
    );
    if (!mounted) return;
    setState(() {
      _shots[slot.label] = shot;
      _current = _firstEmpty(_current + 1);
      _message = _complete ? 'Series complete.' : '';
    });
  }

  static List<Map<String, dynamic>> _imageMetas(RadStudy? s) {
    final fmx = s?.extras['fmx'];
    final list = fmx is Map ? fmx['images'] : null;
    return [
      if (list is List)
        for (final m in list)
          if (m is Map) Map<String, dynamic>.from(m),
    ];
  }

  static int _slotOf(Map<String, dynamic> m) =>
      int.tryParse('${m['imageId']}'.replaceFirst('img_', '')) ?? 0;

  Future<void> _leave() async {
    if (_busy) return;
    if (_complete || _shots.isEmpty && _log.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    if (await _confirm('Series not finished. Leave anyway?', 'Leave') &&
        mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: Scaffold(
        backgroundColor: c.surface,
        body: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  CruSpace.s16,
                  CruSpace.s12,
                  CruSpace.s16,
                  0,
                ),
                child: Row(
                  children: [
                    FloatingRound(
                      icon: CruIcons.chevronLeft,
                      label: 'Back',
                      onTap: _leave,
                    ),
                    const SizedBox(width: CruSpace.s12),
                    Expanded(
                      child: Text(
                        'Full-mouth series · ${_shots.length}/${_slots.length}',
                        style: CruType.headline.w600.tint(c.label),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(CruSpace.s16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _header(),
                      const SizedBox(height: CruSpace.s12),
                      Expanded(
                        child: FmxMount(
                          template: _template,
                          current: _slots[_current],
                          onTap: _busy
                              ? null
                              : (s) => setState(
                                  () => _current = _slots.indexOf(s),
                                ),
                          imageFor: (s) {
                            final shot = _shots[s.label];
                            return shot == null
                                ? null
                                : Image.memory(
                                    shot.bytes,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  );
                          },
                        ),
                      ),
                      const SizedBox(height: CruSpace.s12),
                      _controls(),
                      const SizedBox(height: CruSpace.s12),
                      _doseLog(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.cru;
    return Wrap(
      spacing: CruSpace.s8,
      runSpacing: CruSpace.s8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final t in fmxTemplates)
          ChoiceChip(
            label: Text(t.name),
            selected: t == _template,
            onSelected: _busy || _shots.isNotEmpty
                ? null
                : (_) => _setTemplate(t),
          ),
        Text(
          _patient?.fullName ?? 'Patient chosen at first capture',
          style: CruType.caption.tint(c.label2),
        ),
        if (_devices.length > 1)
          DropdownButton<RvgDevice>(
            isExpanded: true,
            value: _device,
            items: [
              for (final d in _devices)
                DropdownMenuItem(
                  value: d,
                  child: Text(d.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: _busy ? null : (d) => setState(() => _device = d),
          ),
      ],
    );
  }

  Widget _controls() {
    final c = context.cru;
    final slot = _slots[_current];
    final filled = _shots.containsKey(slot.label);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _message.isNotEmpty
                    ? _message
                    : _canCapture
                    ? '${slot.label} · teeth ${slot.teeth.join(', ')}'
                    : 'Capture needs a Windows PC with a sensor, or the simulator.',
                style: CruType.caption.tint(c.label2),
              ),
            ),
            if (_busy) ...[
              const SizedBox(width: CruSpace.s8),
              CruButton(
                label: 'Cancel',
                kind: CruButtonKind.secondary,
                onPressed: _cancel,
              ),
            ] else ...[
              const SizedBox(width: CruSpace.s8),
              CruButton(
                label: filled ? 'Retake ${slot.label}' : 'Capture',
                icon: RadIcons.xray,
                kind: CruButtonKind.primary,
                onPressed: _canCapture ? _capture : null,
              ),
            ],
          ],
        ),
      ],
    );
  }

  Widget _doseLog() {
    final c = context.cru;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 96),
      child: Container(
        padding: const EdgeInsets.all(CruSpace.s8),
        decoration: BoxDecoration(
          color: c.inset,
          borderRadius: BorderRadius.circular(CruRadius.control),
          border: Border.all(color: c.hairline),
        ),
        child: _log.isEmpty
            ? Text(
                'Dose log · no exposures yet',
                style: CruType.caption.tint(c.label2),
              )
            : ListView(
                shrinkWrap: true,
                children: [
                  Text(
                    'Dose log · ${_log.length} exposures',
                    style: CruType.caption.w600.tint(c.label),
                  ),
                  for (var i = 0; i < _log.length; i++)
                    Text(
                      '${_logLabels[i]} · ${_hhmm(_log[i].at)} · exposure n/a',
                      style: CruType.caption.tint(c.label2),
                    ),
                ],
              ),
      ),
    );
  }
}

/// The mount: one tile per film position, laid out like the template (a
/// list on narrow screens). Used to capture a series and, read-only, to
/// look at a saved one.
class FmxMount extends StatelessWidget {
  const FmxMount({
    super.key,
    required this.template,
    required this.imageFor,
    this.current,
    this.onTap,
  });

  final FmxTemplate template;

  /// The picture for a slot, or null when it is empty.
  final Widget? Function(FmxSlot slot) imageFor;
  final FmxSlot? current;
  final void Function(FmxSlot slot)? onTap;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.sizeOf(context).width < 640) {
      final slots = template.slots;
      return ListView.separated(
        itemCount: slots.length,
        separatorBuilder: (_, _) => const SizedBox(height: CruSpace.s8),
        itemBuilder: (_, i) =>
            SizedBox(height: 120, child: _tile(context, slots[i])),
      );
    }
    return Column(
      children: [
        for (var r = 0; r < template.rows.length; r++) ...[
          if (r > 0) const SizedBox(height: CruSpace.s8),
          Expanded(
            child: Row(
              children: [
                for (var i = 0; i < template.rows[r].length; i++) ...[
                  if (i > 0) const SizedBox(width: CruSpace.s8),
                  Expanded(child: _tile(context, template.rows[r][i])),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _tile(BuildContext context, FmxSlot slot) {
    final c = context.cru;
    final cur = slot == current;
    final image = imageFor(slot);
    return InkWell(
      borderRadius: BorderRadius.circular(CruRadius.control),
      onTap: onTap == null ? null : () => onTap!(slot),
      child: Container(
        decoration: BoxDecoration(
          color: c.inset,
          borderRadius: BorderRadius.circular(CruRadius.control),
          border: Border.all(
            color: cur ? c.accent : c.hairline,
            width: cur ? 2 : 1,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(CruRadius.control),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ?image,
              Positioned(
                left: CruSpace.s8,
                right: CruSpace.s8,
                bottom: CruSpace.s8,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: CruSpace.s8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: c.surface.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(CruRadius.full),
                  ),
                  child: Text(
                    slot.label,
                    style: CruType.caption.w600.tint(c.label),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              if (image != null)
                Positioned(
                  top: CruSpace.s8,
                  right: CruSpace.s8,
                  child: Icon(
                    PhosphorIconsFill.checkCircle,
                    size: 18,
                    color: c.green,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
