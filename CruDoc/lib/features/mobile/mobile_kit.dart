import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/core/errors/queue_exceptions.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'dart:math' as math;
import 'package:inspire_blur/inspire_blur.dart';
import 'package:doctor_management_app/core/services/low_end_mode.dart';
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/ios_style.dart';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_backdrop.dart';
import 'package:doctor_management_app/core/ui/floating_round.dart';
import 'package:doctor_management_app/core/ui/phone_page_header.dart';
import 'package:doctor_management_app/core/ui/tone_tile.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/shared/widgets/search_lift.dart';

/// The phone's five tabs, in bottom-nav order. Revenue lives inside
/// More (see [mobileRevenueOpenProvider]); its tab slot is Tasks.
abstract final class MobileTab {
  static const home = 0;
  static const schedule = 1;
  static const patients = 2;
  static const tasks = 3;
  static const more = 4;
  static const count = 5;
}

/// True while More shows Revenue in place of its own list (the revenue
/// card opened). The More screen animates between the two when this
/// changes; Back (the page's button or the system gesture) sets it false.
final mobileRevenueOpenProvider = StateProvider<bool>((ref) => false);

/// Opens Revenue inside More from anywhere on the phone (Home's
/// Collected tile, shared actions that used to jump to the Revenue tab).
void openMobileRevenue(WidgetRef ref) {
  ref.read(mobileRevenueOpenProvider.notifier).state = true;
  ref.read(mobileTabSwitcherProvider)?.call(MobileTab.more);
}

/// Switches the phone's tab while the mobile shell is on screen; null
/// otherwise (desktop, sign-in).
final mobileTabSwitcherProvider = StateProvider<void Function(int tab)?>(
  (ref) => null,
);

/// The tab the phone is showing.
final mobileCurrentTabProvider = StateProvider<int>((ref) => MobileTab.home);

/// The phone palette (from the reference design): Neon Blue for every
/// action, Penn Blue for the darkest surfaces, Lavender and Periwinkle
/// for soft fills.
abstract final class MobileBlue {
  static const Color neon = Color(0xFF3960FB);
  static const Color deep = Color(0xFF2B4BDB);
  static const Color penn = Color(0xFF142258);
  static const Color lavender = Color(0xFFEBEFFF);
  static const Color periwinkle = Color(0xFFC2CEFE);

  /// Hairline around inner field boxes on white cards.
  static const Color field = Color(0xFFE6EAF4);
}

/// Phone spacing that depends on the device: room for the island at the
/// top, the blue band behind each header and the floating nav at the
/// bottom.
abstract final class MobileMetrics {
  /// Side margin of every phone page.
  static const double gutter = 16;

  /// The floating nav's height.
  static const double navHeight = 64;

  /// Status bar height, or the island's room in a narrow desktop window.
  static double _status(BuildContext context) {
    final pad = MediaQuery.paddingOf(context).top;
    return pad >= 20 ? pad : 44;
  }

  /// Where page content starts.
  static double top(BuildContext context) => _status(context) + CruSpace.s12;

  /// Gap between the nav and the bottom of the screen.
  static double navBottom(BuildContext context) =>
      math.max(MediaQuery.paddingOf(context).bottom, CruSpace.s10) +
      CruSpace.s6;

  /// How far above the nav the glass blur fades in.
  static const double blurRamp = 96;

  static double blurHeight(BuildContext context) =>
      navHeight + navBottom(context) + blurRamp;

  /// Scroll padding so the last row clears the whole blur zone under the
  /// floating nav and is never covered by it at the end of a scroll.
  static double bottom(BuildContext context) => blurHeight(context);
}

/// Glass under the floating nav: page content passing beneath it is
/// frosted, not washed out, with no colour veil. Above the nav the blur
/// fades in continuously (inspire_blur's shader picks the blur per pixel
/// row), strongest at the foot so it wraps the pill. Low-end mode
/// skips it. Never takes taps. Place it in the Stack just before the
/// nav's Positioned.
class MobileNavBlur extends StatelessWidget {
  const MobileNavBlur({super.key, this.visible = true});

  /// False fades the blur away (the nav is sliding off).
  final bool visible;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      height: MobileMetrics.blurHeight(context),
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: CruMotion.of(context, CruMotion.standard),
          curve: Curves.easeOutCubic,
          child: LowEndMode.enabled.value
              ? const SizedBox.expand()
              // Soft: sigma 14, strongest at the screen's foot and fading
              // out over the whole zone.
              : Inspire.backdropBlur(
                  clipBehavior: Clip.hardEdge,
                  config: InspireBlurConfig.bottomToTop(sigma: 14),
                ),
        ),
      ),
    );
  }
}

/// The phone's type scale: Geist, kept light like the reference. Titles
/// are medium or semibold, everything else regular; size and colour do
/// the ranking, not heavy weights.
abstract final class MobileType {
  static const String _f = CruType.family;
  static const List<FontFeature> _tab = CruType.tabular;

  static const largeTitle = TextStyle(
    fontFamily: _f,
    fontSize: 28,
    height: 34 / 28,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.5,
  );
  static const title = TextStyle(
    fontFamily: _f,
    fontSize: 21,
    height: 27 / 21,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.3,
  );
  static const title2 = TextStyle(
    fontFamily: _f,
    fontSize: 18,
    height: 24 / 18,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
  );
  static const metric = TextStyle(
    fontFamily: _f,
    fontSize: 24,
    height: 30 / 24,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.4,
    fontFeatures: _tab,
  );
  static const metricSuffix = TextStyle(
    fontFamily: _f,
    fontSize: 15,
    height: 30 / 15,
    fontWeight: FontWeight.w400,
    fontFeatures: _tab,
  );

  /// Sheet titles.
  static const headline = TextStyle(
    fontFamily: _f,
    fontSize: 17,
    height: 22 / 17,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.2,
  );

  /// Names and row titles.
  static const row = TextStyle(
    fontFamily: _f,
    fontSize: 15.5,
    height: 21 / 15.5,
    fontWeight: FontWeight.w500,
  );
  static const callout = TextStyle(
    fontFamily: _f,
    fontSize: 15,
    height: 20 / 15,
    fontWeight: FontWeight.w500,
  );
  static const text = TextStyle(
    fontFamily: _f,
    fontSize: 15,
    height: 21 / 15,
    fontWeight: FontWeight.w400,
  );

