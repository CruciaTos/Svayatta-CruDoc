import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/utils/lifecycle_timer.dart';
import 'package:doctor_management_app/features/devices/twain_helper.dart';

/// State of the RVG intraoral sensor hardware.
enum RvgState {
  idle,
  arming,
  armed,
  exposed,
  transferring,
  done,
  error;

  bool get isArmed => this == RvgState.armed;
  bool get isCapturing =>
      this == RvgState.arming ||
      this == RvgState.armed ||
      this == RvgState.exposed ||
      this == RvgState.transferring;
}

/// Metadata about a detected sensor device.
class RvgDevice {
  const RvgDevice({required this.name, this.isSimulator = false, this.source});

  final String name;
  final bool isSimulator;

  /// The installed driver behind it; null for the simulator.
  final TwainSource? source;

  @override
  String toString() => name;
}

/// Status snapshot returned during polling or stream updates.
class RvgStatus {
  const RvgStatus({
    required this.state,
    required this.message,
    this.elapsed = 0,
    this.device = '',
    this.tooth = 36,
    this.hasImage = false,
    this.error,
  });

  final RvgState state;
  final String message;
  final int elapsed;
  final String device;
  final int tooth;
  final bool hasImage;
  final String? error;
}

/// The completed dental radiograph acquired from the sensor.
class RvgCaptureResult {
  const RvgCaptureResult({
    required this.imageBytes,
    required this.width,
    required this.height,
    required this.tooth,
    required this.device,
    required this.capturedAt,
    this.files = const [],
  });

  final Uint8List imageBytes;
  final int width;
  final int height;
  final int tooth;
  final String device;
  final DateTime capturedAt;

  /// Where a real sensor's pictures wait until they are saved on a patient,
  /// this one first. Empty for the simulator.
  final List<File> files;

  /// Call once the picture is saved, or thrown away on purpose.
  void discardFiles() {
    for (final f in files) {
      try {
        f.deleteSync();
      } catch (_) {}
    }
  }
}

/// Takes X-rays from the sensors installed on this PC (through
/// [TwainHelper]), or from the simulator used for testing.
///
/// The two never mix: a real sensor that fails gives an error, never the
/// simulator's drawn picture.
class RvgSensorService {
  RvgSensorService({
    String baseUrl = 'http://127.0.0.1:8766',
    http.Client? httpClient,
    TwainHelper? twain,
  }) : _baseUrl = baseUrl,
       _http = httpClient ?? http.Client(),
       _twain = twain ?? TwainHelper.instance;

  static RvgSensorService instance = RvgSensorService();

  final String _baseUrl;
  final http.Client _http;
  final TwainHelper _twain;
  TwainCapture? _capture;
  RvgCaptureResult? _captured;

  final _statusController = StreamController<RvgStatus>.broadcast();
  Stream<RvgStatus> get statusStream => _statusController.stream;

  LifecyclePeriodicTimer? _pollTimer;
  bool _isPolling = false;
  RvgState _lastState = RvgState.idle;

