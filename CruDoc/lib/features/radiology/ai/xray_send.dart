// Before an X-ray goes to a cloud AI: the patient has agreed, and nothing on
// the picture names them. The dentist sees exactly what will be sent.

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/ai_consent.dart';
import 'package:doctor_management_app/core/ui/pop_from_below.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_export.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_engine_factory.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_models.dart';
import 'package:doctor_management_app/features/scan/data/ocr/ocr_orientation.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

export 'package:doctor_management_app/features/radiology/ai/xray_ai_server.dart'
    show XrayNotSent;

/// What the patient is told. Saved with their answer: change the words and
/// raise the number.
const kXrayAiConsentText = kXrayAiOwn
    ? 'We would like a computer program (AI) to look at your X-ray and point '
          'out places for the dentist to check. The X-ray is sent over the '
          "internet to CruDoc's own computers for this, without your name. The "
          'dentist decides, not the program. You can say no, and your treatment '
          'stays the same. You can change your mind later.'
    : 'We would like a computer program (AI) to look at your X-ray and point '
    'out places for the dentist to check. The X-ray is sent over the internet '
    'to Google for this, without your name. The dentist decides, not the '
    'program. You can say no, and your treatment stays the same. You can '
    'change your mind later.';
const kXrayAiConsentVersion = kXrayAiOwn ? 2 : 1;

/// Whether X-rays go to our own AI rather than to Google.
const kXrayAiOwn = XrayAiServer.address != '';

/// What the patient is told about a 3D scan. It only ever goes to our own
/// computers. Change the words and raise the number.
const kScanAiConsentText =
    'We would like a computer program (AI) to look at your 3D scan and '
    'separate the jaws, teeth and nerves, so the dentist can '
    "see each one. The scan is sent over the internet to CruDoc's own "
    'computers for this, without your name. A 3D scan shows the shape of your '
    'teeth, jaws and face. The dentist decides, not the program. You can say '
    'no, and your treatment stays the same. You can change your mind later.';
const kScanAiConsentVersion = 2;

/// A patient's answer about their X-rays or 3D scans and the AI (kind
/// `aiConsent`, `use` 'xray' or 'scan').
class XrayAiConsent {
  const XrayAiConsent(this.record);

  final DentalRecord record;

  bool get agreed => record.data['agreed'] == true;

  /// The parent or guardian who answered; empty when the patient did.
  String get guardian => record.str('guardian');
  DateTime get at => record.recordedAt;

  /// The newest answer among [records]; null when nobody asked, or when the
  /// words have changed since.
  static XrayAiConsent? of(
    List<DentalRecord>? records, {
    String use = 'xray',
  }) {
    final version = use == 'scan'
        ? kScanAiConsentVersion
        : kXrayAiConsentVersion;
    final own = [
      for (final r in records ?? const <DentalRecord>[])
        if (r.str('use') == use) r,
    ]..sort((a, b) => b.recordedAt.compareTo(a.recordedAt));
    final newest = own.firstOrNull;
    if (newest == null) return null;
    final c = XrayAiConsent(newest);
    // A no stays a no, whatever the words were.
    return c.agreed && newest.integer('version') != version ? null : c;
  }
}

/// Gets [image] ready to send for [patientId]: asks the patient if nobody
/// has, covers what names them, and shows the dentist the result. Null when
/// the dentist backed out. Throws [AiConsentRequired] or [XrayNotSent].
///
/// The caller disposes the picture it gets.
Future<ui.Image?> prepareXrayToSend(
  BuildContext context,
  WidgetRef ref, {
  required String patientId,
  required ui.Image image,
}) async {
  if (!await AiConsent.granted) throw const AiConsentRequired();
  if (!context.mounted ||
      !await _patientAgreed(context, ref, patientId, use: 'xray')) {
    return null;
  }
  if (!context.mounted) return null;
  final (covers, looked) = await _findWords(image);
  if (!context.mounted) return null;
  final sent = await showDialog<List<Rect>>(
    context: context,
    builder: (_) =>
        XrayCoverDialog(image: image, covers: covers, looked: looked),
  );
  return sent == null ? null : coverPicture(image, sent);
}

/// Whether [patientId]'s 3D scan may be sent to the AI: asks the patient if
/// nobody has. False when the question was closed without an answer. Throws
/// [AiConsentRequired] or [XrayNotSent].
Future<bool> askScanToSend(
  BuildContext context,
  WidgetRef ref, {
  required String patientId,
}) async {
  if (!await AiConsent.granted) throw const AiConsentRequired();
  if (!context.mounted) return false;
  return _patientAgreed(context, ref, patientId, use: 'scan');
}

