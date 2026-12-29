import 'package:flutter/material.dart';

/// Ink Blue brand scale (OKLCH hue 267). The only blue in the product.
///
/// Widgets should read semantic colours from [CruColors] instead; the
/// scale exists so the semantic tokens below have one source.
abstract final class CruBrand {
  static const Color ink50 = Color(0xFFF4F7FE);
  static const Color ink100 = Color(0xFFE5EDFF);
  static const Color ink200 = Color(0xFFC9D9FE);
  static const Color ink300 = Color(0xFFA1BCFF);
  static const Color ink400 = Color(0xFF7399FF);
  static const Color ink500 = Color(0xFF4973F8);
  static const Color ink600 = Color(0xFF3155E0);
  static const Color ink700 = Color(0xFF2542BD);
  static const Color ink800 = Color(0xFF1D3591);
  static const Color ink900 = Color(0xFF152764);

  static const Color white = Color(0xFFFFFFFF);
}

/// Which colour set is active. Day is for opening hours; Evening runs
/// from the evening session until close (see the appearance provider).
enum CruAppearance { day, evening }

/// Semantic colour tokens for the Calm Clinical design.
///
/// Every colour means something (see DESIGN_SPEC.md §1): accent is brand
/// and "now", amber is waiting, green is done, red is allergies/safety
/// only, violet ([ai]) is AI-generated content only, teal is labs.
@immutable
class CruColors extends ThemeExtension<CruColors> {
  const CruColors({
    required this.appearance,
    required this.canvas,
    required this.surface,
    required this.inset,
    required this.track,
    required this.label,
    required this.label2,
    required this.label3,
    required this.separator,
    required this.hairline,
    required this.cardBorder,
    required this.ink,
    required this.accent,
    required this.onAccent,
    required this.accentText,
    required this.accentTint,
    required this.accentWash,
    required this.amber,
    required this.amberText,
    required this.amberRing,
    required this.amberTint,
    required this.green,
    required this.greenText,
    required this.greenTint,
    required this.redText,
    required this.redTint,
    required this.ai,
    required this.aiTint,
    required this.tealText,
    required this.tealTint,
    required this.sidebarSelected,
    required this.segmentSelected,
    required this.hoverFill,
    required this.cardShadow,
    required this.segmentShadow,
    required this.inkShadow,
    required this.paneShadow,
    required this.inkBorder,
    required this.primaryButtonFill,
    required this.primaryButtonText,
    required this.allergyChipFill,
    required this.allergyChipText,
    Color? chosenFill,
    Color? chosenText,
  }) : chosenFill = chosenFill ?? label,
       chosenText = chosenText ?? surface;

  /// A chosen chip, tick or answer: the text colour turned over, unless the
  /// page has a shade of its own for it.
  final Color chosenFill;
  final Color chosenText;

  final CruAppearance appearance;

  final Color canvas;
  final Color surface;
  final Color inset;

  /// Rings, bars and monograms.
  final Color track;

  final Color label;
  final Color label2;

  /// Timestamps and quiet metadata only.
  final Color label3;

  final Color separator;

  /// Card borders.
  final Color hairline;
  final Color cardBorder;

  /// Up next card surface.
  final Color ink;

  /// Fills: primary button, app mark, "now" dot, progress.
  final Color accent;
  final Color onAccent;
  final Color accentText;
  final Color accentTint;

  /// The current ("now") schedule row.
  final Color accentWash;

  final Color amber;
  final Color amberText;

  /// Lighter, true yellow for the "details pending" avatar ring.
  final Color amberRing;
  final Color amberTint;

  final Color green;
  final Color greenText;
  final Color greenTint;

  final Color redText;
  final Color redTint;

  final Color ai;
  final Color aiTint;

  final Color tealText;
  final Color tealTint;

  final Color sidebarSelected;
  final Color segmentSelected;

  /// Inset fill that rows and buttons take on hover.
  final Color hoverFill;

  /// Elevation for cards, search, selected sidebar item. Empty in Evening.
  final List<BoxShadow> cardShadow;
  final List<BoxShadow> segmentShadow;

  /// Up next card elevation (Day only).
  final List<BoxShadow> inkShadow;

  /// Raised panels that float beside a list (the Patients preview pane).
  final List<BoxShadow> paneShadow;

  /// Up next card border (Evening only).
  final Color inkBorder;