  /// Second lines under a title.
  static const subhead = TextStyle(
    fontFamily: _f,
    fontSize: 13.5,
    height: 19 / 13.5,
    fontWeight: FontWeight.w400,
  );
  static const caption = TextStyle(
    fontFamily: _f,
    fontSize: 12.5,
    height: 17 / 12.5,
    fontWeight: FontWeight.w400,
  );

  /// The day number in the calendar strip: a notch above a row title so
  /// the date reads before anything else in the cell.
  static const date = TextStyle(
    fontFamily: _f,
    fontSize: 17,
    height: 1,
    fontWeight: FontWeight.w500,
  );

  /// The time at the head of a schedule row: larger and semibold, so the
  /// day reads as a timeline down the left edge.
  static const rowTime = TextStyle(
    fontFamily: _f,
    fontSize: 16,
    height: 21 / 16,
    fontWeight: FontWeight.w600,
  );

  /// A tiny tag riding on a row's second line ("New patient").
  static const tag = TextStyle(
    fontFamily: _f,
    fontSize: 10.5,
    height: 14 / 10.5,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.1,
  );

  /// Pills, tiny labels.
  static const micro = TextStyle(
    fontFamily: _f,
    fontSize: 12,
    height: 16 / 12,
    fontWeight: FontWeight.w500,
  );
  static const chip = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    height: 18 / 14,
    fontWeight: FontWeight.w400,
  );
  static const dateLine = TextStyle(
    fontFamily: _f,
    fontSize: 14,
    height: 19 / 14,
    fontWeight: FontWeight.w400,
  );

  /// Card headings ("Quick actions").
  static const groupLabel = TextStyle(
    fontFamily: _f,
    fontSize: 16,
    height: 22 / 16,
    fontWeight: FontWeight.w600,
    letterSpacing: -0.1,
  );
  static const input = TextStyle(
    fontFamily: _f,
    fontSize: 15,
    height: 21 / 15,
    fontWeight: FontWeight.w400,
  );

  /// The blue capsule's label, in capitals like the reference.
  static const button = TextStyle(
    fontFamily: _f,
    fontSize: 15.5,
    height: 21 / 15.5,
    fontWeight: FontWeight.w600,
  );
}

/// Soft tints for icon tiles. The phone uses a few more colours than the
/// desktop to tell tasks apart at a glance; each is one quiet tint with a
/// strong glyph, so a grid reads calm rather than loud.
enum MobileTone {
  blue(TileTone.story),
  sky(TileTone.range),
  indigo(TileTone.opinion),
  teal(TileTone.chat),
  green(TileTone.treat),
  amber(TileTone.safety),
  violet(TileTone.ai),
  slate(TileTone.tests),
  pink(TileTone.health);

  const MobileTone(this.tile);

  /// Its icon tile's colour.
  final TileTone tile;
}

/// (fill, glyph) for [tone] in the current appearance.
(Color, Color) mobileTone(CruColors c, MobileTone tone) {
  final eve = c.isEvening;
  return switch (tone) {
    MobileTone.blue =>
      eve
          ? (const Color(0x383960FB), CruBrand.ink300)
          : (MobileBlue.lavender, MobileBlue.neon),
    MobileTone.sky =>
      eve
          ? (const Color(0x2E38BDF8), const Color(0xFF7DD3FC))
          : (const Color(0xFFE2F2FD), const Color(0xFF0369A1)),
    MobileTone.indigo =>
      eve
          ? (const Color(0x336366F1), const Color(0xFFA5B4FC))
          : (const Color(0xFFECEBFD), const Color(0xFF4338CA)),
    MobileTone.teal =>
      eve
          ? (const Color(0x2914B8A6), const Color(0xFF5EEAD4))
          : (const Color(0xFFDDF4F1), const Color(0xFF0F766E)),
    MobileTone.green =>
      eve
          ? (const Color(0x2930D158), const Color(0xFF4ADE80))
          : (const Color(0xFFE2F5E7), const Color(0xFF15803D)),
    MobileTone.amber =>
      eve
          ? (const Color(0x29FF9F0A), const Color(0xFFFFB340))
          : (const Color(0xFFFFF0DB), const Color(0xFFB45309)),
    MobileTone.violet =>
      eve
          ? (const Color(0x2EB98CEA), const Color(0xFFCDB0F2))
          : (const Color(0xFFF2EAFB), const Color(0xFF7E3FC2)),
    MobileTone.slate => (c.inset, c.label2),
    MobileTone.pink =>
      eve
          ? (const Color(0x33F2307F), const Color(0xFFFF9CC4))
          : (const Color(0xFFFDE7F0), const Color(0xFFB4205F)),
  };
}

/// Marks the tabs (not pushed pages) as sitting on the tab background,
/// so their headers can follow the Day look's ink.
class MobileTabSurface extends InheritedWidget {
  const MobileTabSurface({super.key, required super.child});

  static bool on(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MobileTabSurface>() != null;

  @override
  bool updateShouldNotify(MobileTabSurface oldWidget) => false;
}

/// Marks a screen that draws its own dark background (Schedule), so the
/// header and its buttons take light ink there.
class MobileOnDarkScope extends InheritedWidget {
  const MobileOnDarkScope({super.key, required super.child});

