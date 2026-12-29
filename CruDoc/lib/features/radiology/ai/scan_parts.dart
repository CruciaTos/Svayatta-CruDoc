// One 3D scan split into its parts by our own AI: the packed volume is sent
// gzipped, the STLs come back into the pack folder, and `parts.json` is
// written last, so the viewer never sees half a set.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/cbct/cbct_server.dart';

enum ScanSplitStage { sending, splitting }

/// The dentist closed the scan while it was being split.
class ScanSplitCancelled extends XrayNotSent {
  const ScanSplitCancelled() : super('Stopped.');
}

const _bad = XrayNotSent("The AI sent something this app can't use.");
const _groups = {'jaw', 'tooth', 'nerve', 'sinus', 'airway'};
const _maxParts = 128;
const _maxPart = 150 * 1024 * 1024;
const _maxAll = 400 * 1024 * 1024;

/// How the viewer makes a split; tests give one that talks to a fake server.
final scanSplitProvider =
    Provider<ScanSplit Function(Directory, Map<String, dynamic>)>(
      (ref) => ScanSplit.new,
    );

class ScanSplit {
  ScanSplit(
    this.pack,
    this.meta, {
    XrayAiServer? server,
    this.every = const Duration(seconds: 3),
    this.atMost = const Duration(minutes: 15),
  }) : _server = server ?? XrayAiServer();

  /// The study's pack folder, and its `meta.json`.
  final Directory pack;
  final Map<String, dynamic> meta;
  final XrayAiServer _server;

  /// How long between the first two looks at the job, and the longest wait.
  final Duration every;
  final Duration atMost;

  final _stop = Completer<void>();

  /// Stops as soon as it can; the job is then taken off the server.
  void cancel() {
    if (!_stop.isCompleted) _stop.complete();
  }

  void _check() {
    if (_stop.isCompleted) throw const ScanSplitCancelled();
  }

  /// [onStage] gets how much has been sent (0..1) while sending, once that is
  /// known. Throws [XrayNotSent] with words for the dentist.
  Future<void> run(
    void Function(ScanSplitStage stage, double? sent) onStage,
  ) async {
    await _sweep();
    final run = DateTime.now().microsecondsSinceEpoch;
    final upload = File(p.join(pack.path, 'upload.$run.tmp'));
    final fetched = <File>[];
    String? job;
    try {
      onStage(ScanSplitStage.sending, null);
      final geometry = await _geometry();
      await _compress(upload);
      job = await _server.startParts(
        upload,
        geometry,
        onSent: (f) => onStage(ScanSplitStage.sending, f),
        check: _check,
      );
      _check();
      await upload.delete();
      onStage(ScanSplitStage.splitting, null);
      final (found, absent) = await _wait(job);
      final parts = _checked(found);
      final missing = [
        if (absent is List)
          for (final n in absent.take(_maxParts))
            if (n is String && n.trim().isNotEmpty && n.length <= 60) n.trim(),
      ];

      var all = 0;
      for (final part in parts) {
        final tmp = File(p.join(pack.path, '${part['file']}.$run.tmp'));
        fetched.add(tmp);
        all += await _server.partFile(
          job,
          part['file']!,
          tmp,
          maxBytes: math.min(_maxPart, _maxAll - all),
          check: _check,
        );
        if (!await _wholeStl(tmp)) throw _bad;
      }
      _check();
      for (var i = 0; i < parts.length; i++) {
        await fetched[i].rename(p.join(pack.path, parts[i]['file']));
      }
      final list = File(p.join(pack.path, 'parts.json.$run.tmp'));
      fetched.add(list);
      await list.writeAsString(
        jsonEncode({
          'parts': parts,
          if (missing.isNotEmpty) 'missing': missing,
        }),
        flush: true,
      );
      await list.rename(p.join(pack.path, 'parts.json'));
    } on Object {
      // Closing the viewer can surface as a broken connection.
      _check();
      rethrow;
    } finally {
      for (final f in [upload, ...fetched]) {
        try {
          if (await f.exists()) await f.delete();
        } on FileSystemException {
          // A leftover .tmp is never read.
        }
      }
      if (job != null) {
        try {
          await _server.deleteParts(job);
        } on Object {
          // The server clears old jobs itself.
        }
      }
      _server.close();
    }
  }