  /// Check if the local TWAIN bridge server is responding.
  Future<bool> isBridgeRunning() async {
    try {
      final res = await _http
          .get(Uri.parse('$_baseUrl/health'))
          .timeout(const Duration(milliseconds: 600));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// Attempts to automatically start the background Python sensor bridge if offline.
  Future<bool> ensureBridgeRunning() async {
    if (await isBridgeRunning()) return true;

    try {
      // Look for tool/sensor_bridge/server.py
      final candidates = [
        File('tool/sensor_bridge/server.py'),
        File('CruDoc/tool/sensor_bridge/server.py'),
      ];
      File? script;
      for (final c in candidates) {
        if (c.existsSync()) {
          script = c;
          break;
        }
      }

      if (script != null) {
        debugPrint(
          '[RvgSensorService] Launching background sensor bridge: ${script.path}',
        );
        Process.start('python', [script.path], mode: ProcessStartMode.detached);
        // Give it a brief moment to bind port 8766
        for (var i = 0; i < 6; i++) {
          await Future.delayed(const Duration(milliseconds: 300));
          if (await isBridgeRunning()) return true;
        }
      }
    } catch (e) {
      debugPrint('[RvgSensorService] Auto-start failed: $e');
    }
    return false;
  }

  static const simulator = RvgDevice(
    name: 'Virtual Dental RVG Simulator (Vatech/Carestream)',
    isSimulator: true,
  );

  /// The sensors and scanners installed on this PC, then the simulator.
  Future<List<RvgDevice>> listDevices() async => [
    for (final s in await _twain.list()) RvgDevice(name: s.name, source: s),
    simulator,
  ];

  static const _lastDeviceKey = 'rvg_last_device';

  /// The one used last on this PC, else the first real one.
  Future<RvgDevice> preferred(List<RvgDevice> devices) async {
    String? last;
    try {
      last = (await SharedPreferences.getInstance()).getString(_lastDeviceKey);
    } catch (_) {}
    return devices.where((d) => d.name == last).firstOrNull ?? devices.first;
  }

  Future<void> _remember(RvgDevice device) async {
    try {
      await (await SharedPreferences.getInstance()).setString(
        _lastDeviceKey,
        device.name,
      );
    } catch (_) {}
  }

  /// Arms the sensor to listen for X-ray exposure on a specific tooth.
  Future<bool> armSensor({
    required RvgDevice device,
    required int toothNumber,
    String patientId = '',
    String patientName = '',
  }) async {
    final deviceName = device.name;
    _captured = null;
    if (!device.isSimulator) return _armReal(device, toothNumber);
    _startPolling();

    if (await isBridgeRunning()) {
      try {
        final res = await _http.post(
          Uri.parse('$_baseUrl/arm'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'device': deviceName,
            'tooth': toothNumber,
            'patientId': patientId,
            'patientName': patientName,
          }),
        );
        return res.statusCode == 200;
      } catch (e) {
        debugPrint('[RvgSensorService] Bridge arm request failed: $e');
      }
    }

    // Pure Dart simulation fallback if bridge is offline
    _runInternalSimulation(deviceName, toothNumber, patientName);
    return true;
  }

  Future<bool> _armReal(RvgDevice device, int tooth) async {
    void say(RvgState state, String message) => _emitStatus(
      RvgStatus(
        state: state,
        message: message,
        device: device.name,
        tooth: tooth,
        hasImage: state == RvgState.done,
      ),
    );
    if (_capture != null) {
      say(
        RvgState.error,
        'The sensor is still closing. Try again in a moment.',
      );
      return false;
    }
    final source = device.source;
    if (source == null) {
      say(RvgState.error, 'This sensor isn\'t installed on this PC.');
      return false;
    }
    unawaited(_remember(device));
    say(RvgState.arming, 'Opening ${device.name}…');
    final TwainCapture capture;
    try {
      capture = _capture = await _twain.capture(source);
    } catch (e) {
      debugPrint('[RvgSensorService] starting the helper: $e');
      say(RvgState.error, 'The sensor couldn\'t be started. Try again.');
      return false;
    }
    final sub = capture.stages.listen((stage) {
      switch (stage) {
        case TwainStage.opening:
          break;
        case TwainStage.waiting:
          say(RvgState.armed, 'Waiting for the X-ray');
        case TwainStage.receiving:
          say(RvgState.transferring, 'Receiving the X-ray…');
      }
    });
    unawaited(() async {
      final r = await capture.result;
      await sub.cancel();
      if (_capture == capture) _capture = null;
      if (r.files.isEmpty) {
        r.cancelled
            ? say(RvgState.idle, 'Cancelled. No X-ray was taken.')
            : say(RvgState.error, r.error!);
        return;
      }
      try {
        final bytes = await r.files.first.readAsBytes();
        final info = img.PngDecoder().startDecode(bytes);
        _captured = RvgCaptureResult(
          imageBytes: bytes,
          width: info?.width ?? 0,
          height: info?.height ?? 0,
          tooth: tooth,
          device: device.name,
          capturedAt: DateTime.now(),
          files: r.files,
        );
        say(RvgState.done, 'X-ray received.');
      } catch (e) {
        debugPrint('[RvgSensorService] reading the X-ray: $e');
        say(
          RvgState.error,
          'The X-ray was taken but couldn\'t be opened. It is kept in '
          '${r.files.first.parent.path}.',
        );
      }
    }());
    return true;
  }

  /// Disarms / cancels the sensor acquisition safely.
  Future<void> disarm() async {
    final real = _capture;
    if (real != null) {
      // The driver has the last word: an X-ray already taken still arrives.
      real.cancel();
      return;
    }
    _stopPolling();
    try {
      if (await isBridgeRunning()) {
        await _http.post(Uri.parse('$_baseUrl/disarm'));
      }
    } catch (_) {}

    _emitStatus(
      const RvgStatus(state: RvgState.idle, message: 'Sensor disarmed.'),
    );
  }

  /// Manually triggers exposure (useful for testing or foot-pedal simulation).
  Future<void> triggerExposure() async {
    try {
      if (await isBridgeRunning()) {
        await _http.post(Uri.parse('$_baseUrl/trigger'));
      }
    } catch (_) {}
  }

  /// Fetches the latest acquired radiograph bytes.
  Future<RvgCaptureResult?> fetchLatestImage({
    required int toothNumber,
    required RvgDevice device,
  }) async {
    if (!device.isSimulator) return _captured;
    final deviceName = device.name;
    try {
      if (await isBridgeRunning()) {
        final res = await _http.get(Uri.parse('$_baseUrl/image/latest'));
        if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
          final bytes = res.bodyBytes;
          final decoded = img.decodeImage(bytes);
          return RvgCaptureResult(
            imageBytes: bytes,
            width: decoded?.width ?? 1200,
            height: decoded?.height ?? 1600,
            tooth: toothNumber,
            device: deviceName,
            capturedAt: DateTime.now(),
          );
        }
      }
    } catch (e) {
      debugPrint('[RvgSensorService] Fetch image error: $e');
    }

    // Fallback: Generate an authentic periapical radiograph directly in Dart
    final fallbackBytes = _synthesizeDartRadiograph(toothNumber);
    return RvgCaptureResult(
      imageBytes: fallbackBytes,
      width: 1200,
      height: 1600,
      tooth: toothNumber,
      device: deviceName,
      capturedAt: DateTime.now(),
    );
  }