  /// The single filled action. On the Up next card it inverts to white
  /// with ink text; everywhere else it is the accent.
  final Color primaryButtonFill;
  final Color primaryButtonText;

  final Color allergyChipFill;
  final Color allergyChipText;

  bool get isEvening => appearance == CruAppearance.evening;

  static const CruColors day = CruColors(
    appearance: CruAppearance.day,
    canvas: Color(0xFFF1F4F9),
    surface: Color(0xFFFFFFFF),
    inset: Color(0xFFF1F5F9),
    track: Color(0xFFE2E8F0),
    label: Color(0xFF0F172A),
    label2: Color(0xFF475569),
    label3: Color(0xFF64748B),
    separator: Color(0xFFE2E8F0),
    hairline: Colors.transparent,
    cardBorder: Color(0xFFDCE3EC),
    ink: CruBrand.ink700,
    accent: CruBrand.ink600,
    onAccent: CruBrand.white,
    // Text and tints follow DESIGN_SPEC §2.2 (Day). The evening values,
    // which these had been set to, are made for a dark surface and fall to
    // 1.8–2.6:1 on white; cru_theme_test checks every pair reaches 4.5:1.
    accentText: CruBrand.ink600,
    accentTint: CruBrand.ink100,
    accentWash: CruBrand.ink50,
    amber: Color(0xFFFF9F0A),
    amberText: Color(0xFFB25000),
    amberRing: Color(0xFFFFD60A),
    amberTint: Color(0xFFFFF4E5),
    green: Color(0xFF34C759),
    greenText: Color(0xFF248A3D),
    greenTint: Color(0xFFEAF8EE),
    redText: Color(0xFFD70015),
    redTint: Color(0xFFFDECEC),
    ai: Color(0xFF8031C0),
    aiTint: Color(0xFFF8F3FF),
    tealText: Color(0xFF0E7490),
    tealTint: Color(0xFFE6F4F6),
    sidebarSelected: Color(0xFFFFFFFF),
    segmentSelected: Color(0xFFFFFFFF),
    hoverFill: Color(0xFFF1F5F9),
    cardShadow: [],
    segmentShadow: [],
    inkShadow: [],
    paneShadow: [],
    inkBorder: Color(0x00000000),
    primaryButtonFill: CruBrand.ink600,
    primaryButtonText: CruBrand.white,
    allergyChipFill: CruBrand.white,
    allergyChipText: Color(0xFFD70015),
  );

  static const CruColors evening = CruColors(
    appearance: CruAppearance.evening,
    canvas: Color(0xFF111214),
    surface: Color(0xFF1C1D20),
    inset: Color(0xFF26272B),
    track: Color(0xFF313237),
    label: Color(0xFFF5F5F7),
    label2: Color(0xFFA1A1A6),
    label3: Color(0xFF8E8E93),
    separator: Color(0x14FFFFFF),
    hairline: Colors.transparent,
    cardBorder: Color(0x14FFFFFF),
    ink: CruBrand.ink800,
    accent: CruBrand.ink600,
    onAccent: CruBrand.white,
    // DESIGN_SPEC §2.2: ink-500 is 4.1:1 on the evening surface.
    accentText: CruBrand.ink400,
    accentTint: Color(0x384973F8),
    accentWash: Color(0x1A4973F8),
    amber: Color(0xFFFF9F0A),
    amberText: Color(0xFFFFB340),
    amberRing: Color(0xFFFFD60A),
    amberTint: Color(0x24FF9F0A),
    green: Color(0xFF30D158),
    greenText: Color(0xFF30D158),
    greenTint: Color(0x2430D158),
    redText: Color(0xFFFF7A70),
    redTint: Color(0x29FF453A),
    ai: Color(0xFFB98CEA),
    aiTint: Color(0x24B98CEA),
    tealText: Color(0xFF5EC8D0),
    tealTint: Color(0x245EC8D0),
    sidebarSelected: Color(0xFF26272B),
    segmentSelected: Color(0xFF3A3B40),
    hoverFill: Color(0xFF26272B),
    cardShadow: [],
    segmentShadow: [],
    inkShadow: [],
    paneShadow: [],
    inkBorder: Color(0x0FFFFFFF),
    primaryButtonFill: CruBrand.ink600,
    primaryButtonText: CruBrand.white,
    allergyChipFill: CruBrand.white,
    allergyChipText: Color(0xFFD70015),
  );

