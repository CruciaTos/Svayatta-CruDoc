import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crudoc_j2k/crudoc_j2k.dart' show j2kSupported;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/screens/move_to_screen.dart';
import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_screen.dart';
import 'package:doctor_management_app/features/dental/explain3d/dental3d_snapshot.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_providers.dart';
import 'package:doctor_management_app/features/files/data/file_models.dart';
import 'package:doctor_management_app/features/files/data/files_repository.dart';
import 'package:doctor_management_app/features/radiology/ai/scan_parts.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_send.dart'
    show askScanToSend;
import 'package:doctor_management_app/features/radiology/cbct/cbct_device.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_pack.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_poster_layer.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_server.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_snapshot.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_store.dart';
import 'package:doctor_management_app/features/radiology/cbct/web_bar_button.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_providers.dart';
import 'package:doctor_management_app/features/radiology/dicom/dicom_file.dart';
import 'package:doctor_management_app/features/radiology/open_study.dart';
import 'package:doctor_management_app/features/radiology/presentation/radiology_ui.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_screen.dart';
import 'package:doctor_management_app/features/radiology/viewer_plus/ceph/ceph_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/stage_page.dart';

/// The CBCT 3D viewer: Axial, 3D, Coronal and Sagittal panels with linked
/// crosshairs (the web page in `assets/cbct_viewer/`, built from
/// `cbct_viewer/`), shown full screen in a WebView on Windows, macOS, iPad
/// and Android tablets. The scan is packed once into a volume file next to
/// the study (a rebuildable cache) and served to the page over loopback.
class CbctViewerScreen extends ConsumerStatefulWidget {
  const CbctViewerScreen({super.key, required this.studyId});

  final String studyId;

  @override
  ConsumerState<CbctViewerScreen> createState() => _CbctViewerScreenState();
}

class _CbctViewerScreenState extends ConsumerState<CbctViewerScreen> {
  final Stopwatch _clock = Stopwatch()..start();
  Uri? _url;
  String? _token;
  String? _meshToken;
  int _mouthScanReq = 0;
  String? _error;
  bool _started = false;

  /// The 3D page waits for the screen to arrive: starting it holds the app up.
  late final Future<bool> _arrived;
  bool _opening = false;
  bool _shown = false;
  CbctStatus _status = const CbctStatus.missing();
  StreamSubscription<CbctStatus>? _sub;
  Directory? _packDir;
  Map<String, dynamic>? _meta;
  Color? _background;
  InAppWebViewController? _web;
  bool _saved = false;
  String _patientId = '';
  String _patientName = '';

  /// The 3D mouth is open on top: the scan is closed meanwhile (a tablet
  /// cannot hold both) and comes back as it was left.
  bool _away = false;

  /// The split into parts that is running, and what the page shows of it.
  ScanSplit? _split;
  bool _asking = false;
  Map<String, Object?> _splitShown = const {'state': 'idle'};
  ProviderSubscription<Object?>? _ai;

  /// Roles that may only look cannot change the plan or the implant list.
  bool get _mayEdit =>
      ref.read(clinicCanProvider(ClinicPermission.clinicalEdit));

  /// The clinic's implant list, kept in the synced radiology settings.
  static const _libraryKey = 'implantLibrary';

  Future<void> _sendLibrary() async {
    try {
      final settings = await ref.read(radSettingsProvider.future);
      if (!mounted) return;
      _callPage(
        'if (window.CbctViewer) window.CbctViewer.setLibrary?.(list);',
        {'list': settings.viewer[_libraryKey] ?? const []},
      );
    } on Object catch (e) {
      debugPrint('[cbct] implant list: $e');
    }
  }

  Future<void> _saveLibrary(Object? list) async {
    if (list is! List || !_mayEdit) return;
    try {
      await ref.read(radiologyProvider).saveViewerPrefs({_libraryKey: list});
    } on Object catch (e) {
      debugPrint('[cbct] implant list: $e');
      if (mounted) radToast(context, "Couldn't save the implant list");
    }
  }

  static const _maxMouthScanBytes = 512 * 1024 * 1024;