  /// What a split leaves when the app is killed during it: copies of the scan
  /// and half-fetched parts. Nothing reads them.
  static final _leftover = RegExp(
    r'^(upload|parts\.json|part_[a-z0-9_]{1,40}\.stl)\.\d+\.tmp$',
  );

  Future<void> _sweep() async {
    try {
      await for (final f in pack.list()) {
        if (f is File && _leftover.hasMatch(p.basename(f.path))) {
          await f.delete();
        }
      }
    } on FileSystemException {
      // Left for the next time.
    }
  }

  /// Where the voxels sit in the patient; throws when the pack is not whole.
  Future<Map<String, Object?>> _geometry() async {
    final g = meta['geometry'] as Map<String, dynamic>;
    final dims = (g['dims'] as List).cast<num>();
    final voxels = File(p.join(pack.path, 'full.i16'));
    if (!await voxels.exists() ||
        await voxels.length() != dims[0] * dims[1] * dims[2] * 2) {
      throw const XrayNotSent(
        'The prepared scan is incomplete. Close it and open it again.',
      );
    }
    // Stored value = real value - valueOffset.
    final offset = (meta['values'] as Map?)?['valueOffset'] as num? ?? 0;
    return {
      for (final k in const ['dims', 'spacing', 'origin', 'direction']) k: g[k],
      if (offset != 0) 'valueOffset': offset,
    };
  }

  /// Gzips the volume onto disk a piece at a time, so it is never in memory
  /// twice and the upload's length is known.
  Future<void> _compress(File to) async {
    final sink = to.openWrite();
    try {
      await sink.addStream(
        File(p.join(pack.path, 'full.i16'))
            .openRead()
            .map((chunk) {
              _check();
              return chunk;
            })
            .transform(GZipCodec(level: 1).encoder),
      );
    } finally {
      await sink.close();
    }
  }

  Future<(Object? parts, Object? missing)> _wait(String job) async {
    final clock = Stopwatch()..start();
    var wait = every;
    var misses = 0;
    while (true) {
      await Future.any([Future<void>.delayed(wait), _stop.future]);
      _check();
      try {
        final (state, parts, missing) = await _server.partsJob(job);
        misses = 0;
        if (state == 'done') return (parts, missing);
        if (state == 'failed') {
          throw const XrayNotSent('The AI could not split this scan.');
        }
        if (state != 'waiting' && state != 'working') throw _bad;
      } on XrayAiException catch (e) {
        // A short break in the line is not the end of the job.
        final passing =
            e.status == 0 ||
            e.status == 429 ||
            e.status >= 500 && e.status != 501;
        if (!passing || ++misses >= 5) rethrow;
      }
      if (clock.elapsed >= atMost) {
        throw const XrayNotSent('Splitting took too long. Try again later.');
      }
      final next = wait * 1.25;
      wait = next > every * 4 ? every * 4 : next;
    }
  }

  /// The server's list, with nothing taken on trust: the file names become
  /// paths on this device.
  List<Map<String, String>> _checked(Object? raw) {
    if (raw is! List) throw _bad;
    if (raw.isEmpty) {
      throw const XrayNotSent('The AI found no parts in this scan.');
    }
    if (raw.length > _maxParts) throw _bad;
    final files = <String>{};
    final ids = <String>{};
    return [
      for (final part in raw)
        if (part case {
          'id': final String id,
          'name': final String name,
          'group': final String group,
          'file': final String file,
        }
            when CbctServer.partName.hasMatch(file) &&
                files.add(file) &&
                id.isNotEmpty &&
                id.length <= 60 &&
                ids.add(id) &&
                name.trim().isNotEmpty &&
                name.length <= 60 &&
                _groups.contains(group))
          {'id': id, 'name': name.trim(), 'group': group, 'file': file}
        else
          throw _bad,
    ];
  }

  /// A binary STL exactly as long as its triangle count says.
  static Future<bool> _wholeStl(File f) async {
    final length = await f.length();
    if (length < 84 + 50) return false;
    final r = await f.open();
    try {
      await r.setPosition(80);
      final count = ByteData.sublistView(
        await r.read(4),
      ).getUint32(0, Endian.little);
      return length == 84 + 50 * count;
    } finally {
      await r.close();
    }
  }
}
