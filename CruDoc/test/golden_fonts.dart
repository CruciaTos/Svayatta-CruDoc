// The fonts a golden test must load before it renders.
//
// Flutter's test environment ships no fonts, so anything not loaded here
// comes out as a fallback glyph. Geist alone is not enough: the icons are a
// second font, declared by crudoc_shared, and without it every CruIcon
// falls back to whatever the host happens to have. A golden made that way
// bakes in one machine's fallbacks and fails on the next, with a diff that
// is entirely icons and no layout at all.
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

bool _geistLoaded = false;
bool _iconsLoaded = false;

/// Loads the bundled Geist TTFs so text renders with real metrics.
Future<void> loadGeist() async {
  if (_geistLoaded) return;
  final loader = FontLoader('Geist');
  for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
    loader.addFont(rootBundle.load('assets/fonts/Geist/Geist-$w.ttf'));
  }
  await loader.load();
  _geistLoaded = true;
}

/// Loads the Phosphor icon faces.
///
/// The family carries the `packages/<name>/` prefix Flutter gives a font a
/// package declares, which is what the generated [IconData] constants ask
/// for; the asset keeps the `lib/` segment of its declared path.
Future<void> loadIcons() async {
  if (_iconsLoaded) return;
  const faces = {'PhosphorRegular': 'Phosphor', 'PhosphorFill': 'Phosphor-Fill'};
  for (final entry in faces.entries) {
    final loader = FontLoader('packages/crudoc_shared/${entry.key}')
      ..addFont(
        rootBundle.load(
          'packages/crudoc_shared/lib/fonts/phosphor/${entry.value}.ttf',
        ),
      );
    await loader.load();
  }
  _iconsLoaded = true;
}

/// Text and icons together. What every golden test should use.
Future<void> loadGoldenFonts() async {
  await loadGeist();
  await loadIcons();
}