  static bool _isMouthScanFile(PatientFile f) => const [
    '.stl',
    '.ply',
    '.obj',
  ].contains(p.extension(f.name).toLowerCase());

  Future<void> _sendMouthScans() async {
    try {
      final isDental =
          ref.read(isDentalProvider) &&
          ((_meta?['kind'] ?? 'dental') == 'dental');
      if (!isDental) {
        _callPage(
          'if (window.CbctViewer) window.CbctViewer.setMouthScans?.(info);',
          {
            'info': const {'available': false, 'linked': false, 'files': []},
          },
        );
        return;
      }
      if (_patientId.isEmpty) {
        _callPage(
          'if (window.CbctViewer) window.CbctViewer.setMouthScans?.(info);',
          {
            'info': const {'available': true, 'linked': false, 'files': []},
          },
        );
        return;
      }
      final all = await FilesRepository.instance.files(patientId: _patientId);
      if (!mounted) return;
      final scans = [
        for (final f in all)
          if (_isMouthScanFile(f))
            {
              'id': f.id,
              'name': f.name,
              'sizeBytes': f.sizeBytes,
              'updatedAt': f.updatedAt.millisecondsSinceEpoch,
            },
      ];
      _callPage(
        'if (window.CbctViewer) window.CbctViewer.setMouthScans?.(info);',
        {
          'info': {'available': true, 'linked': true, 'files': scans},
        },
      );
    } on Object catch (e) {
      debugPrint('[cbct] mouth scans: $e');
    }
  }

  Future<void> _openMouthScan(String fileId) async {
    final reqId = ++_mouthScanReq;
    void sendResult(Map<String, Object?> payload) {
      if (!mounted || reqId != _mouthScanReq) return;
      _callPage(
        'if (window.CbctViewer) window.CbctViewer.setMouthScanFile?.(data);',
        {'data': payload},
      );
    }

    if (fileId.isEmpty) return;
    try {
      final isDental =
          ref.read(isDentalProvider) &&
          ((_meta?['kind'] ?? 'dental') == 'dental');
      if (!isDental) {
        sendResult({
          'fileId': fileId,
          'error': 'Mouth scans are only available for dental scans.',
        });
        return;
      }
      if (_patientId.isEmpty) {
        sendResult({
          'fileId': fileId,
          'error': 'Link this scan to a patient first.',
        });
        return;
      }
      final f = await FilesRepository.instance.file(fileId);
      if (!mounted || reqId != _mouthScanReq) return;
      if (f == null ||
          f.isDeleted ||
          f.patientId != _patientId ||
          !_isMouthScanFile(f)) {
        sendResult({
          'fileId': fileId,
          'error': 'This mouth scan file is missing.',
        });
        return;
      }
      final local = await FilesRepository.instance.localCopy(f);
      if (!mounted || reqId != _mouthScanReq) return;
      if (!await local.exists()) {
        sendResult({
          'fileId': fileId,
          'error': 'This mouth scan file is not on this device.',
        });
        return;
      }
      if (await local.length() > _maxMouthScanBytes) {
        sendResult({
          'fileId': fileId,
          'error': 'This scan is too large to open here.',
        });
        return;
      }
      final opened = await CbctServer.instance.openMesh(local);
      if (!mounted || reqId != _mouthScanReq) {
        CbctServer.instance.revoke(opened.token);
        return;
      }
      final prev = _meshToken;
      _meshToken = opened.token;
      if (prev != null) CbctServer.instance.revoke(prev);
      sendResult({'fileId': f.id, 'name': f.name, 'url': opened.base});
    } on FilesException catch (e) {
      sendResult({'fileId': fileId, 'error': e.message});
    } on Object catch (e) {
      debugPrint('[cbct] mouth scan open: $e');
      sendResult({
        'fileId': fileId,
        'error': 'Could not open this mouth scan.',
      });
    }
  }

  /// How long the page may take to save before it is closed: it gives the plan
  /// 1.5 s and the posters 0.3 s, and is usually done in under 0.1 s.
  static const _saveTime = Duration(seconds: 2);

  Future<void>? _leaving;

