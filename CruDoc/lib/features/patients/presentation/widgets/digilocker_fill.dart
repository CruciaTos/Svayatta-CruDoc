import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/services/callable_client.dart';
import 'package:doctor_management_app/core/services/storage_sync_queue.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';
import 'package:doctor_management_app/features/patients/data/repo/digilocker_repository.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/patient_dialogs.dart';
import 'package:doctor_management_app/features/revenue/presentation/collect_payment_sheet.dart'
    show PaymentQr;
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The add-patient fields DigiLocker can fill.
enum DigiLockerField {
  name('name'),
  dateOfBirth('date of birth'),
  gender('gender'),
  phone('mobile number');

  const DigiLockerField(this.label);
  final String label;
}

/// Which fields to take from DigiLocker. In [found], false means the form's
/// field is empty (fill it) and true means it holds something different (ask,
/// once for all of them). Fields that are absent are left alone.
Future<Set<DigiLockerField>> pickDigiLockerFields(
  BuildContext context,
  Map<DigiLockerField, bool> found,
) async {
  final empty = {
    for (final e in found.entries)
      if (!e.value) e.key,
  };
  final differing = [
    for (final e in found.entries)
      if (e.value) e.key,
  ];
  if (differing.isEmpty) return empty;

  final names = differing.map((f) => f.label).join(', ');
  final replace = await showDialog<bool>(
    context: context,
    builder: (dialog) => PatientDialog(
      title: 'Replace what you typed?',
      body: Text(
        'DigiLocker has a different $names.',
        style: CruType.text.tint(dialog.cru.label2),
      ),
      cancelLabel: 'Keep mine',
      confirmLabel: 'Replace',
      onConfirm: () => Navigator.of(dialog).pop(true),
    ),
  );
  return {...empty, if (replace == true) ...differing};
}

/// "Fill from DigiLocker". Shows nothing unless the feature is switched on and
/// the person may add patients.
class DigiLockerFillButton extends StatelessWidget {
  const DigiLockerFillButton({
    super.key,
    required this.onProfile,
    this.enabled = true,
    this.expand = false,
    this.padding = EdgeInsets.zero,
  });

  /// Puts the shared details into the form.
  final Future<void> Function(DigiLockerProfile profile) onProfile;
  final bool enabled;
  final bool expand;

  /// Applied only when the button shows.
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    // No cloud, so nothing to read the switch from.
    if (Firebase.apps.isEmpty) return const SizedBox.shrink();
    return _DigiLockerGate(this);
  }
}

class _DigiLockerGate extends ConsumerStatefulWidget {
  const _DigiLockerGate(this.button);

  final DigiLockerFillButton button;

  @override
  ConsumerState<_DigiLockerGate> createState() => _DigiLockerGateState();
}

class _DigiLockerGateState extends ConsumerState<_DigiLockerGate> {
  bool _received = false;

  Future<void> _open(String clinicId) async {
    final profile = await _showDigiLockerSheet(context, clinicId);
    if (profile == null || !mounted) return;
    setState(() => _received = true);
    await widget.button.onProfile(profile);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(clinicAccessProvider);
    final on = ref.watch(digiLockerEnabledProvider).value ?? false;
    final allowed = ref.watch(
      clinicCanProvider(ClinicPermission.patientsEdit),
    );
    final clinicId = ClinicSession.instance.tenantId;
    if (!on ||
        !allowed ||
        clinicId == null ||
        clinicId.isEmpty ||
        clinicId == kLocalDoctorId) {
      return const SizedBox.shrink();
    }

    final c = context.cru;
    final button = CruButton(
      label: 'Fill from DigiLocker',
      kind: CruButtonKind.secondary,
      expand: widget.button.expand,
      onPressed: widget.button.enabled ? () => _open(clinicId) : null,
    );
    return Padding(
      padding: widget.button.padding,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            fit: widget.button.expand ? FlexFit.tight : FlexFit.loose,
            child: button,
          ),
          if (_received) ...[
            const SizedBox(width: CruSpace.s8),
            CruPill(
              text: 'Received',
              background: c.greenTint,
              foreground: c.greenText,
            ),
          ],
        ],
      ),
    );
  }
}

/// A bottom sheet on phones, a dialog on PC. Returns the shared details, or
/// null when closed without them.
Future<DigiLockerProfile?> _showDigiLockerSheet(
  BuildContext context,
  String clinicId,
) {
  if (usesDesktopLayout(context)) {
    return showDialog<DigiLockerProfile>(
      context: context,
      builder: (dialog) => Dialog(
        backgroundColor: dialog.cru.surface,
        child: _DigiLockerView(clinicId: clinicId),
      ),
    );
  }
  return showCruSheet<DigiLockerProfile>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.cru.surface,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    ),
    builder: (_) => SafeArea(child: _DigiLockerView(clinicId: clinicId)),
  );
}

class _DigiLockerView extends StatefulWidget {
  const _DigiLockerView({required this.clinicId});

  final String clinicId;

  @override
  State<_DigiLockerView> createState() => _DigiLockerViewState();
}

class _DigiLockerViewState extends State<_DigiLockerView> {
  static const double _qrSize = 232;

