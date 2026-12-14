import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

// Payment apps and banks are recognised by their own colours, so these marks
// are the one place the app uses colours outside the theme tokens. They are
// drawn in code (no network, no extra assets) as close approximations of
// each brand's mark. To use the official artwork instead, swap the body of
// [PayBrandIcon] / [BankMark] for the brand's own SVG or PNG.

/// A payment app a patient can pay from.
enum PayBrand {
  gpay('Google Pay'),
  phonepe('PhonePe'),
  paytm('Paytm'),
  bhim('BHIM'),
  upi('UPI');

  const PayBrand(this.label);
  final String label;
}

/// The app a UPI ID belongs to, from the part after the @. Null when the
/// handle says nothing (a bank's own handle): show the plain UPI mark.
PayBrand? payBrandForUpiId(String upiId) {
  final at = upiId.indexOf('@');
  if (at < 0 || at == upiId.length - 1) return null;
  final handle = upiId.substring(at + 1).toLowerCase();
  if (handle == 'ybl' || handle == 'ibl' || handle == 'axl') {
    return PayBrand.phonepe;
  }
  if (handle.startsWith('pt') || handle == 'paytm') return PayBrand.paytm;
  if (handle.startsWith('ok')) return PayBrand.gpay;
  return null;
}

const _white = Color(0xFFFFFFFF);

/// A rounded tile (icon-tile radius at the standard 40 px) that holds a mark.
class _Tile extends StatelessWidget {
  const _Tile({
    required this.size,
    required this.color,
    required this.child,
    this.ring = false,
  });

  final double size;
  final Color color;
  final bool ring;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: ShapeDecoration(
        color: color,
        shape: cruShape(
          size / 4,
          side: ring ? BorderSide(color: c.hairline) : BorderSide.none,
        ),
      ),
      child: child,
    );
  }
}

/// The mark of one payment app, in its own colours.
class PayBrandIcon extends StatelessWidget {
  const PayBrandIcon(this.brand, {super.key, this.size = 40});

  final PayBrand brand;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      image: true,
      label: brand.label,
      child: ExcludeSemantics(
        child: switch (brand) {
          PayBrand.gpay => _Tile(
            size: size,
            color: _white,
            ring: true,
            child: CustomPaint(
              size: Size.square(size),
              painter: const _GooglePainter(),
            ),
          ),
          PayBrand.phonepe => _Tile(
            size: size,
            color: const Color(0xFF5F259F),
            child: Text(
              'पे',
              style: TextStyle(
                color: _white,
                fontSize: size * 0.46,
                fontWeight: FontWeight.w800,
                height: 1,
              ),
            ),
          ),
          PayBrand.paytm => _Tile(
            size: size,
            color: _white,
            ring: true,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: size * 0.08),
              child: FittedBox(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: 'pay',
                        style: TextStyle(color: Color(0xFF002E6E)),
                      ),
                      TextSpan(
                        text: 'tm',
                        style: TextStyle(color: Color(0xFF00BAF2)),
                      ),
                    ],
                  ),
                  style: TextStyle(
                    fontSize: size * 0.3,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    height: 1,
                  ),
                ),
              ),
            ),
          ),
          PayBrand.bhim => _Tile(
            size: size,
            color: _white,
            ring: true,
            child: CustomPaint(
              size: Size.square(size),
              painter: const _ArrowPainter(
                first: Color(0xFFF58220),
                second: Color(0xFF138808),
              ),
            ),
          ),
          PayBrand.upi => _Tile(
            size: size,
            color: _white,
            ring: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'UPI',
                  style: TextStyle(
                    color: const Color(0xFF3D3D3D),
                    fontSize: size * 0.27,
                    fontWeight: FontWeight.w800,
                    fontStyle: FontStyle.italic,
                    letterSpacing: -0.3,
                    height: 1,
                  ),
                ),
                SizedBox(width: size * 0.03),
                CustomPaint(
                  size: Size(size * 0.16, size * 0.3),
                  painter: const _ArrowPainter(
                    first: Color(0xFFF58220),
                    second: Color(0xFF138808),
                    compact: true,
                  ),
                ),
              ],
            ),
          ),
        },
      ),
    );
  }
}

/// A bank's colours and short name on a tile, found from the name the clinic
/// typed in Settings. Falls back to a plain bank icon when it isn't one of
/// the common ones.
class BankMark extends StatelessWidget {
  const BankMark({super.key, required this.bankName, this.size = 40});

  final String bankName;
  final double size;