  /// Asks the page to save the plan and fresh posters, then leaves. System back,
  /// Esc and the page's back button all end here; a second press waits for the
  /// same save instead of cutting it off.
  Future<void> _leave() => _leaving ??= _saveAndLeave();

  Future<void> _saveAndLeave() async {
    if (!_saved) {
      _saved = true;
      try {
        await _web
            ?.callAsyncJavaScript(
              functionBody:
                  'if (window.CbctViewer) await window.CbctViewer.prepareClose();',
            )
            .timeout(_saveTime);
      } on Object {
        // Leaving anyway: the page also saves 2 s after every change.
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<bool> _leaveForScreen() async {
    await _leave();
    return true;
  }

  /// "Anonymized" when the DICOM says the identity was removed, else "On this device".
  Future<String> _badge(RadStudy study, Directory packDir) async {
    try {
      final studyDir = packDir.parent.parent.path;
      final first = study.images.firstWhere((i) => i.kind == RadFileKind.dicom);
      final d = await DicomFile.load(File(p.join(studyDir, first.path)));
      if ((d.string(DicomTag.identityRemoved) ?? '').toUpperCase() == 'YES') {
        return 'Anonymized';
      }
    } on Object {
      // No readable header: the safe wording.
    }
    return 'On this device';
  }

  @override
  void dispose() {
    _split?.cancel();
    unawaited(_sub?.cancel());
    final token = _token;
    if (token != null) CbctServer.instance.revoke(token);
    final meshToken = _meshToken;
    if (meshToken != null) CbctServer.instance.revoke(meshToken);
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final study = await ref.read(radStudyProvider(widget.studyId).future);
      if (study == null) {
        throw CbctPackException('This study could not be found.');
      }
      unawaited(cbctPageBackground().then((c) => _background = c));
      // Asked early, so the answer is there when the page is opened.
      _ai ??= ref.listenManual(xrayAiStatusProvider, (_, _) {});
      final store = ref.read(cbctStoreProvider);
      final first = await store.refresh(study);
      if (first.state != CbctPackState.ready &&
          first.state != CbctPackState.failed) {
        store.enqueue(study, priority: true);
      }
      if (!mounted) return;
      _sub = store.watch(study).listen((s) => _onStatus(study, s));
      _onStatus(study, store.statusOf(study));
    } on CbctPackException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } on Object catch (e) {
      debugPrint('[cbct] open failed: $e');
      if (mounted) {
        setState(() => _error = 'The 3D viewer could not read this scan.');
      }
    }
  }

  void _onStatus(RadStudy study, CbctStatus s) {
    if (!mounted) return;
    setState(() {
      _status = s;
      if (s.state == CbctPackState.failed) {
        _error = s.failure ?? 'The 3D viewer could not read this scan.';
      }
    });
    if (s.state == CbctPackState.ready && !_opening) {
      _opening = true;
      unawaited(_open(study, s));
    }
  }

  Future<void> _open(RadStudy study, CbctStatus s) async {
    try {
      final dir = s.packDir!;
      final meta = s.meta!;
      debugPrint('[cbct] tap->pack ${_clock.elapsedMilliseconds} ms');
      final hasState = await File(p.join(dir.path, 'state.json')).exists();
      final opened = await CbctServer.instance.open(dir);
      if (!mounted) {
        CbctServer.instance.revoke(opened.token);
        return;
      }
      final device = CbctDevice.deviceClass(context);
      final reduced = MediaQuery.disableAnimationsOf(context);
      final badge = await _badge(study, dir);
      final fit = await _fitParams(study);
      final ai3d = await _ai3d(meta);
      await _arrived;
      if (!mounted) {
        CbctServer.instance.revoke(opened.token);
        return;
      }
      setState(() {
        _token = opened.token;
        _packDir = dir;
        _meta = meta;
        _patientId = study.patientId;
        _patientName = study.patientName;
        _url = opened.page.replace(
          queryParameters: {
            'base': opened.base,
            'title': study.patientName.isNotEmpty
                ? study.patientName
                : study.description,
            'chip': _chip(study, meta),
            'badge': badge,
            'device': device.name,
            'first': hasState ? '0' : '1',
            'reduced': reduced ? '1' : '0',
            if (!_mayEdit) 'ro': '1',
            'ortho': ref.read(isDentalProvider) ? '1' : '0',
            'ai3d': ?ai3d,
            ...fit,
          },
        );
      });
    } on Object catch (e) {
      debugPrint('[cbct] open failed: $e');
      if (mounted) {
        setState(() => _error = 'The 3D viewer could not read this scan.');
      }
    }
  }

  /// Whether the page may offer "Split into parts": 'ready' when our 3D AI is
  /// and the clinic switched it on, 'off' when only the switch is missing,
  /// null when there is no 3D AI for this scan.
  Future<String?> _ai3d(Map<String, dynamic> meta) async {
    if ((meta['kind'] ?? 'dental') != 'dental') return null;
    try {
      final status = await ref
          .read(xrayAiStatusProvider.future)
          .timeout(const Duration(seconds: 3));
      if (status?.parts == null) return null;
      final settings = await ref.read(radSettingsProvider.future);
      return settings.ai('cbct') ? 'ready' : 'off';
    } on Object {
      return null;
    }
  }

  /// Asks the patient, sends the scan and brings the parts into the pack
  /// folder. Closing the viewer stops it.
  Future<void> _splitParts() async {
    final dir = _packDir, meta = _meta;
    if (_split != null || _asking || dir == null || meta == null) {
      return _tellPage(_splitShown);
    }
    _asking = true;
    try {
      final agreed = await askScanToSend(context, ref, patientId: _patientId);
      if (!mounted) return;
      if (!agreed) return _tellPage(const {'state': 'idle'});
      final split = _split = ref.read(scanSplitProvider)(dir, meta);
      var last = '';
      await split.run((stage, sent) {
        final percent = sent == null ? null : (sent * 100).floor();
        if (last == '${stage.name} $percent') return;
        last = '${stage.name} $percent';
        _tellPage({
          'state': stage.name,
          if (sent != null) 'progress': percent! / 100,
        });
      });
      if (!mounted) return;
      _splitShown = const {'state': 'idle'};
      _callPage('if (window.CbctViewer) window.CbctViewer.loadParts?.();');
      unawaited(
        ref
            .read(radiologyProvider)
            .log(
              'Split 3D scan with AI',
              targetKind: 'study',
              targetId: widget.studyId,
            )
            .catchError((Object e) => debugPrint('[cbct] audit: $e')),
      );
    } on ScanSplitCancelled {
      // The viewer is gone.
    } on Object catch (e) {
      debugPrint('[cbct] split failed: $e');
      if (!mounted) return;
      _tellPage({
        'state': 'failed',
        'text': e is XrayNotSent || e is AiConsentRequired
            ? '$e'
            : 'The scan could not be split. Try again.',
      });
    } finally {
      _split = null;
      _asking = false;
    }
  }

  /// Also kept, so a page that was reloaded can be told again.
  void _tellPage(Map<String, Object?> shown) {
    _splitShown = shown;
    _callPage('if (window.CbctViewer) window.CbctViewer.partsState?.(shown);', {
      'shown': shown,
    });
  }

  void _callPage(String body, [Map<String, dynamic> arguments = const {}]) {
    final web = _web;
    if (web == null) return;
    unawaited(
      web
          .callAsyncJavaScript(functionBody: body, arguments: arguments)
          .then<void>((_) {})
          .catchError((Object e) => debugPrint('[cbct] page: $e')),
    );
  }

  /// Marking teeth for the 3D mouth, for dentists who chart: `fit=1`, or `link`
  /// while the scan has no patient; `gone` = teeth the chart says are missing.
  Future<Map<String, String>> _fitParams(RadStudy study) async {
    if (!ref.read(isDentistProvider)) return const {};
    if (study.patientId.isEmpty) return const {'fit': 'link'};
    var gone = const <String>[];
    try {
      final chart = buildDental3dSnapshot(
        await ref.read(patientToothChartProvider(study.patientId).future),
      );
      gone = [
        for (final e in (chart['teeth'] as Map<String, dynamic>).entries)
          if ((e.value as Map)['present'] == false) e.key,
      ];
    } on Object {
      // Without the chart the dentist marks the missing teeth on the scan.
    }
    return {'fit': '1', if (gone.isNotEmpty) 'gone': gone.join(',')};
  }

  /// "Fit 3D mouth": saves and closes the scan, opens the patient's 3D mouth
  /// with the marked positions, and brings the scan back afterwards (with the
  /// reason, when the marks were refused).
  Future<void> _fitMouth(Map<dynamic, dynamic> msg) async {
    final url = _url;
    if (_away || url == null || _patientId.isEmpty) return;
    _away = true;
    final request = (jsonDecode(jsonEncode(msg)) as Map<String, dynamic>)
      ..remove('type');
    try {
      await _web
          ?.callAsyncJavaScript(
            functionBody:
                'if (window.CbctViewer) await window.CbctViewer.prepareClose();',
          )
          .timeout(_saveTime);
    } on Object {
      // The marks were also saved while they were made.
    }
    if (!mounted) return;
    setState(() => _web = null);
    final theme = Theme.of(context);
    final refused = await Navigator.of(context, rootNavigator: true).push(
      StageRoute<String>(
        builder: (_) => Theme(
          data: theme,
          child: Dental3dScreen(
            patientId: _patientId,
            patientName: _patientName,
            fitRequest: request,
          ),
        ),
      ),
    );
    if (!mounted) return;
    setState(() {
      _away = false;
      _shown = false;
      _url = url.replace(
        queryParameters: {
          for (final e in url.queryParameters.entries)
            if (e.key != 'note') e.key: e.value,
          'first': '0',
          'note': ?refused,
        },
      );
    });
  }

  /// "CBCT · Maker Model · 22 Jul 2026 · 40 × 40 × 40 mm"
  String _chip(RadStudy study, Map<String, dynamic> meta) {
    final device = meta['device'] as Map<String, dynamic>? ?? const {};
    final maker = '${device['manufacturer'] ?? ''} ${device['model'] ?? ''}'
        .trim();
    final g = meta['geometry'] as Map<String, dynamic>;
    final dims = (g['dims'] as List).cast<num>();
    final sp = (g['spacing'] as List).cast<num>();
    final fov = [
      for (var i = 0; i < 3; i++) (dims[i] * sp[i]).round(),
    ].join(' × ');
    final kind = meta['kind'] as String? ?? 'dental';
    return [
      if (kind == 'dental') 'CBCT' else '3D viewer',
      if (maker.isNotEmpty) maker,
      RadFormat.date(study.studyDate),
      '$fov mm',
    ].join(' · ');
  }

  void _hidePosters() {
    if (mounted && !_shown) setState(() => _shown = true);
  }

  void _onMessage(List<dynamic> args) {
    final msg = args.isNotEmpty && args.first is Map
        ? args.first as Map
        : const {};
    switch (msg['type']) {
      case 'close':
        // The page already saved its state before posting this.
        _saved = true;
        unawaited(_leave());
      case 'shown':
        debugPrint('[cbct] tap->shown ${_clock.elapsedMilliseconds} ms');
        _hidePosters();
      case 'preview':
        debugPrint('[cbct] tap->preview ${_clock.elapsedMilliseconds} ms');
      case 'full':
        debugPrint('[cbct] tap->full ${_clock.elapsedMilliseconds} ms');
        _hidePosters();
        if (_splitShown['state'] != 'idle') _tellPage(_splitShown);
      case 'implant-library':
        unawaited(_sendLibrary());
      case 'implant-library-save':
        unawaited(_saveLibrary(msg['list']));
      case 'mouth-scans':
        unawaited(_sendMouthScans());
      case 'mouth-scan-open':
        unawaited(_openMouthScan('${msg['fileId'] ?? ''}'));
      case 'split-parts':
        unawaited(_splitParts());
      case 'snapshot':
        final dir = _packDir;
        if (dir != null && mounted) {
          unawaited(
            saveCbctSnapshot(
              context: context,
              ref: ref,
              studyId: widget.studyId,
              packDir: dir,
              file: '${msg['file'] ?? ''}',
              view: '${msg['view'] ?? ''}',
            ),
          );
        }
      case 'mesh':
        final dir = _packDir;
        if (dir != null && mounted) {
          unawaited(
            saveCbctMesh(
              context: context,
              ref: ref,
              studyId: widget.studyId,
              packDir: dir,
              file: '${msg['file'] ?? ''}',
              what: '${msg['what'] ?? ''}',
            ),
          );
        }
      case 'ortho-ceph':
        if (_mayEdit && ref.read(isDentalProvider)) {
          unawaited(_saveAndOpenOrthoCeph(msg));
        }
      case 'fit-teeth':
        unawaited(_fitMouth(msg));
      case 'error':
        debugPrint('[cbct] viewer error: ${msg['message']}');
        _hidePosters();
        if (mounted) {
          setState(
            () =>
                _error = '${msg['message'] ?? 'The 3D viewer hit a problem.'}',
          );
        }
    }
  }

  Future<void> _saveAndOpenOrthoCeph(Map<dynamic, dynamic> msg) async {
    final dir = _packDir;
    if (dir == null || !mounted || !_mayEdit) return;
    final mmPerPx = (msg['mmPerPx'] as num?)?.toDouble() ?? 0;
    final width = (msg['width'] as num?)?.toInt() ?? 0;
    final height = (msg['height'] as num?)?.toInt() ?? 0;
    final created = await saveCbctOrthoCeph(
      context: context,
      ref: ref,
      studyId: widget.studyId,
      packDir: dir,
      file: '${msg['file'] ?? ''}',
      viewKind: '${msg['viewKind'] ?? 'side'}',
      mmPerPx: mmPerPx,
      width: width,
      height: height,
      coverageNote: '${msg['coverageNote'] ?? ''}',
    );
    if (created == null || created.images.isEmpty || !mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      radRoute<void>(
        RadCephScreen(studyId: created.id, imageId: created.images.first.id),
      ),
    );
  }

  /// Posters from an earlier pack of this scan, shown behind the label
  /// while it is rebuilt; null when there are none.
  Widget? _stalePosters() {
    final dir = _status.packDir;
    if (dir == null) return null;
    try {
      final f = File(p.join(dir.path, 'meta.json'));
      if (!f.existsSync()) return null;
      final meta = jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      if (meta['posters'] is! Map || meta['geometry'] is! Map) return null;
      return CbctPosterLayer(
        packDir: dir,
        meta: meta,
        visible: true,
        background: _background,
      );
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    if (!CbctDevice.canOpen3d(context)) {
      return _shell(
        context,
        const RadNotConnected(
          icon: RadIcons.cube,
          title: '3D needs a tablet or computer',
          body:
              'This screen is too small for the 3D viewer. Page through the slices '
              'in the 2D viewer instead.',
        ),
      );
    }
    if (!_started) {
      _started = true;
      _arrived = screenArrived(context);
      unawaited(_load());
    }
    final error = _error;
    if (error != null) {
      return _shell(
        context,
        RadNotConnected(
          icon: RadIcons.cube,
          title: "Can't open the 3D viewer",
          body: error,
        ),
      );
    }
    if (_away && _web == null) return Scaffold(backgroundColor: c.canvas);
    final url = _url;
    if (url == null) {
      final packing =
          _status.state == CbctPackState.packing && _status.progress > 0;
      final pct = (_status.progress * 100).round();
      final stale = _stalePosters();
      return Scaffold(
        backgroundColor: c.canvas,
        body: Stack(
          fit: StackFit.expand,
          children: [
            ?stale,
            Center(
              child: SizedBox(
                width: 240,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      packing
                          ? 'Preparing 3D · once per scan · $pct%'
                          : 'Preparing 3D · once per scan',
                      textAlign: TextAlign.center,
                      style: CruType.callout.tint(c.label2),
                    ),
                    const SizedBox(height: CruSpace.s12),
                    LinearProgressIndicator(
                      minHeight: 2,
                      value: packing ? _status.progress : null,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        backgroundColor: c.canvas,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri.uri(url)),
                initialSettings: InAppWebViewSettings(
                  disableContextMenu: true,
                  isInspectable: kDebugMode,
                  supportZoom: false,
                ),
                // Keep drags and the wheel inside the viewer instead of scrolling.
                gestureRecognizers: {
                  Factory<OneSequenceGestureRecognizer>(
                    EagerGestureRecognizer.new,
                  ),
                },
                onWebViewCreated: (controller) {
                  _web = controller;
                  controller.addJavaScriptHandler(
                    handlerName: 'cbct',
                    callback: _onMessage,
                  );
                },
                onLoadStop: (controller, _) =>
                    reserveWebBarRoom(context, controller),
                onConsoleMessage: kDebugMode
                    ? (_, m) => debugPrint('[cbct web] ${m.message}')
                    : null,
              ),
              if (_packDir != null && _meta != null)
                CbctPosterLayer(
                  packDir: _packDir!,
                  meta: _meta!,
                  visible: !_shown,
                  background: _background,
                ),
              if (MoveToScreenButton.shownIn(context)) _moveToScreen(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _moveToScreen() {
    final studyId = widget.studyId;
    return WebBarButton(
      child: MoveToScreenButton(
        id: 'cbct:$studyId',
        title: _patientName.isEmpty ? '3D scan' : '3D scan: $_patientName',
        size: CruSize.control,
        page: (_) => CbctViewerScreen(studyId: studyId),
        leave: _leaveForScreen,
      ),
    );
  }

  /// A back button plus a message card, with a way into the 2D viewer.
  Widget _shell(BuildContext context, Widget card) {
    final c = context.cru;
    final study = ref.watch(radStudyProvider(widget.studyId)).value;
    return Scaffold(
      backgroundColor: c.canvas,
      body: SafeArea(
        child: Padding(
          padding: CruSpace.mainPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  CruIconButton(
                    icon: CruIcons.chevronLeft,
                    semanticLabel: 'Back',
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                  ),
                  const Spacer(),
                  CruButton(
                    label: 'Read slices in 2D',
                    icon: RadIcons.xray,
                    onPressed: study == null
                        ? null
                        : () => Navigator.of(context).pushReplacement(
                            CruPageRoute<void>(
                              builder: (_) => Theme(
                                data: Theme.of(context),
                                child: RadViewerScreen(
                                  studyId: widget.studyId,
                                  initialStudy: study,
                                ),
                              ),
                            ),
                          ),
                  ),
                ],
              ),
              const SizedBox(height: CruSpace.cardGap),
              card,
            ],
          ),
        ),
      ),
    );
  }
}

/// A CBCT volume: several slices, or one multi-frame file. Compressed files
/// count when they are JPEG 2000 / HTJ2K and this build can decode those.
///
/// Also accepts any CT or MR DICOM series with at least 30 slices (frames)
/// of equal pixel dimensions.
bool radIsVolume(RadStudy s) {
  // --- existing CBCT path ---
  if (s.modality.isVolume) {
    final readable = s.images
        .where((i) => !i.compressed || _decodableCompressed(i))
        .toList();
    return readable.length > 1 ||
        (readable.length == 1 && readable.first.frames > 1);
  }

  // --- CT / MR path: any DICOM series whose per-image modality tag is CT or MR ---
  final dicom = s.images.where((i) => i.kind == RadFileKind.dicom).toList();
  final ctOrMr = dicom.where(
    (i) => i.dicomModality == 'CT' || i.dicomModality == 'MR',
  );
  if (ctOrMr.isEmpty) return false;

  // Count total frames.
  final totalFrames = dicom.fold<int>(
    0,
    (n, i) => n + (i.frames < 1 ? 1 : i.frames),
  );
  if (totalFrames < 30) return false;

  // All images with a known size must share the same dimensions.
  final sized = dicom.where((i) => i.width > 0 && i.height > 0).toList();
  if (sized.length > 1) {
    final w0 = sized.first.width, h0 = sized.first.height;
    if (sized.any((i) => i.width != w0 || i.height != h0)) return false;
  }

  return true;
}

bool _decodableCompressed(RadImageRef i) {
  if (!j2kSupported || i.kind != RadFileKind.dicom) return false;
  final ts = i.transferSyntax;
  return ts.startsWith('1.2.840.10008.1.2.4.9') ||
      ts.startsWith('1.2.840.10008.1.2.4.20');
}
