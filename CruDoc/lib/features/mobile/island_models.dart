/// A phone's top cutout in logical pixels. [left] is null when it is centred.
typedef IslandModelCutout = ({
  double? left,
  double top,
  double width,
  double height,
});

IslandModelCutout _notch(double width, double height) =>
    (left: null, top: 0, width: width, height: height);

IslandModelCutout _island(double top) =>
    (left: null, top: top, width: 126, height: 37);

/// Cutouts by phone model (`DisplayCorners.model`), used in place of whatever
/// the system says.
///
/// iOS says nothing about its cutouts, so iPhones are listed here. The sizes
/// are published measurements, not Apple's, and not yet checked on devices;
/// an unlisted iPhone is judged by its safe area.
///
/// Android reports its own cutouts, so a phone only goes here when it reports
/// them wrongly: the key is "manufacturer model".
final Map<String, IslandModelCutout> islandModels = {
  // X, XS, XS Max, 11 Pro, 11 Pro Max
  for (final id in [
    'iPhone10,3',
    'iPhone10,6',
    'iPhone11,2',
    'iPhone11,4',
    'iPhone11,6',
    'iPhone12,3',
    'iPhone12,5',
  ])
    id: _notch(209, 30),
  // XR, 11
  for (final id in ['iPhone11,8', 'iPhone12,1']) id: _notch(230, 33),
  // 12 mini
  'iPhone13,1': _notch(226, 34),
  // 12, 12 Pro, 12 Pro Max
  for (final id in ['iPhone13,2', 'iPhone13,3', 'iPhone13,4'])
    id: _notch(210, 32),
  // 13 mini
  'iPhone14,4': _notch(175, 37),
  // 13, 13 Pro, 13 Pro Max, 14, 14 Plus, 16e
  for (final id in [
    'iPhone14,5',
    'iPhone14,2',
    'iPhone14,3',
    'iPhone14,7',
    'iPhone14,8',
    'iPhone17,5',
  ])
    id: _notch(162, 33),
  // 14 Pro, 14 Pro Max, 15, 15 Plus, 15 Pro, 15 Pro Max, 16, 16 Plus
  for (final id in [
    'iPhone15,2',
    'iPhone15,3',
    'iPhone15,4',
    'iPhone15,5',
    'iPhone16,1',
    'iPhone16,2',
    'iPhone17,3',
    'iPhone17,4',
  ])
    id: _island(11),
  // 16 Pro, 16 Pro Max, 17, 17 Pro, 17 Pro Max
  for (final id in [
    'iPhone17,1',
    'iPhone17,2',
    'iPhone18,1',
    'iPhone18,2',
    'iPhone18,3',
  ])
    id: _island(14),
  // Air
  'iPhone18,4': _island(20),
};