  // (words to look for, short name, colour). First match wins.
  static const _banks = <(List<String>, String, Color)>[
    (['hdfc'], 'HDFC', Color(0xFF004C8F)),
    (['state bank', 'sbi'], 'SBI', Color(0xFF1F5AA6)),
    (['icici'], 'ICICI', Color(0xFFF37E20)),
    (['axis'], 'AXIS', Color(0xFF97144D)),
    (['kotak'], 'KOTAK', Color(0xFFED1C24)),
    (['punjab national', 'pnb'], 'PNB', Color(0xFFA20A3A)),
    (['baroda'], 'BoB', Color(0xFFF26A21)),
    (['canara'], 'CANARA', Color(0xFF0076BA)),
    (['union bank'], 'UNION', Color(0xFFD2232A)),
    (['idfc'], 'IDFC', Color(0xFF9C1D26)),
    (['yes bank'], 'YES', Color(0xFF0072BC)),
    (['indusind'], 'IND', Color(0xFF8B1A2F)),
    (['federal'], 'FED', Color(0xFF0060AA)),
    (['bank of india'], 'BOI', Color(0xFF00569D)),
    (['indian bank'], 'IB', Color(0xFF1B3F8B)),
    (['central bank'], 'CBI', Color(0xFFD71920)),
    (['idbi'], 'IDBI', Color(0xFF00836C)),
  ];

  @override
  Widget build(BuildContext context) {
    final name = bankName.toLowerCase();
    for (final (words, short, color) in _banks) {
      if (words.any(name.contains)) {
        return Semantics(
          image: true,
          label: bankName,
          child: ExcludeSemantics(
            child: _Tile(
              size: size,
              color: color,
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: size * 0.08),
                child: FittedBox(
                  child: Text(
                    short,
                    style: TextStyle(
                      color: _white,
                      fontSize: size * 0.28,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.2,
                      height: 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      }
    }
    final c = context.cru;
    return _Tile(
      size: size,
      color: c.inset,
      child: CruIcon(CruIcons.bank, size: size * 0.5, color: c.label2),
    );
  }
}

/// The apps a clinic can open to show its own QR, four marks to a tile.
class PayAppsCluster extends StatelessWidget {
  const PayAppsCluster({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final inner = size * 0.4;
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.06),
      decoration: ShapeDecoration(color: c.inset, shape: cruShape(size / 4)),
      child: Wrap(
        alignment: WrapAlignment.center,
        runAlignment: WrapAlignment.center,
        spacing: size * 0.04,
        runSpacing: size * 0.04,
        children: [
          for (final b in const [
            PayBrand.gpay,
            PayBrand.phonepe,
            PayBrand.paytm,
            PayBrand.bhim,
          ])
            PayBrandIcon(b, size: inner),
        ],
      ),
    );
  }
}

/// The multicolour "G": four arcs and the blue bar.
class _GooglePainter extends CustomPainter {
  const _GooglePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final centre = Offset(s / 2, s / 2);
    final r = s * 0.25;
    final w = s * 0.13;
    final rect = Rect.fromCircle(center: centre, radius: r);
    double rad(double degrees) => degrees * math.pi / 180;
    Paint stroke(Color color) => Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..isAntiAlias = true;

    // Degrees clockwise from 3 o'clock: the gap is the upper right.
    canvas.drawArc(rect, rad(215), rad(100), false, stroke(const Color(0xFFEA4335)));
    canvas.drawArc(rect, rad(135), rad(80), false, stroke(const Color(0xFFFBBC05)));
    canvas.drawArc(rect, rad(45), rad(90), false, stroke(const Color(0xFF34A853)));
    canvas.drawArc(rect, rad(0), rad(45), false, stroke(const Color(0xFF4285F4)));
    canvas.drawRect(
      Rect.fromLTRB(
        centre.dx,
        centre.dy - w / 2,
        centre.dx + r + w / 2,
        centre.dy + w / 2,
      ),
      Paint()..color = const Color(0xFF4285F4),
    );
  }

  @override
  bool shouldRepaint(_GooglePainter old) => false;
}

/// Two slanted bars side by side: the arrow in the BHIM and UPI marks.
class _ArrowPainter extends CustomPainter {
  const _ArrowPainter({
    required this.first,
    required this.second,
    this.compact = false,
  });

  final Color first;
  final Color second;
  final bool compact;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    // The mark sits in the middle half of a tile; the compact one fills its box.
    final x0 = compact ? 0.0 : w * 0.24;
    final y0 = compact ? 0.0 : h * 0.22;
    final mw = compact ? w : w * 0.52;
    final mh = compact ? h : h * 0.56;
    final bar = mw * 0.4;
    final slant = mw * 0.25;
    Path barAt(double left) => Path()
      ..moveTo(x0 + left, y0 + mh)
      ..lineTo(x0 + left + slant, y0)
      ..lineTo(x0 + left + slant + bar, y0)
      ..lineTo(x0 + left + bar, y0 + mh)
      ..close();
    canvas.drawPath(barAt(0), Paint()..color = first);
    canvas.drawPath(barAt(mw * 0.45), Paint()..color = second);
  }

  @override
  bool shouldRepaint(_ArrowPainter old) =>
      old.first != first || old.second != second || old.compact != compact;
}