Future<bool> _patientAgreed(
  BuildContext context,
  WidgetRef ref,
  String patientId, {
  required String use,
}) async {
  final scan = use == 'scan';
  if (patientId.isEmpty) {
    throw XrayNotSent(
      'Link this ${scan ? 'scan' : 'image'} to a patient first. They have to '
      'agree before it is sent to the AI.',
    );
  }
  final records = await ref.read(
    patientRecordsProvider((patientId: patientId, kind: RecKind.aiConsent))
        .future,
  );
  if (!context.mounted) return false;
  final consent = XrayAiConsent.of(records, use: use);
  if (consent == null) {
    return await askXrayAiConsent(context, patientId, use: use) == true;
  }
  if (!consent.agreed) {
    throw XrayNotSent(
      'This patient said no to the AI looking at their '
      '${scan ? '3D scans' : 'X-rays'}.',
    );
  }
  return true;
}

/// Shows the patient's question and saves the answer. Null when closed
/// without one.
Future<bool?> askXrayAiConsent(
  BuildContext context,
  String patientId, {
  String use = 'xray',
}) => showDialog<bool>(
  context: context,
  builder: (_) => XrayConsentDialog(patientId: patientId, use: use),
);

/// Words printed on the picture, and whether this device could look.
Future<(List<Rect>, bool)> _findWords(ui.Image image) async {
  final engine = createOcrEngine();
  if (engine == null) return (const <Rect>[], false);
  try {
    final jpeg = await radEncodeJpg(image);
    if (jpeg == null) return (const <Rect>[], false);
    final page = await engine.read(jpeg).timeout(const Duration(seconds: 20));
    return (coversFor(page), true);
  } catch (_) {
    return (const <Rect>[], false);
  } finally {
    unawaited(engine.close());
  }
}

/// Where to cover [page]: every line of print, but not an "L" or "R" side
/// marker, and nothing so tall that it must be teeth read as letters.
List<Rect> coversFor(OcrPage page) => [
  for (final l in page.lines)
    if (l.box != Rect.zero &&
        l.box.height <= 0.12 &&
        l.text.replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '').length >
            1 &&
        !RegExp(r'^\W*(left|right)\W*$', caseSensitive: false).hasMatch(l.text))
      _grown(turnBox(l.box, (4 - page.turns % 4) % 4)),
];

/// A little larger than the letters, so no edge of them shows.
Rect _grown(Rect r) => Rect.fromLTRB(
  math.max(0, r.left - 0.01),
  math.max(0, r.top - 0.01),
  math.min(1, r.right + 0.01),
  math.min(1, r.bottom + 0.01),
);

/// [image] with [covers] (fractions of it) painted over, no longer than 2048
/// on its long side.
Future<ui.Image> coverPicture(ui.Image image, List<Rect> covers) async {
  final scale = math.min(1.0, 2048 / math.max(image.width, image.height));
  final w = math.max(1, (image.width * scale).round());
  final h = math.max(1, (image.height * scale).round());
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec)
    ..drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..filterQuality = FilterQuality.medium,
    );
  for (final c in covers) {
    canvas.drawRect(
      Rect.fromLTRB(c.left * w, c.top * h, c.right * w, c.bottom * h),
      Paint()..color = const Color(0xFF000000),
    );
  }
  final picture = rec.endRecording();
  try {
    return await picture.toImage(w, h);
  } finally {
    picture.dispose();
  }
}

/// Where a box on the picture as displayed lies on the stored image, both as
/// fractions: the display is flipped first, then turned clockwise.
Rect boxOnImage(
  Rect box, {
  int quarterTurns = 0,
  bool flipH = false,
  bool flipV = false,
}) {
  final b = turnBox(box, (4 - quarterTurns % 4) % 4);
  return Rect.fromLTRB(
    flipH ? 1 - b.right : b.left,
    flipV ? 1 - b.bottom : b.top,
    flipH ? 1 - b.left : b.right,
    flipV ? 1 - b.top : b.bottom,
  );
}

/// The question for the patient, and their answer.
class XrayConsentDialog extends ConsumerStatefulWidget {
  const XrayConsentDialog({
    super.key,
    required this.patientId,
    this.use = 'xray',
  });

  final String patientId;

  /// 'xray' or 'scan'.
  final String use;

  String get text => use == 'scan' ? kScanAiConsentText : kXrayAiConsentText;

  @override
  ConsumerState<XrayConsentDialog> createState() => _XrayConsentDialogState();
}

class _XrayConsentDialogState extends ConsumerState<XrayConsentDialog> {
  final _guardian = TextEditingController();
  bool _saving = false;
  String? _notice;

  @override
  void dispose() {
    _guardian.dispose();
    super.dispose();
  }