  /// Scoped overrides for content sitting on the Up next ink surface.
  CruColors onInk() {
    final isEve = isEvening;
    return copyWith(
      label: CruBrand.white,
      label2: const Color(0xFFD3E0FF),
      label3: const Color(0xFFB4C8FF),
      inset: isEve ? const Color(0x1AFFFFFF) : const Color(0x1FFFFFFF),
      hoverFill: isEve ? const Color(0x24FFFFFF) : const Color(0x29FFFFFF),
      track: isEve ? const Color(0x24FFFFFF) : const Color(0x29FFFFFF),
      accentText: CruBrand.white,
      amberTint: isEve ? const Color(0x1AFFFFFF) : const Color(0x1FFFFFFF),
      amberText: const Color(0xFFFFD08A),
      primaryButtonFill: CruBrand.white,
      primaryButtonText: ink,
    );
  }

  /// A whole page in shades of one colour, as a music player takes the colour
  /// of its cover. [deep] is the darkest shade, [soft] the quiet text and the
  /// tint of the fields, [chosen] what is picked. Nothing on it is white but
  /// the words.
  static CruColors shades({
    required Color deep,
    required Color soft,
    required Color chosen,
    required Color button,
    required Color buttonText,
  }) => evening.copyWith(
    surface: deep,
    label: CruBrand.white,
    label2: soft,
    label3: soft.withValues(alpha: 0.94),
    inset: soft.withValues(alpha: 0.12),
    hoverFill: soft.withValues(alpha: 0.22),
    track: soft.withValues(alpha: 0.24),
    separator: soft.withValues(alpha: 0.18),
    accent: chosen,
    accentText: chosen,
    chosenFill: chosen,
    chosenText: deep,
    primaryButtonFill: button,
    primaryButtonText: buttonText,
    allergyChipFill: deep,
    allergyChipText: const Color(0xFFFF9A92),
  );

  /// The colours for [appearance].
  static CruColors of(CruAppearance appearance) =>
      appearance == CruAppearance.evening ? evening : day;

  @override
  CruColors copyWith({
    Color? surface,
    Color? accent,
    Color? chosenFill,
    Color? chosenText,
    Color? allergyChipFill,
    Color? allergyChipText,
    Color? label,
    Color? label2,
    Color? label3,
    Color? inset,
    Color? hoverFill,
    Color? track,
    Color? accentText,
    Color? amberTint,
    Color? amberText,
    Color? amberRing,
    Color? primaryButtonFill,
    Color? primaryButtonText,
    List<BoxShadow>? cardShadow,
    List<BoxShadow>? segmentShadow,
    List<BoxShadow>? inkShadow,
    List<BoxShadow>? paneShadow,
    Color? hairline,
    Color? cardBorder,
    Color? separator,
  }) {
    return CruColors(
      appearance: appearance,
      canvas: canvas,
      surface: surface ?? this.surface,
      inset: inset ?? this.inset,
      track: track ?? this.track,
      label: label ?? this.label,
      label2: label2 ?? this.label2,
      label3: label3 ?? this.label3,
      separator: separator ?? this.separator,
      hairline: hairline ?? this.hairline,
      cardBorder: cardBorder ?? this.cardBorder,
      ink: ink,
      accent: accent ?? this.accent,
      onAccent: onAccent,
      accentText: accentText ?? this.accentText,
      accentTint: accentTint,
      accentWash: accentWash,
      amber: amber,
      amberText: amberText ?? this.amberText,
      amberRing: amberRing ?? this.amberRing,
      amberTint: amberTint ?? this.amberTint,
      green: green,
      greenText: greenText,
      greenTint: greenTint,
      redText: redText,
      redTint: redTint,
      ai: ai,
      aiTint: aiTint,
      tealText: tealText,
      tealTint: tealTint,
      sidebarSelected: sidebarSelected,
      segmentSelected: segmentSelected,
      hoverFill: hoverFill ?? this.hoverFill,
      cardShadow: cardShadow ?? this.cardShadow,
      segmentShadow: segmentShadow ?? this.segmentShadow,
      inkShadow: inkShadow ?? this.inkShadow,
      paneShadow: paneShadow ?? this.paneShadow,
      inkBorder: inkBorder,
      primaryButtonFill: primaryButtonFill ?? this.primaryButtonFill,
      primaryButtonText: primaryButtonText ?? this.primaryButtonText,
      allergyChipFill: allergyChipFill ?? this.allergyChipFill,
      allergyChipText: allergyChipText ?? this.allergyChipText,
      // Left alone, they follow the new text and surface colours.
      chosenFill:
          chosenFill ??
          (this.chosenFill == this.label ? null : this.chosenFill),
      chosenText:
          chosenText ??
          (this.chosenText == this.surface ? null : this.chosenText),
    );
  }

