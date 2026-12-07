/// What the on-device engines share: one page at a time, the turned and
/// enhanced copies, and the short-lived file the native readers open.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:doctor_management_app/features/scan/data/ocr/ocr_images.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_orientation.dart';

/// An [OcrEngine] whose native reader takes a picture file.
abstract class FileOcrEngine implements OcrEngine {
  FileOcrEngine({Future<Directory> Function()? temporaryFolder})
    : _temporaryFolder = temporaryFolder ?? getTemporaryDirectory;

  final Future<Directory> Function() _temporaryFolder;

  /// The end of the queue: reads run one after another, so only one picture
  /// is ever being decoded.
  Future<void> _queue = Future<void>.value();
  var _files = 0;

  /// A leftover older than this was never going to be deleted by its owner.
  static const _stale = Duration(minutes: 5);

  /// One pass over the picture file at [path], [width]×[height] as shown.
  @protected
  Future<OcrPass> recognise(String path, int width, int height);

  /// Lets go of the native reader.
  @protected
  Future<void> release() async {}

  @override
  Future<OcrPage> read(Uint8List jpeg) => _inTurn(() async {
    final size = ocrPageSize(jpeg);
    if (size == null) return OcrPage.empty;
    return readUpright((turns, enhanced) async {
      final picture = turns == 0 && !enhanced
          ? jpeg
          : await compute(prepareOcrPage, (
              jpeg: jpeg,
              turns: turns,
              enhance: enhanced,
            ));
      if (picture == null) return const OcrPass([]);
      final sideways = turns.isOdd;
      return _withFile(
        picture,
        (path) => recognise(
          path,
          sideways ? size.height : size.width,
          sideways ? size.width : size.height,
        ),
      );
    });
  });

  /// Waits for a read in progress before letting go.
  @override
  Future<void> close() => _inTurn(release);

  Future<T> _inTurn<T>(Future<T> Function() job) {
    final result = _queue.then((_) => job());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Runs [use] on [jpeg] written to a temporary file. The file holds patient
  /// data: it is deleted however [use] ends.
  Future<T> _withFile<T>(
    Uint8List jpeg,
    Future<T> Function(String path) use,
  ) async {
    final base = await _temporaryFolder();
    final folder = Directory('${base.path}${Platform.pathSeparator}ocr_pages');
    await folder.create(recursive: true);
    await _sweep(folder);
    final file = File(
      '${folder.path}${Platform.pathSeparator}'
      'page_${DateTime.now().microsecondsSinceEpoch}_${_files++}.jpg',
    );
    try {
      await file.writeAsBytes(jpeg, flush: true);
      return await use(file.path);
    } finally {
      await _delete(file);
    }
  }

  /// Deletes pages left behind when the app was killed in the middle of one.
  Future<void> _sweep(Directory folder) async {
    try {
      final oldest = DateTime.now().subtract(_stale);
      await for (final entry in folder.list()) {
        if (entry is File && (await entry.lastModified()).isBefore(oldest)) {
          await _delete(entry);
        }
      }
    } on FileSystemException catch (e) {
      debugPrint('[Ocr] could not tidy old pages: ${e.osError?.errorCode}');
    }
  }

  Future<void> _delete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } on FileSystemException catch (e) {
      // The next read's sweep tries again.
      debugPrint('[Ocr] could not delete a page: ${e.osError?.errorCode}');
    }
  }
}
