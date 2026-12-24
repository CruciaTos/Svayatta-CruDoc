import 'package:doctor_management_app/features/files/data/file_types.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Icons the Files screen needs that `CruIcons` doesn't have.
abstract final class FileIcons {
  /// Descending lines with an arrow down: sort order.
  static const sort = CruIconData.glyph(PhosphorIconsRegular.sortDescending);

  static const folder = CruIconData.glyph(PhosphorIconsRegular.folder);

  static const folderPlus = CruIconData.glyph(PhosphorIconsRegular.folderPlus);

  static const image = CruIconData.glyph(PhosphorIconsRegular.image);

  /// A cube: DICOM studies and 3D scans.
  static const scan = CruIconData.glyph(PhosphorIconsRegular.cube);

  static const video = CruIconData.glyph(PhosphorIconsRegular.videoCamera);

  static const audio = CruIconData.glyph(PhosphorIconsRegular.musicNote);

  static const upload = CruIconData.glyph(PhosphorIconsRegular.uploadSimple);

  static const trash = CruIconData.glyph(PhosphorIconsRegular.trash);

  /// Two people (shared folder).
  static const shared = CruIcons.patients;
}

CruIconData fileKindIcon(FileKind kind) => switch (kind) {
  FileKind.image => FileIcons.image,
  FileKind.scan => FileIcons.scan,
  FileKind.video => FileIcons.video,
  FileKind.audio => FileIcons.audio,
  FileKind.pdf || FileKind.document => CruIcons.fileText,
};

/// Its colour, so a page of files can be scanned by kind.
TileTone fileKindTone(FileKind kind) => switch (kind) {
  FileKind.image => TileTone.range,
  FileKind.scan => TileTone.opinion,
  FileKind.video => TileTone.health,
  FileKind.audio => TileTone.treat,
  FileKind.pdf || FileKind.document => TileTone.story,
};

/// Sizes from the Inventory layout the Files screen follows.
abstract final class FilesSize {
  /// List columns: Patient, Folder (or Added by), Added. Name flexes.
  static const double patientColumn = 180;
  static const double folderColumn = 160;
  static const double dateColumn = 92;
  static const double columnGap = 20;

  /// Selection rings: list row and grid tile.
  static const double rowRing = 1.5;
  static const double tileRing = 2;

  /// Grid tiles: a preview above two lines of text.
  static const double tileHeight = 196;
  static const double tilePreview = 112;
  static const double tileRadius = 20;
  static const double tileGap = 14;

  /// Below this width the grid drops a column.
  static const double gridFourColumns = 860;
  static const double gridThreeColumns = 600;

  /// The preview in the panel.
  static const double panelPreview = 180;
}
