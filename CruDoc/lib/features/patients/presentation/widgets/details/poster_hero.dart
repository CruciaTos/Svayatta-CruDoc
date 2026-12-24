import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/features/abdm/presentation/abha_actions.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/missing_details_dot.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/patients/domain/patients_models.dart';
import 'package:doctor_management_app/features/patients/domain/quick_patient.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/details_common.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/identity_header.dart';
import 'package:doctor_management_app/features/patients/presentation/widgets/details/patient_address_line.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The patient's photo (when available) or grey monogram. With [allergic] it
/// wears a red ring (2 px, 3 px gap): red is for patient safety, so the ring is
/// the one coloured thing about the avatar and stays visible when the page is
/// scrolled.
class PatientAvatar extends StatelessWidget {
  const PatientAvatar({
    super.key,
    required this.name,
    required this.size,
    this.allergic = false,
    this.detailsPending = false,
    this.patientId,
  });

  final String name;
  final double size;
  final bool allergic;

  /// The record is still missing details: an amber ring, the same "waiting"
  /// colour as the capsule under the name.
  final bool detailsPending;
  final String? patientId;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final monogram = CruMonogram(
      name: name,
      size: size,
      background: c.track,
      foreground: c.label2,
      showRing: false,
    );
    final content = MobilePatientPhotoCircle(
      patientId: patientId,
      size: size,
      fallback: monogram,
    );
    // Allergy comes first: red is for safety, and a half-filled record must
    // never hide it.
    final ring = allergic
        ? c.redText
        : detailsPending
        ? c.amberRing
        : null;
    if (ring == null) return content;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: ring, width: 2),
      ),
      child: content,
    );
  }
}

/// The photo melting away behind the name. The soft copy is made once, small,
/// and stretched, so nothing is blurred while the page moves; how dark it
/// gets depends on how bright this photo is there.
class _PosterMelt extends StatefulWidget {
  const _PosterMelt({required this.photo});

  final ImageProvider photo;

  @override
  State<_PosterMelt> createState() => _PosterMeltState();
}

class _PosterMeltState extends State<_PosterMelt> {
  static const _width = 64;

  ImageStream? _stream;
  late final _listener = ImageStreamListener(
    (info, _) => _soften(info),
    onError: (_, _) {},
  );
  ui.Image? _soft;

  /// How dark behind the words, 0 to 1. Until the photo is measured, enough
  /// for a white one.
  double _dark = _darkest;
  static const _lightest = 0.42;
  static const _darkest = 0.66;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(_PosterMelt old) {
    super.didUpdateWidget(old);
    if (old.photo != widget.photo) _resolve();
  }

  void _resolve() {
    final next = ResizeImage(
      widget.photo,
      width: _width,
    ).resolve(createLocalImageConfiguration(context));
    if (next.key == _stream?.key) return;
    _stream?.removeListener(_listener);
    _stream = next..addListener(_listener);
  }

