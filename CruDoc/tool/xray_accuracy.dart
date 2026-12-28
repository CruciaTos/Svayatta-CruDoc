// Measures the X-ray second read against dentists. See docs/xray_accuracy.md.
//
//   dart run tool/xray_accuracy.dart compare dentist_a.csv dentist_b.csv
//   dart run tool/xray_accuracy.dart run images.csv pictures ai.csv
//   dart run tool/xray_accuracy.dart score images.csv agreed.csv ai.csv

import 'dart:convert';
import 'dart:io';

import 'package:doctor_management_app/features/radiology/ai/xray_accuracy.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_prompt.dart';

const _model = 'gemini-3.5-flash';

Future<void> main(List<String> args) async {
  try {
    switch (args) {
      case ['compare', final a, final b]:
        stdout.write(compareReport(readMarks(_read(a)), readMarks(_read(b))));
      case ['score', final images, final agreed, final ai]:
        final names = readImages(_read(images));
        final done = File('$ai.done');
        final unread = done.existsSync()
            ? names.difference(done.readAsLinesSync().toSet())
            : const <String>{};
        if (unread.isNotEmpty) {
          throw FormatException(
            'The AI has not read ${unread.length} of them yet: '
            '${unread.take(5).join(', ')}. Do "run" again.',
          );
        }
        stdout.write(
          accuracyReport(names, readMarks(_read(agreed)), readMarks(_read(ai))),
        );
      case ['run', final images, final folder, final out]:
        await _run(readImages(_read(images)), folder, out);
      default:
        stderr.writeln(
          'compare <a.csv> <b.csv>\n'
          'run <images.csv> <picture folder> <ai.csv>\n'
          'score <images.csv> <agreed.csv> <ai.csv>',
        );
        exitCode = 64;
    }
  } on FormatException catch (e) {
    stderr.writeln(e.message);
    exitCode = 65;
  } on FileSystemException catch (e) {
    stderr.writeln('${e.message}: ${e.path}');
    exitCode = 66;
  }
}

String _read(String path) => File(path).readAsStringSync();

/// Asks the AI about every picture, as the app does. Saves after each one,
/// and leaves out what is already in [out], so it can be stopped and run
/// again.
Future<void> _run(Set<String> images, String folder, String out) async {
  final key = Platform.environment['GEMINI_API_KEY'] ?? '';
  if (key.isEmpty) {
    stderr.writeln('Set GEMINI_API_KEY first.');
    exitCode = 78;
    return;
  }
  final file = File(out), done = File('$out.done');
  final all = [if (file.existsSync()) ...readMarks(file.readAsStringSync())];
  final read = done.existsSync() ? done.readAsLinesSync().toSet() : <String>{};
  final client = HttpClient();
  var failed = 0;
  for (final image in images) {
    if (read.contains(image)) continue;
    try {
      final found = await _ask(client, key, File('$folder/$image'), image);
      all.addAll(found);
      file.writeAsStringSync(writeMarks(all));
      done.writeAsStringSync('$image\n', mode: FileMode.append);
      stdout.writeln('$image: ${found.length}');
    } catch (e) {
      failed++;
      stderr.writeln('$image: $e');
    }
  }
  client.close();
  if (failed > 0) {
    stderr.writeln('$failed not read. Run it again before scoring.');
    exitCode = 1;
  }
}

Future<List<XrayMark>> _ask(
  HttpClient client,
  String key,
  File picture,
  String image,
) async {
  final png = picture.path.toLowerCase().endsWith('.png');
  final request = await client.postUrl(
    Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/'
      '$_model:generateContent',
    ),
  );
  request.headers
    ..contentType = ContentType.json
    ..set('x-goog-api-key', key);
  request.add(
    utf8.encode(
      jsonEncode({
        'systemInstruction': {
          'parts': [
            {'text': kXraySystemPrompt},
          ],
        },
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': xrayPrompt('Dental X-Ray')},
              {
                'inlineData': {
                  'mimeType': png ? 'image/png' : 'image/jpeg',
                  'data': base64Encode(picture.readAsBytesSync()),
                },
              },
            ],
          },
        ],
        'generationConfig': {
          'temperature': 0.1,
          'maxOutputTokens': 4096,
          'responseMimeType': 'application/json',
        },
      }),
    ),
  );
  final reply = await request.close().timeout(const Duration(seconds: 90));
  final text = await utf8.decodeStream(reply);
  if (reply.statusCode != 200) {
    throw HttpException('the AI answered ${reply.statusCode}');
  }
  return marksFromReply(text, image);
}
