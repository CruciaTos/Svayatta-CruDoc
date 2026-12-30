// The app side of our own AI server, against a fake one on this computer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/ai/scan_parts.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/data/radiology_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

/// A binary STL of [triangles] empty triangles.
Uint8List stl(int triangles) {
  final b = Uint8List(84 + 50 * triangles);
  ByteData.sublistView(b).setUint32(80, triangles, Endian.little);
  return b;
}

/// The server of the contract, saying what a test tells it to.
class Fake {
  late final HttpServer http;
  final asked = <String>[];
  final auth = <String?>[];
  int refuse = 0; // answer POST /v1/parts with this status
  List<Object?> missing = [];
  List<String> states = ['waiting', 'working', 'done'];
  List<Map<String, Object?>> parts = [
    {'id': 't36', 'name': 'Tooth 36', 'group': 'tooth', 'file': 'part_t36.stl'},
    {'id': 'jaw', 'name': 'Lower jaw', 'group': 'jaw', 'file': 'part_jaw.stl'},
  ];
  Uint8List part = stl(2);
  Uint8List? voxels;
  Map<String, dynamic>? geometry;
  int length = 0;
  void Function(String path)? onAsk;

  static Future<Fake> start() async {
    final f = Fake();
    f.http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    f.http.listen((r) async {
      // A test that hangs up halfway is fine.
      try {
        await f._answer(r);
      } on Object {
        // Gone.
      }
    });
    return f;
  }

  String get url => 'http://127.0.0.1:${http.port}';

  Future<void> _answer(HttpRequest r) async {
    final path = r.uri.path;
    asked.add('${r.method} $path');
    auth.add(r.headers.value('authorization'));
    onAsk?.call('${r.method} $path');
    final body = await r.fold<List<int>>([], (a, b) => a..addAll(b));
    final res = r.response;
    void json(Object o, [int status = 200]) {
      res.statusCode = status;
      res.headers.contentType = ContentType.json;
      res.write(jsonEncode(o));
    }

    if (r.method == 'POST' && path == '/v1/parts') {
      if (refuse != 0) {
        json({'error': 'not ready'}, refuse);
      } else {
        length = r.contentLength;
        voxels = Uint8List.fromList(gzip.decode(body));
        geometry =
            jsonDecode(r.headers.value('x-geometry')!) as Map<String, dynamic>;
        json({'job': 'job-1'}, 202);
      }
    } else if (r.method == 'GET' && path == '/v1/parts/job-1') {
      final state = states.length > 1 ? states.removeAt(0) : states.first;
      json({
        'state': state,
        if (state == 'done') ...{'parts': parts, 'missing': missing},
      });
    } else if (r.method == 'GET' && path.startsWith('/v1/parts/job-1/')) {
      res.add(part);
    } else if (r.method == 'DELETE' && path == '/v1/parts/job-1') {
      res.statusCode = 204;
    } else {
      res.statusCode = 404;
    }
    await res.close();
  }
}

