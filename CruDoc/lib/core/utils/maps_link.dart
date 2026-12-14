/// Helpers for the one "home address or Maps link" field.
///
/// A doctor can paste whatever Google Maps gave them (a long
/// `google.com/maps/...` URL, a `maps.app.goo.gl/...` share link) into the
/// same box they would type an address in. These tell the two apart and pull
/// a point out of the link when it carries one.
library;

typedef MapsLinkPoint = ({double latitude, double longitude});

final _linkHost = RegExp(
  r'^(?:https?://)?(?:www\.|maps\.|m\.)?'
  r'(?:google\.[a-z.]+/maps|maps\.google\.[a-z.]+|maps\.app\.goo\.gl|goo\.gl/maps|g\.co/kgs)',
  caseSensitive: false,
);

/// True when [text] is a Google Maps link rather than an address.
bool looksLikeMapsLink(String text) {
  final t = text.trim();
  if (t.isEmpty || t.contains(' ')) return false;
  return _linkHost.hasMatch(t);
}

/// [text] as a link that can be opened: with its scheme.
String normalizedMapsLink(String text) {
  final t = text.trim();
  return t.toLowerCase().startsWith('http') ? t : 'https://$t';
}

// The patterns Google Maps writes a point in, most specific first.
final _pointPatterns = <RegExp>[
  RegExp(r'!3d(-?\d{1,3}\.\d+)!4d(-?\d{1,3}\.\d+)'),
  RegExp(r'@(-?\d{1,3}\.\d+),(-?\d{1,3}\.\d+)'),
  RegExp(
    r'[?&](?:q|query|ll|sll|destination|center)=(-?\d{1,3}\.\d+)(?:,|%2C)(-?\d{1,3}\.\d+)',
    caseSensitive: false,
  ),
];

/// The point a Maps link names, or null when it names none (a short
/// `maps.app.goo.gl` link only says where once it is opened).
MapsLinkPoint? pointFromMapsLink(String text) {
  final t = text.trim();
  if (!looksLikeMapsLink(t)) return null;
  for (final pattern in _pointPatterns) {
    final m = pattern.firstMatch(t);
    if (m == null) continue;
    final lat = double.tryParse(m.group(1)!);
    final lng = double.tryParse(m.group(2)!);
    if (lat == null || lng == null) continue;
    if (lat.abs() > 90 || lng.abs() > 180) continue;
    return (latitude: lat, longitude: lng);
  }
  return null;
}

/// A link that opens Google Maps at a point.
String mapsLinkForPoint(double latitude, double longitude) =>
    'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude';