  Future<void> _save(bool agreed, {required bool child}) async {
    if (_saving) return;
    final guardian = _guardian.text.trim();
    if (agreed && child && guardian.isEmpty) {
      setState(() => _notice = 'A parent or guardian has to agree. Add who.');
      return;
    }
    setState(() {
      _saving = true;
      _notice = null;
    });
    try {
      await saveDentalRecord(
        ref,
        DentalRecord.create(widget.patientId, RecKind.aiConsent, {
          'use': widget.use,
          'agreed': agreed,
          'guardian': guardian,
          'version': widget.use == 'scan'
              ? kScanAiConsentVersion
              : kXrayAiConsentVersion,
          'text': widget.text,
          'askedBy': ref.read(doctorIdentityProvider).fullName ?? '',
        }),
      );
      if (mounted) Navigator.of(context).pop(agreed);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _notice = 'Could not save. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final patient = ref
        .watch(patientsStreamProvider)
        .value
        ?.where((p) => p.id == widget.patientId)
        .firstOrNull;
    final age = patient?.age;
    final child = age != null && age < 18;
    return CruFormDialog(
      title: 'Ask the patient',
      subtitle: patient?.fullName,
      submitLabel: child ? 'The parent agrees' : 'They agree',
      busy: _saving,
      notice: _notice,
      onSubmit: () => _save(true, child: child),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.text, style: CruType.body.tint(c.label)),
          const SizedBox(height: CruSpace.s16),
          if (child || age == null) ...[
            CruTextField(
              label: 'Parent or guardian',
              controller: _guardian,
              optional: !child,
              hint: child ? 'Their name' : 'If the patient is under 18',
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: CruSpace.s16),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: CruLink(
              label: 'They said no',
              onPressed: _saving ? null : () => _save(false, child: child),
            ),
          ),
        ],
      ),
    );
  }
}

/// The picture as it will be sent. Dragging covers a part; tapping a cover
/// takes it off. Answers with the covers, or null.
class XrayCoverDialog extends StatefulWidget {
  const XrayCoverDialog({
    super.key,
    required this.image,
    required this.covers,
    required this.looked,
  });

  final ui.Image image;
  final List<Rect> covers;

  /// Whether this device could look for words itself.
  final bool looked;

  @override
  State<XrayCoverDialog> createState() => _XrayCoverDialogState();
}

class _XrayCoverDialogState extends State<XrayCoverDialog> {
  late final List<Rect> _covers = [...widget.covers];
  Offset? _from;
  Offset? _to;

  Offset _at(Offset p, Size size) => Offset(
    (p.dx / size.width).clamp(0.0, 1.0),
    (p.dy / size.height).clamp(0.0, 1.0),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final n = _covers.length;
    return CruFormDialog(
      title: 'Check the picture',
      submitLabel: 'Send to the AI',
      onSubmit: () => Navigator.of(context).pop([..._covers]),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            !widget.looked
                ? 'This device could not look for names. Drag over anything '
                      'that names the patient to cover it.'
                : n == 0
                ? 'No words were found. If you see a name, drag over it to '
                      'cover it.'
                : 'Words were covered. Drag to cover more, or tap a cover to '
                      'take it off.',
            style: CruType.subhead.tint(widget.looked ? c.label2 : c.amberText),
          ),
          const SizedBox(height: CruSpace.s12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: Center(
              child: AspectRatio(
                aspectRatio: widget.image.width / widget.image.height,
                child: LayoutBuilder(
                  builder: (context, box) {
                    final size = box.biggest;
                    return Semantics(
                      label: 'The picture to send, $n parts covered',
                      child: GestureDetector(
                        onTapUp: (d) {
                          final p = _at(d.localPosition, size);
                          final hit = _covers.lastIndexWhere(
                            (r) => r.contains(p),
                          );
                          if (hit >= 0) setState(() => _covers.removeAt(hit));
                        },
                        onPanStart: (d) => setState(
                          () => _from = _to = _at(d.localPosition, size),
                        ),
                        onPanUpdate: (d) =>
                            setState(() => _to = _at(d.localPosition, size)),
                        onPanEnd: (_) => setState(() {
                          final r = _drawn;
                          if (r != null && r.width > 0.01 && r.height > 0.005) {
                            _covers.add(r);
                          }
                          _from = _to = null;
                        }),
                        child: CustomPaint(
                          size: size,
                          painter: _CoverPainter(widget.image, [
                            ..._covers,
                            ?_drawn,
                          ]),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Rect? get _drawn => switch ((_from, _to)) {
    (final a?, final b?) => Rect.fromPoints(a, b),
    _ => null,
  };
}

class _CoverPainter extends CustomPainter {
  _CoverPainter(this.image, this.covers);

  final ui.Image image;
  final List<Rect> covers;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
    for (final r in covers) {
      final at = Rect.fromLTRB(
        r.left * size.width,
        r.top * size.height,
        r.right * size.width,
        r.bottom * size.height,
      );
      canvas
        ..drawRect(at, Paint()..color = const Color(0xFF000000))
        // Black on black film: the edge shows what is covered.
        ..drawRect(
          at.deflate(0.5),
          Paint()
            ..color = const Color(0xFF8E8E93)
            ..style = PaintingStyle.stroke,
        );
    }
  }

  @override
  bool shouldRepaint(_CoverPainter old) => true;
}