void main() {
  late Directory pack;
  late Fake fake;
  final meta = <String, dynamic>{
    'values': {'valueOffset': 0},
    'geometry': {
      'dims': [40, 40, 40],
      'spacing': [0.4, 0.4, 0.4],
      'origin': [0, 0, 0],
      'direction': [1, 0, 0, 0, 1, 0, 0, 0, 1],
    },
  };
  final voxels = Uint8List.fromList(
    List.generate(40 * 40 * 40 * 2, (i) => (i * 7 + i ~/ 251) % 256),
  );

  setUp(() async {
    pack = Directory.systemTemp.createTempSync('scan_parts_test');
    File(p.join(pack.path, 'full.i16')).writeAsBytesSync(voxels);
    fake = await Fake.start();
  });

  tearDown(() async {
    await fake.http.close(force: true);
    pack.deleteSync(recursive: true);
  });

  ScanSplit split() => ScanSplit(
    pack,
    meta,
    server: XrayAiServer(url: fake.url, token: () async => 'tok'),
    every: const Duration(milliseconds: 5),
  );

  List<String> files() => [for (final f in pack.listSync()) p.basename(f.path)]
    ..sort();

  Matcher says(String words) =>
      throwsA(isA<XrayNotSent>().having((e) => e.message, 'message', contains(words)));

  test('sends the whole scan, brings the parts back and cleans up', () async {
    final sent = <double>[];
    final stages = <ScanSplitStage>{};
    await split().run((stage, f) {
      stages.add(stage);
      if (f != null) sent.add(f);
    });
    expect(fake.voxels, voxels);
    expect(fake.length, greaterThan(0), reason: 'a length, not chunks');
    expect(fake.geometry, meta['geometry']);
    expect(fake.auth.toSet(), {'Bearer tok'});
    expect(stages, ScanSplitStage.values.toSet());
    expect(sent.last, 1);
    expect(fake.asked.last, 'DELETE /v1/parts/job-1');
    expect(files(), ['full.i16', 'part_jaw.stl', 'part_t36.stl', 'parts.json']);
    final list = jsonDecode(
      File(p.join(pack.path, 'parts.json')).readAsStringSync(),
    ) as Map;
    expect((list['parts'] as List).map((e) => (e as Map)['file']), [
      'part_t36.stl',
      'part_jaw.stl',
    ]);
  });

  test('what was looked for and not found is kept', () async {
    fake
      ..states = ['done']
      ..missing = ['Nerve canals', 7, ''];
    await split().run((_, _) {});
    final list = jsonDecode(
      File(p.join(pack.path, 'parts.json')).readAsStringSync(),
    ) as Map;
    expect(list['missing'], ['Nerve canals']);
  });

  test('what a killed app left is deleted when the next split starts', () async {
    for (final n in [
      'upload.17.tmp',
      'part_jaw.stl.17.tmp',
      'parts.json.17.tmp',
      'state.json.tmp', // the viewer's own, perhaps being written now
    ]) {
      File(p.join(pack.path, n)).writeAsBytesSync([1]);
    }
    fake.refuse = 501;
    await expectLater(split().run((_, _) {}), says('not ready'));
    expect(files(), ['full.i16', 'state.json.tmp']);
  });

  test('a value offset is told to the server', () async {
    await ScanSplit(
      pack,
      {
        ...meta,
        'values': {'valueOffset': -1000},
      },
      server: XrayAiServer(url: fake.url, token: () async => 'tok'),
      every: const Duration(milliseconds: 5),
    ).run((_, _) {});
    expect(fake.geometry!['valueOffset'], -1000);
  });

  test('refusals are said in words and leave nothing behind', () async {
    fake.refuse = 501;
    await expectLater(
      split().run((_, _) {}),
      says('The 3D scan AI is not ready yet.'),
    );
    expect(files(), ['full.i16']);

    fake
      ..refuse = 0
      ..states = ['failed'];
    await expectLater(split().run((_, _) {}), says('could not split'));
    expect(fake.asked.last, 'DELETE /v1/parts/job-1');
    expect(files(), ['full.i16']);
  });

  test('names and paths from the server are not taken on trust', () async {
    for (final file in [
      '../part_x.stl',
      'part_x.stl/../../x',
      r'..\part_x.stl',
      'part_X.stl',
      'meta.json',
      'part_${'a' * 41}.stl',
    ]) {
      fake
        ..states = ['done']
        ..parts = [
          {'id': 'x', 'name': 'X', 'group': 'jaw', 'file': file},
        ];
      await expectLater(split().run((_, _) {}), says("can't use"), reason: file);
      expect(files(), ['full.i16']);
    }
    fake.parts = [
      {'id': 'x', 'name': 'X', 'group': 'jaw', 'file': 'part_x.stl'},
      {'id': 'y', 'name': 'Y', 'group': 'jaw', 'file': 'part_x.stl'},
    ];
    await expectLater(split().run((_, _) {}), says("can't use"));
    fake.parts = [];
    await expectLater(split().run((_, _) {}), says('found no parts'));
    expect(
      fake.asked.where((a) => a.startsWith('GET /v1/parts/job-1/')),
      isEmpty,
    );
  });

  test('half a file: nothing is kept', () async {
    fake
      ..states = ['done']
      ..part = Uint8List.sublistView(stl(4), 0, 150);
    await expectLater(split().run((_, _) {}), says("can't use"));
    expect(files(), ['full.i16']);
    expect(fake.asked.last, 'DELETE /v1/parts/job-1');
  });

  test('a pack that is not whole is not sent', () async {
    File(p.join(pack.path, 'full.i16')).writeAsBytesSync([1, 2]);
    await expectLater(split().run((_, _) {}), says('incomplete'));
    expect(fake.asked, isEmpty);
  });

  test('viewer closed while waiting: stops and takes the job away', () async {
    fake.states = ['working'];
    final s = split();
    fake.onAsk = (path) {
      if (path == 'GET /v1/parts/job-1') s.cancel();
    };
    await expectLater(
      s.run((_, _) {}),
      throwsA(isA<ScanSplitCancelled>()),
    );
    expect(fake.asked.last, 'DELETE /v1/parts/job-1');
    expect(files(), ['full.i16']);
  });

  test('viewer closed while the parts come in: nothing is kept', () async {
    fake.states = ['done'];
    final s = split();
    fake.onAsk = (path) {
      if (path.endsWith('part_jaw.stl')) s.cancel();
    };
    await expectLater(s.run((_, _) {}), throwsA(isA<ScanSplitCancelled>()));
    expect(fake.asked.last, 'DELETE /v1/parts/job-1');
    expect(files(), ['full.i16']);
  });

  test('viewer closed before the scan left: nothing is sent', () async {
    final s = split()..cancel();
    await expectLater(s.run((_, _) {}), throwsA(isA<ScanSplitCancelled>()));
    expect(fake.asked, isEmpty);
    expect(files(), ['full.i16']);
  });

  test('viewer closed while the scan is leaving: stops', () async {
    final s = split();
    await expectLater(
      s.run((_, sent) {
        if (sent != null) s.cancel();
      }),
      throwsA(isA<ScanSplitCancelled>()),
    );
    expect(files(), ['full.i16']);
  });

  test('the findings AI is told "OPG", not the long name', () async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    Object? modality;
    await OwnRadAiProvider(
      server: XrayAiServer(
        url: 'https://ai.test',
        token: () async => 'tok',
        client: MockClient((r) async {
          modality = (jsonDecode(r.body) as Map)['modality'];
          return http.Response('{"model":"m","findings":[]}', 200);
        }),
      ),
    ).secondRead(Uint8List(1), modality: RadModality.opg.label);
    expect(modality, 'OPG');
  });

  test('a picture the server would turn away is not sent', () async {
    SharedPreferences.setMockInitialValues({});
    await AiConsent.set(true);
    var status = '{"findings":{"model":"m","modalities":["OPG"]}}';
    var sent = 0;
    final ai = OwnRadAiProvider(
      server: XrayAiServer(
        url: 'https://ai.test',
        token: () async => 'tok',
        client: MockClient((r) async {
          if (r.method == 'GET') return http.Response(status, 200);
          sent++;
          return http.Response(
            '{"model":"m","findings":[{"kind":"other",'
            '"label":"Wisdom tooth","confidence":0.8}]}',
            200,
          );
        }),
      ),
    );
    Future<List<RadAiFinding>> read(RadModality m) =>
        ai.secondRead(Uint8List(1), modality: m.label);

    await expectLater(read(RadModality.bitewing), says('(OPG) only'));
    status = '{"findings":null}';
    await expectLater(read(RadModality.opg), says('not ready yet'));
    expect(sent, 0);

    status = '{"findings":{"model":"m","modalities":["OPG"]}}';
    final f = (await read(RadModality.opg)).single;
    expect((f.kind, f.label), (RadAiKind.other, 'Wisdom tooth'));
  });

  test('the token only goes over https or to this computer', () async {
    var requests = 0;
    XrayAiServer at(String url) => XrayAiServer(
      url: url,
      token: () async => 'tok',
      client: MockClient((r) async {
        requests++;
        return http.Response('{"model":"m","findings":[]}', 200);
      }),
    );
    for (final url in [
      'http://ai.test',
      'http://192.168.1.4:8000',
      'http://127.0.0.1.evil.test',
      'ftp://127.0.0.1',
      'ai.test',
    ]) {
      await expectLater(
        at(url).send('findings', Uint8List(1), {}),
        says('not secure'),
        reason: url,
      );
      expect((await at(url).status()).findings, isNull);
    }
    expect(requests, 0);
    for (final url in [
      'https://ai.test',
      'http://127.0.0.1:8000',
      'http://localhost:8000',
      'http://[::1]:8000',
    ]) {
      await at(url).send('findings', Uint8List(1), {});
    }
    expect(requests, 4);
  });

  test('a redirect is not followed with the token', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var followed = false;
    other.listen((r) {
      followed = true;
      r.response.close();
    });
    final first = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    first.listen((r) async {
      await r.drain<void>();
      r.response
        ..statusCode = 307
        ..headers.set('location', 'http://127.0.0.1:${other.port}/x');
      await r.response.close();
    });
    await expectLater(
      XrayAiServer(
        url: 'http://127.0.0.1:${first.port}',
        token: () async => 'tok',
      ).send('findings', Uint8List(1), {}),
      throwsA(isA<XrayAiException>().having((e) => e.status, 'status', 307)),
    );
    expect(followed, isFalse);
    await first.close(force: true);
    await other.close(force: true);
  });

  test('status: what is ready, and nothing when it cannot be asked', () async {
    final server = XrayAiServer(
      url: 'https://ai.test',
      client: MockClient((r) async {
        expect(r.headers.containsKey('Authorization'), isFalse);
        expect(r.url.path, '/v1/status');
        return http.Response(
          '{"findings":{"model":"teeth-1","modalities":["OPG"],'
          '"unproven":true},"ceph":null,"parts":{"model":"seg-1"}}',
          200,
        );
      }),
    );
    final s = await server.status();
    expect(s.findings!.name, 'teeth-1');
    expect(s.findings!.modalities, ['OPG']);
    expect(s.findings!.unproven, isTrue);
    expect(s.ceph, isNull);
    expect(s.parts!.name, 'seg-1');

    final silent = XrayAiServer(
      url: 'https://ai.test',
      client: MockClient((r) => Completer<http.Response>().future),
    );
    expect(
      (await silent.status(timeout: const Duration(milliseconds: 20))).parts,
      isNull,
    );
  });

  test('plain words for what the server answers', () async {
    Future<void> answer(String task, int status, String words) => expectLater(
      XrayAiServer(
        url: 'https://ai.test',
        token: () async => 'tok',
        client: MockClient(
          (r) async => http.Response(
            status == 422 ? '{"error":"modality"}' : '{}',
            status,
          ),
        ),
      ).send(task, Uint8List(1), {}),
      says(words),
    );
    await answer('findings', 422, 'full-mouth X-rays (OPG) only for now');
    await answer('ceph', 501, 'Ceph auto-place is not ready yet.');
    await answer('findings', 401, 'Sign in again');
    await answer('findings', 429, 'busy');
    await answer('findings', 504, 'took too long');
    await answer('parts', 408, 'too slow to send this scan');
    await expectLater(
      XrayAiServer(
        url: 'https://ai.test',
        token: () async => 'tok',
        client: MockClient((r) async => throw http.ClientException('down')),
      ).send('findings', Uint8List(1), {}),
      says("Couldn't reach the AI"),
    );
  });
}