  // ──────────────────────── Polling & State Management ──────────────────────

  void _startPolling() {
    _pollTimer?.cancel();
    _isPolling = true;
    _pollTimer = LifecyclePeriodicTimer(const Duration(milliseconds: 300), (
      _,
    ) async {
      if (!_isPolling) return;
      try {
        final res = await _http
            .get(Uri.parse('$_baseUrl/status'))
            .timeout(const Duration(milliseconds: 500));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final stateStr = data['state'] as String? ?? 'idle';
          final state = RvgState.values.firstWhere(
            (s) => s.name == stateStr,
            orElse: () => RvgState.idle,
          );
          final status = RvgStatus(
            state: state,
            message: data['message'] as String? ?? '',
            elapsed: data['elapsed'] as int? ?? 0,
            device: data['device'] as String? ?? '',
            tooth: data['tooth'] as int? ?? 36,
            hasImage: data['has_image'] as bool? ?? false,
          );
          _emitStatus(status);

          if (state == RvgState.done || state == RvgState.error) {
            _stopPolling();
          }
        }
      } catch (_) {}
    });
  }

  void _stopPolling() {
    _isPolling = false;
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  void _emitStatus(RvgStatus status) {
    _lastState = status.state;
    if (!_statusController.isClosed) {
      _statusController.add(status);
    }
  }

  // ──────────────────────── Internal Dart Simulation ────────────────────────

  void _runInternalSimulation(String device, int tooth, String patient) async {
    _emitStatus(
      RvgStatus(
        state: RvgState.arming,
        message: 'Connecting to $device...',
        device: device,
        tooth: tooth,
      ),
    );

    await Future.delayed(const Duration(milliseconds: 800));
    _emitStatus(
      RvgStatus(
        state: RvgState.armed,
        message: 'Sensor armed. Waiting for X-ray exposure...',
        device: device,
        tooth: tooth,
      ),
    );

    // Wait 3.5 seconds to simulate placing positioner and firing tube
    for (var i = 1; i <= 4; i++) {
      await Future.delayed(const Duration(milliseconds: 800));
      if (_lastState != RvgState.armed) return;
      _emitStatus(
        RvgStatus(
          state: RvgState.armed,
          message: 'Sensor armed. Waiting for X-ray exposure... (${4 - i}s)',
          elapsed: i,
          device: device,
          tooth: tooth,
        ),
      );
    }

    _emitStatus(
      RvgStatus(
        state: RvgState.exposed,
        message: 'X-ray radiation pulse detected!',
        device: device,
        tooth: tooth,
      ),
    );

    await Future.delayed(const Duration(milliseconds: 800));
    _emitStatus(
      RvgStatus(
        state: RvgState.transferring,
        message: 'Processing sensor calibration & 16-bit DIB transfer...',
        device: device,
        tooth: tooth,
      ),
    );

    await Future.delayed(const Duration(milliseconds: 600));
    _emitStatus(
      RvgStatus(
        state: RvgState.done,
        message: 'Radiograph acquired successfully.',
        hasImage: true,
        device: device,
        tooth: tooth,
      ),
    );
  }

  /// Synthesizes a valid PNG radiograph purely in Dart without external tools.
  Uint8List _synthesizeDartRadiograph(int toothNumber) {
    const width = 1200;
    const height = 1600;
    final image = img.Image(width: width, height: height);

    // Dark background with bone trabecular texture
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        final noise = (x * 7 + y * 13) % 25;
        image.setPixelRgb(x, y, 25 + noise, 25 + noise, 25 + noise);
      }
    }

    // Tooth anatomy (enamel, dentin, pulp)
    final centerX = width ~/ 2;
    final isLower = toothNumber > 30;
    final crownY = isLower ? height ~/ 3 : (height * 2) ~/ 3;

    // Outer enamel crown
    img.fillCircle(
      image,
      x: centerX,
      y: crownY,
      radius: 180,
      color: img.ColorRgb8(230, 230, 230),
    );
    // Dentin
    img.fillCircle(
      image,
      x: centerX,
      y: crownY,
      radius: 140,
      color: img.ColorRgb8(175, 175, 175),
    );
    // Pulp chamber
    img.fillCircle(
      image,
      x: centerX,
      y: crownY,
      radius: 45,
      color: img.ColorRgb8(45, 45, 45),
    );

    // Root canal
    final rootDir = isLower ? 1 : -1;
    for (var dy = 0; dy < 600; dy++) {
      final y = crownY + (dy * rootDir);
      if (y >= 0 && y < height) {
        final w = (100 - (dy * 0.12)).clamp(20, 100).toInt();
        for (var x = centerX - w; x <= centerX + w; x++) {
          if (x >= 0 && x < width) {
            image.setPixelRgb(x, y, 170, 170, 170);
          }
        }
        // Canal
        for (var cx = centerX - 6; cx <= centerX + 6; cx++) {
          if (cx >= 0 && cx < width) {
            image.setPixelRgb(cx, y, 40, 40, 40);
          }
        }
      }
    }

    return Uint8List.fromList(img.encodePng(image));
  }
}