  static bool on(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MobileOnDarkScope>() != null;

  @override
  bool updateShouldNotify(MobileOnDarkScope oldWidget) => false;
}

/// True when text and glyphs straight on the background need to be
/// light: always in Evening; in Day on the tabs when the Day look is dark
/// at the top (pushed pages stay light, with dark text).
bool mobileOnDark(BuildContext context) =>
    context.cru.isEvening ||
    MobileOnDarkScope.on(context) ||
    (kMobileDayLook.darkHeader && MobileTabSurface.on(context));

/// Text and glyphs at the top of every tab: white on a dark background,
/// dark on a light one.
Color mobileInk(BuildContext context) =>
    mobileOnDark(context) ? Colors.white : context.cru.label;

/// The edge on cards, fields and chips: a hairline; the soft lift under a
/// card does the rest.
BorderSide mobileBorder(CruColors c) => BorderSide(color: c.cardBorder);

/// Light taps that confirm what a gesture did.
abstract final class MobileHaptics {
  static void select() => HapticFeedback.selectionClick();
  static void tap() => HapticFeedback.lightImpact();
  static void commit() => HapticFeedback.mediumImpact();
}

/// Pushes [page] over the whole phone screen. It slides in
/// and can be swiped back from the left edge on every phone.
Future<T?> pushMobile<T>(BuildContext context, Widget page) => Navigator.of(
  context,
  rootNavigator: true,
).push<T>(CruPageRoute<T>(builder: (_) => page));

/// The root navigator's context: dialogs and sheets open from there.
BuildContext mobileRoot(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).context;

void mobileSay(BuildContext context, String message) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showIsland(
      SnackBar(content: Text(message), behavior: SnackBarBehavior.floating),
    );
}

/// Runs one queue change and says [done] with Undo, or why it failed. The
/// row that asked may be gone by then, so nothing is read from it after.
/// True when it went through.
Future<bool> mobileQueueAction(
  BuildContext context,
  QueueRepository repo,
  Future<void> Function() action,
  String done, {
  Iterable<String> entryIds = const [],
  Iterable<String> visitIds = const [],
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final (_, undo) = await repo.undoable(
      action,
      entryIds: entryIds,
      visitIds: visitIds,
    );
    AppNotices.undo(done, undo?.apply, messenger: messenger);
    return true;
  } catch (e, st) {
    debugPrint('queue action failed: $e\n$st');
    messenger
      ?..hideCurrentSnackBar()
      ..showIsland(
        SnackBar(
          content: Text(
            e is QueueException
                ? e.message
                : "Couldn't complete that. Try again.",
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    return false;
  }
}

/// The top of every tab, on the blue: an optional quiet line, a white
/// title and an optional action on the right.
class MobileHeader extends StatelessWidget {
  const MobileHeader({
    super.key,
    required this.title,
    this.titleTrailing,
    this.onTitleTap,
    this.overline,
    this.subtitle,
    this.trailing,
    this.pushed = false,
  });

  final String title;
  final Widget? titleTrailing;
  final VoidCallback? onTitleTap;
  final String? overline;
  final String? subtitle;
  final Widget? trailing;

  /// On a pushed page, under its back link: no status bar room.
  final bool pushed;

  @override
  Widget build(BuildContext context) {
    final ink = mobileInk(context);
    final soft = ink.withValues(alpha: 0.62);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        pushed ? MobileMetrics.gutter : MobileMetrics.gutter + CruSpace.s2,
        pushed ? CruSpace.s8 : MobileMetrics.top(context),
        MobileMetrics.gutter,
        0,
      ),
      child: PhoneHeaderRow(
        text: [
          if (overline != null) ...[
            Text(overline!, style: MobileType.dateLine.tint(soft)),
            const SizedBox(height: CruSpace.s2),
          ],
          GestureDetector(
            onTap: onTitleTap,
            behavior: HitTestBehavior.opaque,
            child: ConstrainedBox(
              constraints: onTitleTap != null
                  ? const BoxConstraints(minWidth: 44, minHeight: 44)
                  : const BoxConstraints(),
              child: Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                heightFactor: 1,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: MobileType.largeTitle.tint(ink),
                      ),
                    ),
                    if (titleTrailing != null) ...[
                      const SizedBox(width: CruSpace.s8),
                      titleTrailing!,
                    ],
                  ],
                ),
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: CruSpace.s2),
            Text(
              subtitle!,
              style: MobileType.subhead.tabular.tint(
                MobileOnDarkScope.on(context)
                    ? Colors.white.withValues(alpha: 0.75)
                    : context.cru.label2,
              ),
            ),
          ],
        ],
        actions: [
          if (trailing != null)
            Padding(
              padding: const EdgeInsets.only(left: CruSpace.s12),
              child: trailing!,
            ),
        ],
      ),
    );
  }
}

/// A 44 px round button on the canvas: white, or blue with a white glyph
/// for the page's one "add" ([primary]).
class MobileCircleButton extends StatelessWidget {
  const MobileCircleButton({
    super.key,
    required this.icon,
    required this.onPressed,
    required this.semanticLabel,
    this.filled = true,
    this.primary = false,
    this.size = 44,
  });

  final CruIconData icon;
  final VoidCallback? onPressed;
  final String semanticLabel;

  /// Solid rather than see-through.
  final bool filled;

  /// The page's one "add".
  final bool primary;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onPressed == null
          ? null
          : () {
              MobileHaptics.tap();
              onPressed!();
            },
      semanticLabel: semanticLabel,
      builder: (context, hovered) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: primary
              ? MobileBlue.neon
              : filled
              ? c.surface
              : (mobileOnDark(context) ? Colors.white : MobileBlue.neon)
                    .withValues(alpha: 0.18),
          border: filled && !primary && c.isEvening
              ? Border.all(color: c.separator)
              : null,
          boxShadow: [
            BoxShadow(
              color: MobileBlue.neon.withValues(alpha: filled ? 0.25 : 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: CruIcon(
          icon,
          size: 21,
          strokeWidth: 2,
          color: primary
              ? CruBrand.white
              : filled
              ? (MobileOnDarkScope.on(context) ? MobileBlue.neon : c.label)
              : mobileInk(context),
        ),
      ),
    );
  }
}

/// The phone's filled action: a solid blue capsule.
class MobilePrimaryButton extends StatelessWidget {
  const MobilePrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.fill = MobileBlue.neon,
    this.ink = Colors.white,
  });

  final String label;
  final VoidCallback? onPressed;
  final CruIconData? icon;

  /// Other shades, for a page that is not white.
  final Color fill, ink;

  @override
  Widget build(BuildContext context) {
    return CruPressable(
      onTap: onPressed == null
          ? null
          : () {
              MobileHaptics.commit();
              onPressed!();
            },
      semanticLabel: label,
      builder: (context, _) => Container(
        height: 50,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s20),
        decoration: ShapeDecoration(
          shape: const StadiumBorder(),
          color: fill,
          shadows: [
            BoxShadow(
              color: fill.withValues(alpha: 0.22),
              blurRadius: 14,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              CruIcon(icon!, size: 15, strokeWidth: 2.2, color: ink),
              const SizedBox(width: CruSpace.s8),
            ],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: MobileType.button.tint(ink),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A rounded box inside a white card holding one fact: a small grey
/// label over its value (the reference's From / Departure fields).
class MobileField extends StatelessWidget {
  const MobileField({super.key, this.label, required this.child});

  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Text(label!, style: MobileType.caption.tint(c.label3)),
          ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: ShapeDecoration(
            color: c.surface,
            shape: cruShape(CruRadius.control + 2, side: mobileBorder(c)),
          ),
          child: child,
        ),
      ],
    );
  }
}