  Future<void> _soften(ImageInfo info) async {
    final from = info.image;
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawImage(
      from,
      Offset.zero,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: 3,
          sigmaY: 3,
          tileMode: TileMode.clamp,
        ),
    );
    final picture = recorder.endRecording();
    final w = from.width, h = from.height;
    info.dispose();
    final soft = await picture.toImage(w, h);
    picture.dispose();
    final bytes = await soft.toByteData();
    if (!mounted) {
      soft.dispose();
      return;
    }
    // The brighter patches behind the words decide, not the average.
    var dark = _darkest;
    if (bytes != null) {
      final light = <double>[
        for (var y = h ~/ 2; y < h; y += 2)
          for (var x = 0; x < w * 0.7; x += 2)
            0.299 * bytes.getUint8((y * w + x) * 4) +
                0.587 * bytes.getUint8((y * w + x) * 4 + 1) +
                0.114 * bytes.getUint8((y * w + x) * 4 + 2),
      ]..sort();
      if (light.isNotEmpty) {
        final bright = light[(light.length * 0.85).floor()] / 255;
        dark = ui.lerpDouble(_lightest, _darkest, bright)!;
      }
    }
    setState(() {
      _soft?.dispose();
      _soft = soft;
      _dark = dark;
    });
  }

  @override
  void dispose() {
    _stream?.removeListener(_listener);
    _soft?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Eased, so there is no line where it starts.
    const n = 8;
    LinearGradient fade(double from, double to, double most) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        for (var i = 0; i <= n; i++)
          Colors.black.withValues(
            alpha: most * Curves.easeInOutSine.transform(i / n),
          ),
      ],
      stops: [for (var i = 0; i <= n; i++) from + (to - from) * i / n],
    );
    return LayoutBuilder(
      builder: (context, box) {
        // Measured from the words up, so a short screen is as readable.
        double at(double above) =>
            (1 - above / box.maxHeight).clamp(0.05, 0.95).toDouble();
        final soft = _soft;
        return IgnorePointer(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (soft != null)
                ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: fade(at(270), at(170), 1).createShader,
                  child: RawImage(
                    image: soft,
                    fit: BoxFit.cover,
                    alignment: _PosterPhoto.framing,
                    filterQuality: FilterQuality.high,
                  ),
                ),
              TweenAnimationBuilder<double>(
                tween: Tween(end: _dark),
                duration: CruMotion.of(context),
                curve: CruMotion.curve,
                builder: (context, dark, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: fade(at(330), at(180), dark),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// The poster's picture (blank without one). A tap blurs it and shows
/// [glance]; another tap clears it. The name sits above this layer.
class _PosterPhoto extends StatefulWidget {
  const _PosterPhoto({
    required this.photo,
    required this.glance,
    required this.top,
    required this.seed,
  });

  /// Picks this patient's doodle when there is no photo.
  final String seed;

  /// Height of the glass bar over the photo's top.
  final double top;

  final ImageProvider? photo;
  final Widget? glance;

  /// Faces sit a little above the middle.
  static const framing = Alignment(0, -0.35);

  @override
  State<_PosterPhoto> createState() => _PosterPhotoState();
}

class _PosterPhotoState extends State<_PosterPhoto> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final photo = widget.photo;
    final glance = widget.glance;
    final picture = photo == null
        ? _PosterDoodle(seed: widget.seed, top: widget.top)
        : Image(
            image: photo,
            fit: BoxFit.cover,
            alignment: _PosterPhoto.framing,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          );
    if (glance == null) return picture;
    return Semantics(
      label: _shown
          ? 'Hide visit and due summary'
          : 'Show visit and due summary',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _shown = !_shown),
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: _shown ? 1 : 0),
          duration: CruMotion.of(context, CruMotion.fast),
          curve: CruMotion.curve,
          builder: (context, t, _) => Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                enabled: t > 0,
                imageFilter: ui.ImageFilter.blur(
                  sigmaX: 18 * t,
                  sigmaY: 18 * t,
                  tileMode: TileMode.clamp,
                ),
                child: picture,
              ),
              if (t > 0)
                Positioned(
                  left: CruSpace.s16,
                  right: CruSpace.s16,
                  // Below the round buttons, above the name.
                  top: widget.top + CruSpace.s12,
                  child: Opacity(
                    opacity: t,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: CruSpace.s16,
                        vertical: CruSpace.s8,
                      ),
                      decoration: ShapeDecoration(
                        color: c.surface.withValues(alpha: 0.92),
                        shape: cruShape(CruRadius.card),
                        shadows: FloatingRound.lift(c),
                      ),
                      child: glance,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Phone Patient details: the portrait poster, edge to edge from the very
/// top of the screen (the pinned bar's glass sits over it), down to the
/// middle. The next card overlaps its bottom by [overlap]. With a [photo]
/// the image has a soft bottom dark gradient and white text; without one
/// it is a blank neutral fill with dark ink.
class PatientPosterHero extends StatelessWidget {
  const PatientPosterHero({
    super.key,
    required this.summary,
    required this.allergies,
    required this.onEditPending,
    this.photo,
    this.glance,
    this.onEditName,
    this.onEditAge,
    this.onEditSex,
    this.onEditPhone,
    this.onEditEmail,
    this.top = 0,
  });

  /// How far the next card rides up over the poster.
  static const double overlap = CruSpace.s32;

  /// The poster's full height on a screen [screen] tall.
  static double heightFor(double screen) =>
      (screen * 0.5 + overlap).clamp(320.0, 600.0);

  /// Height of the status bar and pinned bar over the poster's top.
  final double top;

  final PatientSummary summary;

  /// Null when nothing is recorded (no pill).
  final KnownAllergies? allergies;

  /// Opens the edit sheet from the "Details pending" capsule.
  final VoidCallback onEditPending;

  /// Optional patient portrait image.
  final ImageProvider? photo;

  /// Last, next and due: tapping the photo blurs it and shows these.
  final Widget? glance;

  /// Direct-edit callbacks when tapping individual fields on the poster.
  final VoidCallback? onEditName;
  final VoidCallback? onEditAge;
  final VoidCallback? onEditSex;
  final VoidCallback? onEditPhone;
  final VoidCallback? onEditEmail;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final p = summary.patient;
    final a = allergies;
    final hasPhoto = photo != null;
    final sexWord = PatientFormat.sexWord(p.gender);
    final hasPhone = p.phone.trim().isNotEmpty;
    final pending = patientDetailsPending(p);

    final nameColor = hasPhoto ? Colors.white : c.label;
    final metaColor = hasPhoto
        ? Colors.white.withValues(alpha: 0.86)
        : c.label2;
    final metaStyle = MobileType.subhead.tabular.tint(metaColor);

    Widget metaItem(String text, VoidCallback? onTap, String label) {
      final t = Text(text, style: metaStyle);
      if (onTap == null) return t;
      return CruPressable(
        onTap: onTap,
        scaleOnPress: false,
        semanticLabel: 'Edit $label',
        builder: (context, hovered) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(
            text,
            style: hovered ? metaStyle.tint(c.accentText) : metaStyle,
          ),
        ),
      );
    }

    final metaParts = <Widget>[
      metaItem('${p.age}', onEditAge, 'age'),
      if (sexWord != null) ...[
        Text(' · ', style: metaStyle),
        metaItem(sexWord, onEditSex, 'sex'),
      ],
      if (hasPhone) ...[
        Text(' · ', style: metaStyle),
        metaItem(PatientFormat.phone(p.phone), onEditPhone, 'phone'),
      ],
    ];

    final abhaPill = patientAbhaPill(context, p, poster: (onPhoto: hasPhoto));

    // The photo takes the top half; the note card has the rest.
    final posterH = heightFor(MediaQuery.sizeOf(context).height);
    final email = p.email.trim();

    // Laid out short by [overlap], so what follows paints over the bottom.
    return SizedBox(
      height: posterH - overlap,
      child: OverflowBox(
        alignment: Alignment.topCenter,
        minHeight: posterH,
        maxHeight: posterH,
        child: DecoratedBox(
          decoration: hasPhoto
              ? BoxDecoration(color: c.ink)
              : BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [c.accentTint, c.surface],
                  ),
                ),
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: _PosterPhoto(
                    photo: photo,
                    glance: glance,
                    top: top,
                    seed: summary.id,
                  ),
                ),
                if (hasPhoto) _PosterMelt(photo: photo!),
                Positioned(
                  left: CruSpace.s20,
                  right: CruSpace.s20,
                  bottom: overlap + CruSpace.s16,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CruPressable(
                        onTap: onEditName,
                        scaleOnPress: false,
                        semanticLabel: onEditName != null
                            ? 'Edit name: ${p.fullName}'
                            : p.fullName,
                        builder: (context, hovered) => Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Semantics(
                                header: true,
                                child: Text(
                                  p.fullName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: MobileType.largeTitle
                                      .copyWith(fontSize: 32, height: 38 / 32)
                                      .tint(
                                        hovered && !hasPhoto
                                            ? c.accentText
                                            : nameColor,
                                      ),
                                ),
                              ),
                            ),
                            MissingDetailsDot(patient: p),
                          ],
                        ),
                      ),
                      const SizedBox(height: CruSpace.s4),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: metaParts,
                      ),
                      if (email.isNotEmpty)
                        metaItem(email, onEditEmail, 'email'),
                      if (p.address.trim().isNotEmpty)
                        PatientAddressLine(
                          address: p.address,
                          style: metaStyle,
                          linkColor: hasPhoto ? Colors.white : null,
                        ),
                      // The pill below carries the number.
                      if (p.abhaNumber.trim().isNotEmpty &&
                          p.abhaAddress.trim().isNotEmpty)
                        metaItem(
                          p.abhaAddress.trim(),
                          onEditName,
                          'ABHA address',
                        ),
                      if (p.aadhaarLast4.isNotEmpty)
                        metaItem(
                          'Aadhaar ····${p.aadhaarLast4}',
                          onEditName,
                          'Aadhaar digits',
                        ),
                      if (pending || a != null || abhaPill != null) ...[
                        const SizedBox(height: CruSpace.s12),
                        Wrap(
                          spacing: CruSpace.s8,
                          runSpacing: CruSpace.s8,
                          children: [
                            if (pending)
                              DetailsPendingPill(onTap: onEditPending),
                            ?abhaPill,
                            if (a != null)
                              a.none
                                  ? PosterPill(
                                      text: 'No known allergies',
                                      icon: CruIcons.check,
                                      onPhoto: hasPhoto,
                                    )
                                  // Solid under its tint, so it reads on
                                  // any photo.
                                  : DecoratedBox(
                                      decoration: ShapeDecoration(
                                        color: c.surface,
                                        shape: const StadiumBorder(),
                                      ),
                                      child: CruInfoPill(
                                        text: 'Allergic to ${a.text}',
                                        icon: CruIcons.warning,
                                        tone: CruInfoPillTone.allergy,
                                        tall: true,
                                      ),
                                    ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A quiet line doodle in the poster's blank space for patients without a
/// photo. Nothing to do with medicine: a cat, a sailboat, a balloon, a sun
/// and cloud or a fish, picked from the patient's id so it stays the same.
class _PosterDoodle extends StatelessWidget {
  const _PosterDoodle({required this.seed, required this.top});

  final String seed;

  /// What covers the poster's top.
  final double top;

  /// Room for the name, its lines and the pills.
  static const double _nameBlock = 176;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    var h = 0;
    for (final u in seed.codeUnits) {
      h = (h * 31 + u) & 0x7fffffff;
    }
    return LayoutBuilder(
      builder: (context, box) {
        // Between the round buttons and the name; none where it can't fit.
        final room =
            box.maxHeight - top - PatientPosterHero.overlap - _nameBlock;
        if (room < 56) return const SizedBox.shrink();
        final side = math.min(room, box.maxWidth * 0.5);
        return Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: EdgeInsets.only(top: top + (room - side) / 2),
            child: ExcludeSemantics(
              child: CustomPaint(
                size: Size.square(side),
                painter: _DoodlePainter(kind: h % 5, color: c.label3),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _DoodlePainter extends CustomPainter {
  const _DoodlePainter({required this.kind, required this.color});

  final int kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100, size.height / 100);
    final line = Paint()
      ..color = color.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final dot = Paint()..color = line.color;
    void d(double x, double y, [double r = 2.4]) =>
        canvas.drawCircle(Offset(x, y), r, dot);
    void star(double x, double y, double r) {
      canvas.drawLine(Offset(x - r, y), Offset(x + r, y), line);
      canvas.drawLine(Offset(x, y - r), Offset(x, y + r), line);
    }

    switch (kind) {
      case 0: // cat
        canvas.drawPath(
          Path()
            ..moveTo(24, 46)
            ..lineTo(22, 16)
            ..lineTo(42, 30)
            ..quadraticBezierTo(50, 28, 58, 30)
            ..lineTo(78, 16)
            ..lineTo(76, 46)
            ..quadraticBezierTo(84, 62, 70, 76)
            ..quadraticBezierTo(50, 90, 30, 76)
            ..quadraticBezierTo(16, 62, 24, 46),
          line,
        );
        d(38, 54);
        d(62, 54);
        canvas.drawPath(
          Path()
            ..moveTo(46, 62)
            ..lineTo(54, 62)
            ..lineTo(50, 67)
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(50, 67)
            ..quadraticBezierTo(44, 74, 40, 70)
            ..moveTo(50, 67)
            ..quadraticBezierTo(56, 74, 60, 70),
          line,
        );
        for (final s in [-1.0, 1.0]) {
          canvas.drawLine(
            Offset(50 + s * 14, 64),
            Offset(50 + s * 36, 60),
            line,
          );
          canvas.drawLine(
            Offset(50 + s * 14, 68),
            Offset(50 + s * 36, 72),
            line,
          );
        }
        star(14, 30, 4);
        star(88, 40, 3);
      case 1: // sailboat
        canvas.drawPath(
          Path()
            ..moveTo(18, 66)
            ..lineTo(82, 66)
            ..lineTo(70, 82)
            ..lineTo(30, 82)
            ..close(),
          line,
        );
        canvas.drawLine(const Offset(50, 66), const Offset(50, 14), line);
        canvas.drawPath(
          Path()
            ..moveTo(54, 18)
            ..lineTo(80, 60)
            ..lineTo(54, 60)
            ..close(),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(46, 28)
            ..lineTo(24, 60)
            ..lineTo(46, 60),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(8, 92)
            ..quadraticBezierTo(16, 86, 24, 92)
            ..quadraticBezierTo(32, 98, 40, 92)
            ..moveTo(60, 92)
            ..quadraticBezierTo(68, 86, 76, 92)
            ..quadraticBezierTo(84, 98, 92, 92),
          line,
        );
        star(20, 20, 4);
        d(84, 24);
      case 2: // balloon
        canvas.drawOval(const Rect.fromLTWH(26, 8, 48, 58), line);
        canvas.drawPath(
          Path()
            ..moveTo(46, 70)
            ..lineTo(54, 70)
            ..lineTo(50, 66),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(50, 70)
            ..quadraticBezierTo(38, 78, 50, 84)
            ..quadraticBezierTo(62, 90, 50, 98),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(38, 26)
            ..quadraticBezierTo(34, 34, 36, 42),
          line,
        );
        star(14, 40, 4);
        star(86, 22, 3);
        d(82, 70);
      case 3: // sun and cloud
        canvas.drawCircle(const Offset(40, 40), 15, line);
        for (var i = 0; i < 8; i++) {
          final a = i * 3.14159265 / 4;
          canvas.drawLine(
            Offset(40 + 22 * _cos(a), 40 + 22 * _sin(a)),
            Offset(40 + 30 * _cos(a), 40 + 30 * _sin(a)),
            line,
          );
        }
        canvas.drawPath(
          Path()
            ..moveTo(46, 82)
            ..quadraticBezierTo(34, 82, 36, 72)
            ..quadraticBezierTo(38, 62, 50, 64)
            ..quadraticBezierTo(54, 52, 68, 58)
            ..quadraticBezierTo(76, 56, 80, 64)
            ..quadraticBezierTo(92, 66, 88, 76)
            ..quadraticBezierTo(86, 82, 78, 82)
            ..close(),
          line,
        );
        d(14, 78);
        star(90, 24, 4);
      default: // fish
        canvas.drawPath(
          Path()
            ..moveTo(18, 50)
            ..quadraticBezierTo(40, 22, 66, 50)
            ..quadraticBezierTo(40, 78, 18, 50),
          line,
        );
        canvas.drawPath(
          Path()
            ..moveTo(66, 50)
            ..lineTo(86, 34)
            ..lineTo(86, 66)
            ..close(),
          line,
        );
        d(32, 46);
        canvas.drawPath(
          Path()
            ..moveTo(46, 40)
            ..quadraticBezierTo(50, 50, 46, 60),
          line,
        );
        canvas.drawCircle(const Offset(14, 28), 3.5, line);
        canvas.drawCircle(const Offset(22, 16), 2.5, line);
        canvas.drawCircle(const Offset(10, 12), 1.8, line);
        star(84, 86, 3);
    }
  }

  static double _cos(double a) => math.cos(a);
  static double _sin(double a) => math.sin(a);

  @override
  bool shouldRepaint(_DoodlePainter old) =>
      old.kind != kind || old.color != color;
}