  @override
  CruColors lerp(covariant CruColors? other, double t) {
    if (other == null) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return CruColors(
      appearance: t < 0.5 ? appearance : other.appearance,
      canvas: c(canvas, other.canvas),
      surface: c(surface, other.surface),
      inset: c(inset, other.inset),
      track: c(track, other.track),
      label: c(label, other.label),
      label2: c(label2, other.label2),
      label3: c(label3, other.label3),
      separator: c(separator, other.separator),
      hairline: c(hairline, other.hairline),
      cardBorder: c(cardBorder, other.cardBorder),
      ink: c(ink, other.ink),
      accent: c(accent, other.accent),
      onAccent: c(onAccent, other.onAccent),
      accentText: c(accentText, other.accentText),
      accentTint: c(accentTint, other.accentTint),
      accentWash: c(accentWash, other.accentWash),
      amber: c(amber, other.amber),
      amberText: c(amberText, other.amberText),
      amberRing: c(amberRing, other.amberRing),
      amberTint: c(amberTint, other.amberTint),
      green: c(green, other.green),
      greenText: c(greenText, other.greenText),
      greenTint: c(greenTint, other.greenTint),
      redText: c(redText, other.redText),
      redTint: c(redTint, other.redTint),
      ai: c(ai, other.ai),
      aiTint: c(aiTint, other.aiTint),
      tealText: c(tealText, other.tealText),
      tealTint: c(tealTint, other.tealTint),
      sidebarSelected: c(sidebarSelected, other.sidebarSelected),
      segmentSelected: c(segmentSelected, other.segmentSelected),
      hoverFill: c(hoverFill, other.hoverFill),
      cardShadow:
          BoxShadow.lerpList(cardShadow, other.cardShadow, t) ??
          other.cardShadow,
      segmentShadow:
          BoxShadow.lerpList(segmentShadow, other.segmentShadow, t) ??
          other.segmentShadow,
      inkShadow:
          BoxShadow.lerpList(inkShadow, other.inkShadow, t) ?? other.inkShadow,
      paneShadow:
          BoxShadow.lerpList(paneShadow, other.paneShadow, t) ??
          other.paneShadow,
      inkBorder: c(inkBorder, other.inkBorder),
      primaryButtonFill: c(primaryButtonFill, other.primaryButtonFill),
      primaryButtonText: c(primaryButtonText, other.primaryButtonText),
      allergyChipFill: c(allergyChipFill, other.allergyChipFill),
      allergyChipText: c(allergyChipText, other.allergyChipText),
      chosenFill: c(chosenFill, other.chosenFill),
      chosenText: c(chosenText, other.chosenText),
    );
  }
}

/// Bar-chart colours from the Ink Blue scale (DESIGN_SPEC.md §2.1): the
/// highlighted bar (today, this week) and every other bar are shades of
/// the same blue, so charts read as one series instead of grey + blue.
extension CruChartColors on CruColors {
  /// Every bar that isn't the highlighted one.
  Color get barMuted => isEvening ? CruBrand.ink800 : CruBrand.ink300;

  /// The highlighted bar (today).
  Color get barActive => isEvening ? CruBrand.ink400 : CruBrand.ink600;

  /// The house marking a home visit (Ink 500 / 400): a lighter step than
  /// the brand blue so it reads as a marker, not an action.
  Color get homeVisit => isEvening ? CruBrand.ink400 : CruBrand.ink500;
}

/// The dim laid over the app (the guided tour's scrim). An extension, like
/// [CruChartColors], so apps building [CruColors] themselves don't change.
extension CruOverlayColors on CruColors {
  /// Label ink at 60% in Day, black at 70% in Evening: dark enough that the
  /// spotlit element is the only thing that reads, light enough to keep the
  /// screen recognisable behind it.
  Color get scrim =>
      isEvening ? const Color(0xB3000000) : const Color(0x990F172A);
}