/// A white card: no outline in Day, just a soft blue-tinted lift off the
/// canvas; Evening keeps the hairline and no shadow.
class MobileCard extends StatelessWidget {
  const MobileCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;

  static const double radius = 20;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final card = DecoratedBox(
      decoration: ShapeDecoration(
        shape: cruShape(radius),
        shadows: c.isEvening
            ? const []
            : [
                BoxShadow(
                  color: const Color(0xFF1D3591).withValues(alpha: 0.06),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
      ),
      // The border is painted over the content: full-width rows paint
      // their own surface and would otherwise hide it along the sides.
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: ShapeDecoration(
          shape: cruShape(radius, side: mobileBorder(c)),
        ),
        child: ClipRSuperellipse(
          borderRadius: BorderRadius.circular(radius),
          child: ColoredBox(
            color: c.surface,
            child: Padding(padding: padding, child: child),
          ),
        ),
      ),
    );
    if (onTap == null) return card;
    return CruPressable(
      onTap: () {
        MobileHaptics.tap();
        onTap!();
      },
      builder: (context, hovered) => card,
    );
  }
}

/// A person's photo (when available) or monogram in a double ring: a thin gap
/// in the page colour, then a ring in the person's own colour that sweeps into
/// a lighter tint of it. [size] is the inner circle's size; the rings add 9 px.
class MobileAvatar extends StatelessWidget {
  const MobileAvatar({
    super.key,
    required this.name,
    this.size = 40,
    this.pending = false,
    this.patientId,
  });

  final String name;
  final double size;

  /// The record is still missing details: the ring turns amber (waiting)
  /// instead of carrying the name's own colour.
  final bool pending;

  /// When provided, loads and shows the patient's profile photo, falling back
  /// to the monogram when none exists or while loading.
  final String? patientId;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final (base, _) = pending
        ? (c.amber, c.amber)
        : CruMonogram.vibrantColorsOf(name, c.isEvening);
    final hsl = HSLColor.fromColor(base);
    final vivid = hsl
        .withSaturation((hsl.saturation + 0.2).clamp(0.0, 1.0))
        .withLightness(0.55)
        .toColor();
    final light = Color.lerp(vivid, Colors.white, 0.5)!;
    final ring = size >= 48 ? 3.0 : 2.5;
    final gap = size >= 48 ? 2.5 : 2.0;
    final fallback = CruMonogram(name: name, size: size, showRing: false);
    return Container(
      padding: EdgeInsets.all(ring),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: SweepGradient(
          startAngle: 0,
          endAngle: 6.2832,
          transform: const GradientRotation(-1.2),
          colors: [vivid, light, vivid, vivid],
          stops: const [0, 0.22, 0.5, 1],
        ),
      ),
      child: Container(
        padding: EdgeInsets.all(gap),
        decoration: BoxDecoration(shape: BoxShape.circle, color: c.surface),
        child: MobilePatientPhotoCircle(
          patientId: patientId,
          size: size,
          fallback: fallback,
        ),
      ),
    );
  }
}

/// Round patient photo of [size], falling back to [fallback] while loading,
/// on error, or when [patientId] has no photo.
class MobilePatientPhotoCircle extends ConsumerWidget {
  const MobilePatientPhotoCircle({
    super.key,
    required this.patientId,
    required this.size,
    required this.fallback,
  });

  final String? patientId;
  final double size;
  final Widget fallback;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = patientId?.trim() ?? '';
    if (id.isEmpty) return fallback;
    final provider = ref.watch(patientProfilePhotoImageProvider(id)).value;
    if (provider == null) return fallback;
    final px = (size * MediaQuery.devicePixelRatioOf(context) * 2).round();
    final resized = ResizeImage.resizeIfNeeded(
      px > 0 ? px : null,
      null,
      provider,
    );
    return ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Image(
          image: resized,
          width: size,
          height: size,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          frameBuilder: (_, child, frame, sync) =>
              (sync || frame != null) ? child : fallback,
          errorBuilder: (_, _, _) => fallback,
        ),
      ),
    );
  }
}

/// A glyph in its own colour, or its state's, on a white tile.
class MobileIconTile extends StatelessWidget {
  const MobileIconTile({
    super.key,
    required this.icon,
    this.tone,
    this.size = CruSize.iconTile,
  });

  final CruIconData icon;

  /// Only to say a state; left out, the icon's own colour.
  final MobileTone? tone;
  final double size;

  @override
  Widget build(BuildContext context) =>
      ToneTile(icon: icon, tone: tone?.tile, size: size);
}

/// A small status pill in a [MobileTone]. [large] is for a card's
/// heading row, where the pill stands beside a title rather than inside
/// a row.
class MobilePill extends StatelessWidget {
  const MobilePill(
    this.text, {
    super.key,
    required this.tone,
    this.icon,
    this.large = false,
  });

  final String text;
  final MobileTone tone;
  final CruIconData? icon;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = mobileTone(context.cru, tone);
    return Container(
      height: large ? 30 : 27,
      padding: EdgeInsets.symmetric(
        horizontal: large ? CruSpace.s12 : CruSpace.s10,
      ),
      decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            CruIcon(icon!, size: large ? 14 : 13, strokeWidth: 2.4, color: fg),
            const SizedBox(width: CruSpace.s4),
          ],
          Text(
            text,
            style: (large ? MobileType.subhead.w600 : MobileType.micro.w600)
                .tabular
                .tint(fg),
          ),
        ],
      ),
    );
  }
}

