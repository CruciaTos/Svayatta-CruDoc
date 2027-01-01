import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/devices/twain_helper.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

const _lastScannerKey = 'twain_last_scanner';

String _pageCount(int n) => n == 1 ? '1 page' : '$n pages';

/// Takes pictures from a TWAIN scanner or sensor; null when closed without
/// any. A dentist's pictures are in [TwainHelper.capturesDir]; anyone else's
/// are in a temporary folder of their own, which the caller deletes.
Future<List<File>?> showTwainScanDialog(
  BuildContext context, {
  @visibleForTesting TwainHelper? twain,
}) => showDialog<List<File>>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _ScanDialog(twain ?? TwainHelper.instance),
);

class _ScanDialog extends ConsumerStatefulWidget {
  const _ScanDialog(this.twain);

  final TwainHelper twain;

  @override
  ConsumerState<_ScanDialog> createState() => _ScanDialogState();
}

class _ScanDialogState extends ConsumerState<_ScanDialog> {
  /// Null while the drivers are being asked.
  List<TwainSource>? _sources;
  TwainSource? _source;

  /// Null when nothing is being scanned.
  TwainStage? _stage;
  TwainCapture? _capture;
  bool _cancelling = false;
  String? _error;

  /// For people with no "new from your devices" list to fall back on.
  Directory? _temp;
  bool _handedOver = false;

  /// Pages that came before a scan stopped early, such as at a paper jam.
  final _pages = <File>[];

  @override
  void initState() {
    super.initState();
    _look();
  }

  @override
  void dispose() {
    final capture = _capture;
    capture?.cancel();
    final temp = _temp;
    if (temp != null && !_handedOver) {
      unawaited(_removeTemp(temp, capture));
    }
    super.dispose();
  }

  /// Once the helper has stopped writing into it.
  static Future<void> _removeTemp(Directory temp, TwainCapture? after) async {
    await after?.result;
    try {
      if (await temp.exists()) await temp.delete(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('[Scan] removing ${temp.path}: $e');
    }
  }

  void _handOver() {
    _handedOver = true;
    Navigator.of(context).pop([..._pages]);
  }

  Future<void> _look() async {
    setState(() => _sources = null);
    final found = await widget.twain.list();
    final last = (await SharedPreferences.getInstance()).getString(
      _lastScannerKey,
    );
    if (!mounted) return;
    setState(() {
      _sources = found;
      _source =
          found.where((s) => s.name == last).firstOrNull ?? found.firstOrNull;
    });
  }

  Future<void> _scan() async {
    final source = _source;
    if (source == null || _stage != null) return;
    final dentist = ref.read(isDentalProvider);
    setState(() {
      _stage = TwainStage.opening;
      _cancelling = false;
      _error = null;
    });
    StreamSubscription<TwainStage>? stages;
    try {
      await (await SharedPreferences.getInstance()).setString(
        _lastScannerKey,
        source.name,
      );
      if (!dentist) {
        _temp ??= await (await getTemporaryDirectory()).createTemp(
          'crudoc_scan_',
        );
      }
      if (!mounted) return;
      final capture = await widget.twain.capture(
        source,
        into: _temp,
        many: true,
      );
      if (!mounted) {
        // Closed while the driver was starting.
        capture.cancel();
        if (_temp case final temp?) await _removeTemp(temp, capture);
        return;
      }
      _capture = capture;
      // Cancel was pressed while the driver was still being started.
      if (_cancelling) capture.cancel();
      stages = capture.stages.listen((s) {
        if (mounted) setState(() => _stage = s);
      });
      final result = await capture.result;
      if (!mounted) return;
      _capture = null;
      _pages.addAll(result.files);
      if (result.files.isNotEmpty && result.error == null) {
        _handOver();
        return;
      }
      setState(() {
        _stage = null;
        _error = result.error;
      });
    } catch (e) {
      debugPrint('[Scan] ${source.name}: $e');
      if (!mounted) return;
      setState(() {
        _stage = null;
        _error = 'Couldn’t start the scan. Try again.';
      });
    } finally {
      unawaited(stages?.cancel());
    }
  }

  void _cancel() {
    setState(() => _cancelling = true);
    _capture?.cancel();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final sources = _sources;
    final stage = _stage;

    Widget busy(String text) => Row(
      children: [
        SizedBox(
          width: CruSpace.s16,
          height: CruSpace.s16,
          child: CircularProgressIndicator(strokeWidth: 2, color: c.accent),
        ),
        const SizedBox(width: CruSpace.s8),
        Expanded(child: Text(text, style: CruType.subhead.tint(c.label2))),
      ],
    );

    return DentalPanelDialog(
      title: 'Scan',
      leading: const CruIconTile(icon: CruIcons.scan),
      body: Padding(
        padding: const EdgeInsets.all(CruSpace.s8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (sources == null)
              busy('Looking for scanners…')
            else if (sources.isEmpty)
              const RadNotConnected(
                title: 'No scanner driver found on this PC',
                body:
                    'Install the program that came with your scanner, then '
                    'look again.',
              )
            else
              CruDropdownField<TwainSource>(
                label: 'Scanner',
                icon: CruIcons.scan,
                value: _source!,
                items: sources,
                itemLabel: (s) => s.name,
                onChanged: (s) {
                  if (_stage == null) setState(() => _source = s);
                },
              ),
            if (stage != null) ...[
              const SizedBox(height: CruSpace.s16),
              busy(switch (stage) {
                _ when _cancelling => 'Cancelling…',
                TwainStage.opening => 'Opening…',
                TwainStage.waiting => 'Waiting for ${_source!.name}',
                TwainStage.receiving => 'Receiving…',
              }),
            ],
            if (_error != null) ...[
              const SizedBox(height: CruSpace.s16),
              Text(_error!, style: CruType.subhead.tint(c.amberText)),
            ],
            if (_pages.isNotEmpty && stage == null) ...[
              const SizedBox(height: CruSpace.s8),
              Text(
                '${_pageCount(_pages.length)} scanned so far. Scan the rest, '
                'or add what came through.',
                style: CruType.subhead.tint(c.label2),
              ),
            ],
          ],
        ),
      ),
      footer: sources == null
          ? null
          : Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (stage != null)
                  CruButton(
                    label: 'Cancel',
                    kind: CruButtonKind.secondary,
                    onPressed: _cancelling ? null : _cancel,
                  )
                else if (sources.isEmpty)
                  CruButton(
                    label: 'Look again',
                    kind: CruButtonKind.secondary,
                    onPressed: _look,
                  )
                else ...[
                  if (_pages.isNotEmpty) ...[
                    CruButton(
                      label: 'Add ${_pageCount(_pages.length)}',
                      kind: CruButtonKind.secondary,
                      onPressed: _handOver,
                    ),
                    const SizedBox(width: CruSpace.s8),
                  ],
                  CruButton(
                    label: _pages.isEmpty ? 'Scan' : 'Scan the rest',
                    icon: CruIcons.scan,
                    onPressed: _scan,
                  ),
                ],
              ],
            ),
    );
  }
}