/// Material colours for the dental tooth chart (2D and 3D): enamel, the
/// root, gums and implant metal. Evening keeps them a step darker so the
/// chart doesn't glare on the dark canvas.
extension CruDentalColors on CruColors {
  /// Enamel at its lightest (the lit side of a crown).
  Color get enamel =>
      isEvening ? const Color(0xFFE3E0D8) : const Color(0xFFFBFAF6);

  /// Enamel in shade.
  Color get enamelShade =>
      isEvening ? const Color(0xFF9D9A93) : const Color(0xFFD9D6CE);

  /// The tooth outline in the 2D chart.
  Color get enamelEdge =>
      isEvening ? const Color(0xFF6E6B65) : const Color(0xFFB5B1A8);

  /// Enamel between lit and shade.
  Color get enamelMid =>
      isEvening ? const Color(0xFFCFCBC2) : const Color(0xFFF0EDE6);

  /// Dentin showing through the enamel near the gum line.
  Color get enamelWarm =>
      isEvening ? const Color(0xFFB8A888) : const Color(0xFFEFE2C4);

  /// The see-through biting edge of front teeth.
  Color get enamelClear =>
      isEvening ? const Color(0xFF9AA3AD) : const Color(0xFFD3DBE3);

  /// Root (cementum), warmer than the crown.
  Color get toothRoot =>
      isEvening ? const Color(0xFFBFA77E) : const Color(0xFFEBD3A6);

  /// Root where it catches the light.
  Color get rootLight =>
      isEvening ? const Color(0xFFD6C29C) : const Color(0xFFF7E8C8);

  /// Root in shade, and its outline.
  Color get rootShade =>
      isEvening ? const Color(0xFF8C7652) : const Color(0xFFCDAA73);

  /// Fissures and pits on biting surfaces.
  Color get fissure =>
      isEvening ? const Color(0xFF4F463A) : const Color(0xFF8A7D6A);

  /// Soft highlights on teeth.
  Color get toothGloss =>
      isEvening ? const Color(0xFFF2F0EA) : const Color(0xFFFFFFFF);

  /// Soft shadow on teeth (edges, cusp slopes).
  Color get toothShadow =>
      isEvening ? const Color(0xFF000000) : const Color(0xFF4A3B26);

  /// The pulp inside a tooth (endo view).
  Color get pulp =>
      isEvening ? const Color(0xFFC77883) : const Color(0xFFE59AA5);

  /// Fillings and crowns: finished work, so a green-tinted material.
  Color get restoration =>
      isEvening ? const Color(0xFF3E8A58) : const Color(0xFFA8DDB7);

  /// Decay: a waiting problem, so an amber-brown stain.
  Color get caries =>
      isEvening ? const Color(0xFFE08A1E) : const Color(0xFF9A4A08);

  /// What was found, by kind: a tooth's number and fill on the chart, and the
  /// legend. Chosen to stay apart for colour-blind readers too, from each
  /// other and from the green of finished work.
  Color get findingDecay =>
      isEvening ? const Color(0xFFB77610) : const Color(0xFF723311);

  /// Root canal problems (infection at the root tip, a root canal under way).
  Color get findingRootCanal =>
      isEvening ? const Color(0xFF7AE4F2) : const Color(0xFF2B9CAE);

  /// Gum and bone problems.
  Color get findingGum =>
      isEvening ? const Color(0xFFED68AE) : const Color(0xFFA11D6C);

  /// The dashes around an impacted tooth. The enamel under them is light in
  /// both themes, so they stay dark.
  Color get impactedOutline => CruColors.day.label2;

  /// Gums.
  Color get gum =>
      isEvening ? const Color(0xFFB9707A) : const Color(0xFFE7A3AB);

  /// Gums in shade.
  Color get gumShade =>
      isEvening ? const Color(0xFF7E4550) : const Color(0xFFC77883);

  /// An implant's titanium screw.
  Color get implantMetal =>
      isEvening ? const Color(0xFF8C939C) : const Color(0xFFA7AEB7);

  /// Behind the 3D jaws.
  Color get stage =>
      isEvening ? const Color(0xFF15181D) : const Color(0xFFF2F4F8);
}

extension CruColorsContext on BuildContext {
  /// The Calm Clinical colours in scope. Falls back to Day when a widget
  /// is built under a theme that doesn't carry the extension.
  CruColors get cru => Theme.of(this).extension<CruColors>() ?? CruColors.day;
}
