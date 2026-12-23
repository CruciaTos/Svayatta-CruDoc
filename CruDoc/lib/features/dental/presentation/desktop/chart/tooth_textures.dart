import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One tooth's real surface: cheek-side view and biting surface.
class ToothTexture {
  const ToothTexture({
    required this.buccal,
    required this.occlusal,
    ui.Image? crown,
    ui.Image? root,
    this.variant,
    this.margin,
    this.decay = const [],
    this.filling = const [],
  })  : crown = crown ?? buccal,
        root = root ?? buccal;

  final ui.Image buccal;
  final ui.Image occlusal;
  final ui.Image crown;
  final ui.Image root;

  /// What the pictures show instead of a whole tooth: [ToothTextures.fractured],
  /// [ToothTextures.crowned] or [ToothTextures.implanted].
  final String? variant;

  /// Where a prosthetic crown ends at the neck, as shares of the cheek-side
  /// picture: (height, left end, right end).
  final (double, double, double)? margin;

  /// Patches of real decay and filling, laid over the surface they're on.
  final List<ui.Image> decay;
  final List<ui.Image> filling;
}

/// Surface textures for the chart teeth rendered from the 3D tooth model.
/// Decoded once, on first use; listeners hear when they're ready.
class ToothTextures extends ChangeNotifier {
  ToothTextures._();

  static final instance = ToothTextures._();

  final Map<String, ToothTexture> _teeth = {};
  bool _started = false;

  /// Goes up when textures arrive, so painters know to redraw.
  int version = 0;

  static const fractured = 'fractured';
  static const crowned = 'crown';
  static const implanted = 'implant';

  /// The pictures of [tooth]; with a [variant], of it broken, crowned or
  /// replaced. A variant is fetched the first time it's asked for; until it
  /// arrives this gives the whole tooth.
  ToothTexture? of(String tooth, {String? variant}) {
    final n = _rightSide(adultOf(tooth));
    final whole = _teeth[n];
    if (whole == null || variant == null) return whole;
    final key = '$n $variant';
    if (!_pending.containsKey(key)) {
      _pending[key] = _loadVariant(n, variant, whole);
    }
    return _variants[key] ?? whole;
  }

  final Map<String, ToothTexture> _variants = {};
  final Map<String, Future<void>> _pending = {};

  /// Done once every picture asked for so far has arrived.
  Future<void> get settled => Future.wait([..._pending.values]);

  Future<void> _loadVariant(String n, String variant, ToothTexture whole) async {
    final b = await _decode('${n}_m_${variant}_b');
    // An implant carries a crown, so from above it looks like one.
    final o = await _decode(
      '${n}_m_${variant == implanted ? crowned : variant}_o',
    );
    if (b == null || o == null) return;
    _variants['$n $variant'] = ToothTexture(
      buccal: b,
      occlusal: o,
      variant: variant,
      margin: variant == fractured ? null : _crownMargins[n],
      decay: whole.decay,
      filling: whole.filling,
    );
    version++;
    notifyListeners();
  }

  static const Map<String, (double, double, double)> _crownMargins = {
    '11': (0.528, 0.186, 0.853),
    '12': (0.562, 0.163, 0.797),
    '13': (0.6, 0.179, 0.821),
    '14': (0.596, 0.168, 0.771),
    '15': (0.598, 0.147, 0.806),
    '16': (0.601, 0.102, 0.842),
    '17': (0.596, 0.148, 0.883),
    '18': (0.601, 0.137, 0.843),
    '41': (0.444, 0.194, 0.765),
    '42': (0.429, 0.252, 0.838),
    '43': (0.431, 0.174, 0.788),
    '44': (0.396, 0.197, 0.811),
    '45': (0.375, 0.115, 0.777),
    '46': (0.369, 0.078, 0.885),
    '47': (0.372, 0.103, 0.886),
    '48': (0.411, 0.125, 0.869),
  };

  /// The adult tooth whose texture stands in for [tooth] (FDI).
  static String adultOf(String tooth) {
    if (tooth.length != 2) return tooth;
    final q = tooth.codeUnitAt(0) - 48;
    if (q < 5 || q > 8) return tooth;
    final t = tooth.codeUnitAt(1) - 48;
    return '${q - 4}${t >= 4 ? 6 : t}';
  }

  /// Maps left-side teeth (quadrants 2, 3) to the corresponding right-side tooth (quadrants 1, 4).
  static String _rightSide(String tooth) {
    if (tooth.length != 2) return tooth;
    final q = tooth.codeUnitAt(0) - 48;
    final t = tooth[1];
    if (q == 2) return '1$t';
    if (q == 3) return '4$t';
    return tooth;
  }

  Future<void>? _loadFuture;

  /// Starts loading (once). Safe to call from build.
  Future<void> ensureLoaded() {
    if (_started) return _loadFuture ?? Future.value();
    _started = true;
    return _loadFuture = _load();
  }

  Future<void> _load() async {
    Future<List<ui.Image>> patches(String name) async => [
      for (var i = 0; i < 2; i++) ?await _decode('m_${name}_$i'),
    ];
    final decay = await patches('decay');
    final filling = await patches('filling');
    for (final q in const [1, 4]) {
      for (var t = 1; t <= 8; t++) {
        final n = '$q$t';
        final buccal = await _decode('${n}_m_buccal');
        final occlusal = await _decode('${n}_m_occlusal');
        if (buccal != null && occlusal != null) {
          _teeth[n] = ToothTexture(
            buccal: buccal,
            occlusal: occlusal,
            decay: decay,
            filling: filling,
          );
        }
      }
    }
    version++;
    notifyListeners();
  }

  static Future<ui.Image?> _decode(String name) async {
    try {
      final data = await rootBundle.load('assets/images/teeth/$name.webp');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      return frame.image;
    } catch (_) {
      return null;
    }
  }
}