/// One tappable row in a card. A long press opens [onLongPress] (an
/// actions sheet) with a firm tap so it is felt, not just seen.
class MobileRow extends StatelessWidget {
  const MobileRow({
    super.key,
    required this.title,
    this.leading,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.titleStyle,
    this.titleEmphasis,
    this.titleMaxLines = 1,
    this.subtitleMaxLines = 1,
    this.padding = const EdgeInsets.symmetric(
      horizontal: CruSpace.s16,
      vertical: CruSpace.s14,
    ),
    this.chevron = false,
  });

  final Widget? leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final TextStyle? titleStyle;

  /// A run inside [title] that keeps the full row weight while the rest
  /// of the line reads lighter — a patient's name in a sentence.
  final String? titleEmphasis;

  /// null lets the line wrap as far as it needs; 1 is the usual single
  /// line with an ellipsis.
  final int? titleMaxLines;
  final int? subtitleMaxLines;
  final EdgeInsetsGeometry padding;

  /// Opens another page (iOS-style ›).
  final bool chevron;

  /// The title line. With [titleEmphasis] it becomes one line of mixed
  /// weights: the named run stays strong, the sentence around it does
  /// not.
  Widget _title(CruColors c) {
    final base = titleStyle ?? MobileType.row.tint(c.label);
    final overflow = titleMaxLines == null
        ? TextOverflow.clip
        : TextOverflow.ellipsis;
    final mark = titleEmphasis?.trim() ?? '';
    final at = mark.isEmpty ? -1 : title.indexOf(mark);
    if (at < 0) {
      return Text(
        title,
        maxLines: titleMaxLines,
        overflow: overflow,
        style: base,
      );
    }
    final strong = MobileType.row.tint(c.label);
    return Text.rich(
      TextSpan(
        children: [
          if (at > 0) TextSpan(text: title.substring(0, at)),
          TextSpan(text: title.substring(at, at + mark.length), style: strong),
          TextSpan(text: title.substring(at + mark.length)),
        ],
      ),
      style: base,
      maxLines: titleMaxLines,
      overflow: overflow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Material(
      color: c.surface,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress == null
            ? null
            : () {
                MobileHaptics.commit();
                onLongPress!();
              },
        splashFactory: NoSplash.splashFactory,
        highlightColor: c.hoverFill,
        child: Padding(
          padding: padding,
          child: Row(
            // A row that can wrap hangs everything off its first line,
            // so the mark and the time stay level with the name.
            crossAxisAlignment: titleMaxLines == 1
                ? CrossAxisAlignment.center
                : CrossAxisAlignment.start,
            children: [
              if (leading != null) ...[
                leading!,
                const SizedBox(width: CruSpace.s12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _title(c),
                    if (subtitle != null) ...[
                      const SizedBox(height: CruSpace.s2),
                      Text(
                        subtitle!,
                        maxLines: subtitleMaxLines,
                        overflow: subtitleMaxLines == null
                            ? TextOverflow.clip
                            : TextOverflow.ellipsis,
                        style: MobileType.caption.tint(c.label2),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: CruSpace.s10),
                trailing!,
              ],
              if (chevron) ...[
                const SizedBox(width: CruSpace.s8),
                CruIcon(
                  CruIcons.chevronRight,
                  size: 16,
                  strokeWidth: 2,
                  color: c.label3,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A card's heading ("Quick actions") with an optional quiet link on the
/// right ("See all"), like the reference's "Flight Coupons!  See more".
class MobileGroupTitle extends StatelessWidget {
  const MobileGroupTitle(
    this.title, {
    super.key,
    this.action,
    this.onAction,
    this.onBackground = false,
  });

  final String title;
  final String? action;
  final VoidCallback? onAction;

  /// Straight on the page background rather than inside a card: takes the
  /// background's ink.
  final bool onBackground;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: MobileType.groupLabel.tint(
                onBackground ? mobileInk(context) : c.label,
              ),
            ),
          ),
          if (action != null)
            CruLink(
              label: action!,
              onPressed: onAction,
              style: MobileType.caption.copyWith(
                fontWeight: FontWeight.w500,
                color: MobileBlue.neon,
              ),
            ),
        ],
      ),
    );
  }
}

/// Rows in one card with hairlines between them, with an optional small
/// heading (and link) or a custom header at the top of the card.
class MobileRowGroup extends StatelessWidget {
  const MobileRowGroup({
    super.key,
    required this.children,
    this.indent = 64,
    this.title,
    this.action,
    this.onAction,
    this.header,
  });

  final List<Widget> children;

  /// Where separators start (past the leading tile).
  final double indent;

  /// A quiet label above the rows ("Seen today").
  final String? title;

  /// A link beside [title] ("Schedule").
  final String? action;
  final VoidCallback? onAction;

  /// Anything else above the rows (a day and its counts).
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      child: MobileCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null)
              MobileGroupTitle(title!, action: action, onAction: onAction),
            ?header,
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) CruSeparator(indent: indent),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// What a swipe on a row does.
class MobileSwipeAction {
  const MobileSwipeAction({
    required this.label,
    required this.icon,
    required this.tone,
    required this.onCommit,
  });

  final String label;
  final CruIconData icon;
  final MobileTone tone;
  final Future<void> Function() onCommit;
}

/// A row that can be swiped to run an action: [action] on a right swipe,
/// [leftAction] on a left one. The action shows underneath as the row
/// slides, a firm tap marks the point of no return and letting go past it
/// runs the action. A direction with no action passes through, so the
/// tabs still change that way.
class MobileSwipeRow extends StatefulWidget {
  const MobileSwipeRow({
    super.key,
    required this.child,
    this.action,
    this.leftAction,
    this.edgeFraction,
  });

  final Widget child;

  /// When set (e.g. 0.2), a swipe only starts the row's actions if the touch
  /// begins in that outer share of the row's width: the left edge for the
  /// right swipe, the right edge for the left swipe. A touch in the middle
  /// passes through, so the tabs change normally. Null: the whole row.
  final double? edgeFraction;

  /// Runs on a right swipe. Null: right swipes pass through.
  final MobileSwipeAction? action;

  /// Runs on a left swipe. Null: left swipes pass through.
  final MobileSwipeAction? leftAction;

  @override
  State<MobileSwipeRow> createState() => _MobileSwipeRowState();
}

class _MobileSwipeRowState extends State<MobileSwipeRow>
    with SingleTickerProviderStateMixin {
  static const double _commitAt = 96;

  late final AnimationController _settle;

  @override
  void initState() {
    super.initState();
    _settle =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 260),
        )..addListener(
          () => setState(() => _dx = _settleFrom * (1 - _settle.value)),
        );
  }

  /// Positive: sliding right. Negative: sliding left.
  double _dx = 0;
  double _settleFrom = 0;
  bool _armed = false;

  @override
  void dispose() {
    _settle.dispose();
    super.dispose();
  }

  void _update(DragUpdateDetails d) {
    _settle.stop();
    final width = context.size?.width ?? 360;
    var next = _dx + d.delta.dx;
    if (widget.action == null) next = math.min(0.0, next);
    if (widget.leftAction == null) next = math.max(0.0, next);
    // Past the commit point the row follows less, like a rubber band.
    final limit = width * 0.62;
    final reach = next.abs();
    if (reach > limit) {
      next = next.sign * (limit + (reach - limit) * 0.25);
    }
    final armed = next.abs() >= _commitAt;
    if (armed != _armed) {
      armed ? MobileHaptics.commit() : MobileHaptics.select();
    }
    setState(() {
      _dx = next;
      _armed = armed;
    });
  }

  void _end([DragEndDetails? _]) {
    final commit = _armed
        ? (_dx > 0 ? widget.action : widget.leftAction)
        : null;
    _settleFrom = _dx;
    _armed = false;
    _settle.forward(from: 0);
    commit?.onCommit();
  }

  @override
  Widget build(BuildContext context) {
    final right = widget.action;
    final left = widget.leftAction;
    if (right == null && left == null) return widget.child;
    final c = context.cru;
    // The action being revealed: the right swipe's on the left edge, the
    // left swipe's on the right edge.
    final showing = _dx > 0 ? right : (_dx < 0 ? left : null);
    final onLeftEdge = _dx > 0;
    final (bg, fg) = showing == null
        ? (c.surface, c.label)
        : mobileTone(c, showing.tone);
    return RawGestureDetector(
      gestures: {
        _SwipeRecognizer:
            GestureRecognizerFactoryWithHandlers<_SwipeRecognizer>(
              () => _SwipeRecognizer(debugOwner: this),
              (r) => r
                // The device's touch slop, as the tab pager uses. Without it
                // the row waits for Flutter's larger default and the pager
                // always claims the swipe first.
                ..gestureSettings = MediaQuery.maybeGestureSettingsOf(context)
                ..allowRight = right != null
                ..allowLeft = left != null
                ..edgeFraction = widget.edgeFraction
                ..rowWidth = (() => context.size?.width)
                ..onUpdate = _update
                ..onEnd = _end
                ..onCancel = _end,
            ),
      },
      child: Stack(
        children: [
          if (showing != null)
            Positioned.fill(
              child: ColoredBox(
                color: _armed ? fg : bg,
                child: Align(
                  alignment: onLeftEdge
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: onLeftEdge ? CruSpace.s20 : 0,
                      right: onLeftEdge ? 0 : CruSpace.s20,
                    ),
                    child: Opacity(
                      opacity: (_dx.abs() / 48).clamp(0.0, 1.0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        textDirection: onLeftEdge
                            ? TextDirection.ltr
                            : TextDirection.rtl,
                        children: [
                          AnimatedScale(
                            scale: _armed ? 1.15 : 1,
                            duration: CruMotion.fast,
                            curve: CruMotion.curve,
                            child: CruIcon(
                              showing.icon,
                              size: 20,
                              strokeWidth: 2.2,
                              color: _armed ? c.surface : fg,
                            ),
                          ),
                          const SizedBox(width: CruSpace.s8),
                          Text(
                            showing.label,
                            style: MobileType.callout.tint(
                              _armed ? c.surface : fg,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Transform.translate(offset: Offset(_dx, 0), child: widget.child),
        ],
      ),
    );
  }
}

/// A horizontal drag that only claims the directions that have an action.
/// The others never win the gesture arena, so the tab pager behind takes
/// them.
class _SwipeRecognizer extends HorizontalDragGestureRecognizer {
  _SwipeRecognizer({super.debugOwner});

  bool allowRight = true;
  bool allowLeft = false;

  /// See [MobileSwipeRow.edgeFraction]. Null: no edge limit.
  double? edgeFraction;
  double? Function()? rowWidth;

  // Which swipes this touch may start, decided where it lands.
  bool _rightOk = true;
  bool _leftOk = true;

  Offset? _down;
  double _dx = 0;

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _rightOk = true;
    _leftOk = true;
    final edge = edgeFraction;
    final width = rowWidth?.call();
    if (edge != null && width != null && width > 0) {
      final x = event.localPosition.dx;
      _rightOk = x <= width * edge;
      _leftOk = x >= width * (1 - edge);
      // Middle of the row: never enter the arena, the pager takes it.
      if (!_rightOk && !_leftOk) return;
    }
    _down = event.position;
    _dx = 0;
    super.addAllowedPointer(event);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event is PointerMoveEvent && _down != null) {
      _dx = event.position.dx - _down!.dx;
    }
    super.handleEvent(event);
  }

  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) =>
      ((allowRight && _rightOk && _dx > 0) ||
          (allowLeft && _leftOk && _dx < 0)) &&
      super.hasSufficientGlobalDistanceToAccept(
        pointerDeviceKind,
        deviceTouchSlop,
      );
}

/// One choice in an actions sheet.
class MobileSheetAction {
  const MobileSheetAction({
    required this.label,
    required this.icon,
    this.tone,
    required this.onTap,
    this.destructive = false,
    this.detail,
  });

  final String label;
  final String? detail;
  final CruIconData icon;

  /// Only to say a state, or which one is picked; left out, the icon's own
  /// colour.
  final MobileTone? tone;

  /// Cancels or removes something: set apart below a separator.
  final bool destructive;
  final VoidCallback onTap;
}

/// The long-press sheet: who or what it is about, then what can be done.
Future<void> showMobileActionSheet(
  BuildContext context, {
  required String title,
  String? subtitle,
  Widget? leading,
  required List<MobileSheetAction> actions,
}) {
  final root = mobileRoot(context);
  if (iosStyle) {
    return showCruActions(
      root,
      title: subtitle != null ? '$title — $subtitle' : title,
      actions: [
        for (final a in actions)
          CruAction(
            label: a.label,
            destructive: a.destructive,
            onTap: () {
              MobileHaptics.tap();
              a.onTap();
            },
          ),
      ],
    );
  }
  return showCruSheet<void>(
    context: root,
    useRootNavigator: true,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.32),
    builder: (sheetContext) {
      final c = sheetContext.cru;
      return SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(
            CruSpace.s8,
            CruSpace.s8,
            CruSpace.s8,
            CruSpace.s8,
          ),
          clipBehavior: Clip.antiAlias,
          decoration: ShapeDecoration(color: c.surface, shape: cruShape(28)),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: CruSpace.s8),
              Center(
                child: Container(
                  width: 36,
                  height: 5,
                  decoration: ShapeDecoration(
                    color: c.track,
                    shape: const StadiumBorder(),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                child: Row(
                  children: [
                    if (leading != null) ...[
                      leading,
                      const SizedBox(width: CruSpace.s12),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MobileType.headline.tint(c.label),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: CruSpace.s2),
                            Text(
                              subtitle,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: MobileType.subhead.tint(c.label2),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const CruSeparator(),
              // A long list scrolls under the title.
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(
                    top: CruSpace.s6,
                    bottom: CruSpace.s10,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final a in actions) ...[
                        // Cancelling sits apart from the everyday actions.
                        if (a.destructive) const CruSeparator(indent: 70),
                        InkWell(
                          splashFactory: NoSplash.splashFactory,
                          highlightColor: c.hoverFill,
                          onTap: () {
                            MobileHaptics.tap();
                            Navigator.of(sheetContext).pop();
                            a.onTap();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: CruSpace.s10,
                            ),
                            child: Row(
                              children: [
                                ToneTile(
                                  icon: a.icon,
                                  tone: a.destructive
                                      ? TileTone.allergy
                                      : a.tone?.tile,
                                ),
                                const SizedBox(width: CruSpace.s14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        a.label,
                                        style: MobileType.row
                                            .copyWith(
                                              fontWeight: FontWeight.w500,
                                            )
                                            .tint(c.label),
                                      ),
                                      if (a.detail != null)
                                        Text(
                                          a.detail!,
                                          style: MobileType.caption.tint(
                                            c.label3,
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A pushed page that hosts a screen with its own header: a back link to
/// where it came from, then the screen.
class MobileHostPage extends StatelessWidget {
  const MobileHostPage({
    super.key,
    required this.child,
    this.backLabel = 'Back',
    this.wash,
    this.backBesideTitle = false,
  });

  final Widget child;

  /// Where Back goes, for screen readers.
  final String backLabel;

  /// Lights the page from the top in this colour, in place of the usual
  /// background.
  final TileTone? wash;

  /// Back shares the line of [child]'s own header, which must be the first
  /// thing on the screen (PhonePageHeader, DentalPageHeader, MobileHeader).
  final bool backBesideTitle;

  @override
  Widget build(BuildContext context) {
    void goBack() => Navigator.of(context).maybePop();
    final screen = MediaQuery.removePadding(
      context: context,
      removeTop: true,
      child: child,
    );
    final top = MediaQuery.paddingOf(context).top;
    final wash = this.wash;
    Widget lit(Widget page) => wash == null
        ? MobileBackdropPage(child: page)
        : ToneWashPage(tone: wash, child: page);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: lit(
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: (top >= 20 ? top : 44) + CruSpace.s4),
            Expanded(
              child: SearchLift(
                child: backBesideTitle
                    ? BackBesideTitle(
                        label: 'Back to $backLabel',
                        onBack: goBack,
                        child: screen,
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              MobileMetrics.gutter,
                              CruSpace.s4,
                              MobileMetrics.gutter,
                              CruSpace.s12,
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: FloatingRound(
                                icon: CruIcons.chevronLeft,
                                label: 'Back to $backLabel',
                                onTap: goBack,
                              ),
                            ),
                          ),
                          Expanded(child: screen),
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Selectable filter chip: white with dark text; the selected one Neon
/// Blue with white text.
class MobileChip extends StatelessWidget {
  const MobileChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.count,
    this.attention = false,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  /// Amber dot before the label: needs attention.
  final bool attention;

  @override
  Widget build(BuildContext context) {
    final fg = selected
        ? Colors.white
        : (context.cru.isEvening ? context.cru.label : MobileBlue.penn);
    final edge = mobileBorder(context.cru);
    return CruPressable(
      onTap: () {
        MobileHaptics.select();
        onTap();
      },
      semanticLabel: label,
      builder: (context, _) => AnimatedContainer(
        duration: CruMotion.of(context, CruMotion.fast),
        curve: CruMotion.curve,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: CruSpace.s14),
        decoration: ShapeDecoration(
          color: selected ? MobileBlue.neon : context.cru.surface,
          shape: StadiumBorder(
            side: selected ? const BorderSide(color: Colors.white) : edge,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (attention) ...[
              Container(
                width: 7,
                height: 7,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0xFFFFB340),
                ),
              ),
              const SizedBox(width: CruSpace.s6),
            ],
            Text(
              label,
              style: MobileType.chip.copyWith(
                color: fg,
                fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: CruSpace.s6),
              Text(
                '$count',
                style: MobileType.chip.tabular.tint(fg.withValues(alpha: 0.6)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The search box on the blue band: a white field with a soft lift.
class MobileSearchField extends StatelessWidget {
  const MobileSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
    this.trailing,
  });

  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  /// A tool at the end of the box (a filter), see [MobileSearchTool].
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final decoration = ShapeDecoration(
      color: c.surface,
      shape: cruShape(CruRadius.control + 2),
      shadows: [
        BoxShadow(
          color: const Color(0xFF0B1B4D).withValues(alpha: 0.10),
          blurRadius: 18,
          offset: const Offset(0, 6),
        ),
      ],
    );
    return SearchLiftField(
      controller: controller,
      cancelDecoration: decoration,
      onClear: () {
        controller.clear();
        onChanged('');
      },
      child: Container(
        height: CruSize.searchBarPhone,
        padding: const EdgeInsets.only(left: CruSpace.s16, right: CruSpace.s4),
        decoration: decoration,
        child: Row(
          children: [
            CruIcon(
              CruIcons.search,
              size: CruSize.searchIconPhone,
              strokeWidth: 2,
              color: c.label3,
            ),
            const SizedBox(width: CruSpace.s12),
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                style: CruType.body.tint(c.label),
                cursorColor: MobileBlue.neon,
                decoration: InputDecoration(
                  isCollapsed: true,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                  border: InputBorder.none,
                  hint: Text(
                    hint,
                    style: CruType.body.tint(c.label3),
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
            ListenableBuilder(
              listenable: controller,
              builder: (context, _) => controller.text.isEmpty
                  ? SizedBox(width: trailing == null ? CruSpace.s12 : 0)
                  : CruIconButton(
                      icon: CruIcons.close,
                      size: CruSize.searchToolPhone,
                      iconSize: CruSize.searchClearIconPhone,
                      semanticLabel: 'Clear search',
                      onPressed: () {
                        controller.clear();
                        onChanged('');
                      },
                    ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// A tool inside the search box ([MobileSearchField.trailing]): an icon
/// to tap, with a dot when it is changing what the list shows.
class MobileSearchTool extends StatelessWidget {
  const MobileSearchTool({
    super.key,
    required this.icon,
    required this.semanticLabel,
    required this.onTap,
    this.active = false,
  });

  final CruIconData icon;
  final String semanticLabel;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CruPressable(
      onTap: onTap,
      semanticLabel: semanticLabel,
      builder: (context, _) => SizedBox(
        width: CruSize.searchToolPhone,
        height: CruSize.searchToolPhone,
        child: Stack(
          alignment: Alignment.center,
          children: [
            CruIcon(
              icon,
              size: CruSize.searchToolIconPhone,
              strokeWidth: 2,
              color: active ? c.accentText : c.label2,
            ),
            if (active)
              Positioned(
                top: 10,
                right: 10,
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: c.accent,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The phone's one empty state, in the Consults look: no card, straight
/// on the page: a rounded accent tile, a headline, a quieter line on what
/// to do, and (where there is a sensible way forward) one compact button.
///
/// [actionIcon] defaults to a plus (for "add" actions); pass null for none.
/// [below] is a quieter second option under the button. [gutter] is false
/// where the page already pads its own sides.
class MobileEmpty extends StatelessWidget {
  const MobileEmpty({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
    this.action,
    this.onAction,
    this.actionIcon = CruIcons.plus,
    this.below,
    this.gutter = true,
  });

  final CruIconData icon;
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;
  final CruIconData? actionIcon;
  final Widget? below;
  final bool gutter;

  @override
  Widget build(BuildContext context) {
    final ink = mobileInk(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: gutter ? MobileMetrics.gutter + CruSpace.s8 : CruSpace.s8,
        vertical: CruSpace.s32,
      ),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            EmptyTile(icon),
            const SizedBox(height: CruSpace.s16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: MobileType.title2.tint(ink),
            ),
            const SizedBox(height: CruSpace.s8),
            Text(
              body,
              textAlign: TextAlign.center,
              style: MobileType.text.tint(ink.withValues(alpha: 0.7)),
            ),
            if (action != null) ...[
              const SizedBox(height: CruSpace.s20),
              CruButton(
                label: action!,
                icon: actionIcon,
                kind: CruButtonKind.primary,
                onPressed: onAction,
              ),
            ],
            if (below != null) ...[
              const SizedBox(height: CruSpace.s12),
              below!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Keeps a tab's scroll position and state while the user is on another
/// tab.
class MobileKeepAlive extends StatefulWidget {
  const MobileKeepAlive({super.key, required this.child});

  final Widget child;

  @override
  State<MobileKeepAlive> createState() => _MobileKeepAliveState();
}

class _MobileKeepAliveState extends State<MobileKeepAlive>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

/// A full-width segmented control: every option is a thumb-sized target.
/// [onBand] gives the reference's One Way / Round Trip look: a white
/// capsule, the selected option a blue pill with white text.
class MobileSegmented<T> extends StatelessWidget {
  const MobileSegmented({
    super.key,
    required this.values,
    required this.label,
    required this.selected,
    required this.onChanged,
    this.onBand = false,
  });

  final List<T> values;
  final String Function(T value) label;
  final T selected;
  final ValueChanged<T> onChanged;
  final bool onBand;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final track = onBand ? c.surface : c.inset;
    final pick = onBand ? MobileBlue.neon : c.segmentSelected;
    final on = onBand ? Colors.white : c.label;
    final off = onBand ? c.label2 : c.label2;
    return Container(
      height: onBand ? 46 : 42,
      padding: const EdgeInsets.all(4),
      decoration: ShapeDecoration(
        color: track,
        shape: onBand
            ? StadiumBorder(
                side: BorderSide(
                  color: Colors.white.withValues(alpha: 0.9),
                  width: 1.5,
                ),
              )
            : cruShape(CruRadius.control),
      ),
      child: Row(
        children: [
          for (final v in values)
            Expanded(
              child: CruPressable(
                onTap: () {
                  MobileHaptics.select();
                  onChanged(v);
                },
                semanticLabel: label(v),
                scaleOnPress: false,
                builder: (context, _) => AnimatedContainer(
                  duration: CruMotion.of(context, CruMotion.fast),
                  curve: CruMotion.curve,
                  alignment: Alignment.center,
                  decoration: ShapeDecoration(
                    color: v == selected ? pick : pick.withValues(alpha: 0),
                    shape: onBand
                        ? const StadiumBorder()
                        : cruShape(CruRadius.segmentOuter - 2),
                  ),
                  child: Text(
                    label(v),
                    style: MobileType.chip.copyWith(
                      fontWeight: v == selected
                          ? FontWeight.w500
                          : FontWeight.w400,
                      color: v == selected ? on : off,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// What a card shows while its data loads: a small spinner and a line
/// saying what is coming, never an empty white box.
class MobileLoading extends StatelessWidget {
  const MobileLoading(this.label, {super.key, this.height = 96});

  final String label;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return SizedBox(
      height: height,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: MobileBlue.neon,
            ),
          ),
          const SizedBox(width: CruSpace.s10),
          Text(label, style: MobileType.subhead.tint(c.label2)),
        ],
      ),
    );
  }
}