  final _repository = DigiLockerRepository.instance;

  DigiLockerSession? _session;
  DigiLockerRequest? _request;
  StreamSubscription<DigiLockerRequest>? _watch;
  String? _error;
  bool _copied = false;
  bool _received = false;

  void _onTick() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  /// Stops watching, and tells the server to close a session that never
  /// delivered.
  void _drop() {
    SecondClock.instance.removeListener(_onTick);
    _watch?.cancel();
    final session = _session;
    _session = null;
    if (session != null && !_received) _cancelQuietly(session.sessionId);
  }

  void _cancelQuietly(String sessionId) {
    // The server expires it anyway if this doesn't get through.
    unawaited(
      _repository.cancel(widget.clinicId, sessionId).catchError((Object _) {}),
    );
  }

  Future<void> _start() async {
    _drop();
    setState(() {
      _request = null;
      _error = null;
      _copied = false;
    });
    try {
      final session = await _repository.start(widget.clinicId);
      if (!mounted) {
        _cancelQuietly(session.sessionId);
        return;
      }
      setState(() => _session = session);
      _watch = _repository
          .watch(widget.clinicId, session.sessionId)
          .listen(_onRequest, onError: (Object _) => _fail());
      SecondClock.instance.addListener(_onTick);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = _errorText(e));
    }
  }

  static String _errorText(Object error) {
    const fallback = "Couldn't start DigiLocker.";
    if (error is! CallableException) return fallback;
    return switch (error.code) {
      'unavailable' || 'deadline-exceeded' => 'No internet connection.',
      'failed-precondition' ||
      'permission-denied' ||
      'resource-exhausted' when error.message.isNotEmpty => error.message,
      _ => fallback,
    };
  }

  void _fail() {
    if (!mounted) return;
    _drop();
    setState(() => _error = "Couldn't check the status.");
  }

  void _onRequest(DigiLockerRequest request) {
    if (!mounted || _received) return;
    final profile = request.profile;
    if (request.status == 'received' && profile != null && !profile.isEmpty) {
      _received = true;
      final id = _session!.sessionId;
      unawaited(
        _repository.delete(widget.clinicId, id).catchError((Object _) {}),
      );
      Navigator.of(context).pop(profile);
      return;
    }
    setState(() => _request = request);
  }

  Future<void> _share(String url) async {
    if (cruIsPhone(context)) {
      await SharePlus.instance.share(ShareParams(text: url));
      return;
    }
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(CruSpace.s24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Fill from DigiLocker',
                  style: CruType.title2.tint(c.label),
                ),
              ),
              CruIconButton(
                icon: CruIcons.close,
                semanticLabel: 'Close',
                size: CruSize.control,
                iconSize: 18,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
          ..._body(context),
        ],
      ),
    );
  }

  List<Widget> _body(BuildContext context) {
    final c = context.cru;

    List<Widget> retry(String message) => [
      Text(
        message,
        textAlign: TextAlign.center,
        style: CruType.text.tint(c.label2),
      ),
      const SizedBox(height: CruSpace.s16),
      CruButton(label: 'Try again', expand: true, onPressed: _start),
    ];

    if (_error != null) return retry(_error!);

    final session = _session;
    if (session == null) {
      return const [Center(child: CircularProgressIndicator())];
    }

    final expiresAt = _request?.expiresAt ?? session.expiresAt;
    final left = expiresAt?.difference(DateTime.now());
    var status = _request?.status ?? 'waiting';
    if (status == 'waiting' && left != null && left <= Duration.zero) {
      status = 'expired';
    }

    if (status != 'waiting') {
      return retry(switch (status) {
        'denied' => "The patient didn't allow it.",
        'expired' => 'The code expired.',
        _ => "Couldn't get the details.",
      });
    }

    final time = left == null
        ? null
        : '${left.inMinutes}:'
              '${(left.inSeconds % 60).toString().padLeft(2, '0')}';
    return [
      Text(
        'Ask the patient to scan this with their phone.',
        textAlign: TextAlign.center,
        style: CruType.text.tint(c.label2),
      ),
      const SizedBox(height: CruSpace.s16),
      Center(
        child: PaymentQr(
          data: session.url,
          size: _qrSize,
          label: 'DigiLocker QR code',
        ),
      ),
      const SizedBox(height: CruSpace.s12),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(
            child: CruPill(
              text: 'Waiting for the patient',
              background: c.amberTint,
              foreground: c.amberText,
            ),
          ),
          if (time != null) ...[
            const SizedBox(width: CruSpace.s8),
            Text(time, style: CruType.subhead.tabular.tint(c.label2)),
          ],
        ],
      ),
      if (_request?.fromCache ?? false) ...[
        const SizedBox(height: CruSpace.s8),
        Text(
          'No internet connection.',
          textAlign: TextAlign.center,
          style: CruType.subhead.tint(c.label2),
        ),
      ],
      const SizedBox(height: CruSpace.s16),
      CruButton(
        label: cruIsPhone(context)
            ? 'Share link'
            : (_copied ? 'Copied' : 'Copy link'),
        kind: CruButtonKind.inset,
        expand: true,
        onPressed: () => _share(session.url),
      ),
    ];
  }
}
