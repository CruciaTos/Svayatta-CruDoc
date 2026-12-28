import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/core/utils/store_policy.dart';
import 'package:doctor_management_app/features/mobile/mobile_kit.dart';
import 'package:doctor_management_app/features/subscription/data/scan_credits_provider.dart';
import 'package:doctor_management_app/features/subscription/domain/scan_credit_packs.dart';
import 'package:doctor_management_app/features/subscription/presentation/payment_checkout_sheet.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

String creditsWord(int n) => n == 1 ? 'credit' : 'credits';

/// The balance now, for a check before sending a page to Sarvam.
Future<int> readScanCredits(BuildContext context) {
  final container = ProviderScope.containerOf(context, listen: false);
  return container.read(scanCreditsProvider.future);
}

/// The lowest warning level already shown this run (10, 5 or 0), so the
/// island speaks once per threshold crossing and not on every read.
int _creditsWarned = 1 << 30;

/// After a read that used [after] credits: "N credits left" in the island
/// when the balance is below [scanCreditsLow], once each time it crosses
/// below 10, below 5 and to 0. Tapping Buy opens the credit packs. The
/// stream may not have caught up with the server yet, so [before] (the
/// balance when sending) is used when given.
Future<void> sayIfCreditsLow(
  BuildContext context, {
  required int after,
  int? before,
}) async {
  final start = before ?? await readScanCredits(context);
  final left = start - after;
  if (left < 0 || !context.mounted) return;
  if (left >= scanCreditsLow) {
    _creditsWarned = 1 << 30;
    return;
  }
  final level = left == 0 ? 0 : (left < 5 ? 5 : scanCreditsLow);
  if (level >= _creditsWarned) return;
  _creditsWarned = level;
  final root = mobileRoot(context);
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showIsland(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(
          left == 0 ? 'No credits left' : '$left ${creditsWord(left)} left',
        ),
        action: storePurchasesAllowed
            ? SnackBarAction(
                label: 'Buy',
                onPressed: () {
                  if (root.mounted) buyScanCredits(root);
                },
              )
            : null,
      ),
    );
}

/// Asks for a page count, then opens the UPI checkout for it. Does nothing
/// on iPhone, iPad and Mac, where credits can't be bought in the app yet.
Future<void> buyScanCredits(BuildContext context) async {
  if (!storePurchasesAllowed) return;
  final pages = await showCruSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => const _BuyPagesSheet(),
  );
  if (pages == null || !context.mounted) return;
  await PaymentCheckoutSheet.show(
    context,
    selectedModules: const [],
    totalAmount: ScanCreditPacks.priceFor(pages).toDouble(),
    pages: pages,
  );
}

/// Shown instead of sending when there are no credits. [buyScanCredits]
/// opens from its button.
Future<void> showNoScanCredits(
  BuildContext context, {
  int? needed,
  int? have,
}) async {
  final canBuy = storePurchasesAllowed;
  final partial = needed != null && have != null && have > 0;
  final buy = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(partial ? 'Not enough credits' : 'No page credits left'),
      content: Text(
        partial
            ? 'You need $needed credits, you have $have.'
            : canBuy
            ? 'Buy pages to read photos and notes with Sarvam AI.'
            : 'No page credits left.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(canBuy ? 'Not now' : 'OK'),
        ),
        if (canBuy)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Buy pages'),
          ),
      ],
    ),
  );
  if (buy == true && context.mounted) await buyScanCredits(context);
}

/// "Page credits": the balance, what it is for, and how to buy more.
class PageCreditsCard extends ConsumerWidget {
  const PageCreditsCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.cru;
    final balance = ref.watch(scanCreditsProvider).value;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: MobileMetrics.gutter),
      child: MobileCard(
        padding: const EdgeInsets.all(CruSpace.s16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Page credits',
                        style: MobileType.title2.tint(c.label),
                      ),
                      const SizedBox(height: CruSpace.s4),
                      Text(
                        'Sarvam reading of photos and notes',
                        style: MobileType.subhead.tint(c.label2),
                      ),
                    ],
                  ),
                ),
                // Unknown (still loading, or unreadable): no number, but
                // buying stays available.
                if (balance != null) ...[
                  const SizedBox(width: CruSpace.s12),
                  Text(
                    '$balance',
                    style: MobileType.metric.tabular.tint(c.label),
                  ),
                ],
              ],
            ),
            if (storePurchasesAllowed) ...[
              const SizedBox(height: CruSpace.s12),
              Align(
                alignment: Alignment.centerLeft,
                child: CruButton(
                  label: 'Buy pages',
                  onPressed: () => buyScanCredits(context),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BuyPagesSheet extends ConsumerStatefulWidget {
  const _BuyPagesSheet();

  @override
  ConsumerState<_BuyPagesSheet> createState() => _BuyPagesSheetState();
}

/// Game-shop style: a sideways row of tall pack cards, each with a pile of
/// pages that grows with the pack. Tapping a pack buys it; Your own opens a
/// count field and a Pay button.
class _BuyPagesSheetState extends ConsumerState<_BuyPagesSheet> {
  static const _names = ['Handful', 'Stack', 'Ream'];
  static const _sheets = [2, 4, 7];

  bool _custom = false;
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  int? get _customPages => int.tryParse(_field.text.trim());

  /// Live message under the Your own entry; null when the count is fine or
  /// nothing has been typed yet.
  String? get _problem {
    final text = _field.text.trim();
    if (text.isEmpty) return null;
    final n = int.tryParse(text);
    if (n == null) return 'Enter a number of pages';
    if (n < ScanCreditPacks.minPages) {
      return 'At least ${ScanCreditPacks.minPages} pages';
    }
    if (n > ScanCreditPacks.maxPages) {
      return 'At most ${ScanCreditPacks.maxPages} pages';
    }
    return null;
  }

  bool get _ok {
    final n = _customPages;
    return n != null && ScanCreditPacks.isValid(n);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final balance = ref.watch(scanCreditsProvider).value;
    final packs = ScanCreditPacks.packs.keys.toList();
    final price = _ok ? ScanCreditPacks.priceFor(_customPages!) : null;
    const side = EdgeInsets.symmetric(horizontal: CruSpace.s20);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(CruRadius.card),
          ),
        ),
        padding: const EdgeInsets.only(top: CruSpace.s20, bottom: CruSpace.s24),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: side,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Buy pages',
                        style: CruType.title2.tint(c.label),
                      ),
                    ),
                    if (balance != null) _BalancePill(balance: balance),
                  ],
                ),
              ),
              const SizedBox(height: CruSpace.s16),
              SizedBox(
                height: _PackCard.height,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: side,
                  children: [
                    for (var i = 0; i < packs.length; i++) ...[
                      _PackCard(
                        title: _names[i.clamp(0, _names.length - 1)],
                        count: '${packs[i]}',
                        art: _PagePile(
                          sheets: _sheets[i.clamp(0, _sheets.length - 1)],
                        ),
                        price: '₹${ScanCreditPacks.packs[packs[i]]}',
                        best: i == packs.length - 1,
                        selected: false,
                        onTap: () => Navigator.pop(context, packs[i]),
                      ),
                      const SizedBox(width: CruSpace.s12),
                    ],
                    _PackCard(
                      title: 'Your own',
                      count: _customPages == null ? '#' : '${_customPages!}',
                      art: CruIcon(
                        CruIcons.plus,
                        size: 40,
                        color: _custom ? c.accent : c.label2,
                      ),
                      price: '₹${ScanCreditPacks.rupeesPerPage}/page',
                      best: false,
                      selected: _custom,
                      onTap: () => setState(() => _custom = true),
                    ),
                  ],
                ),
              ),
              if (_custom) ...[
                const SizedBox(height: CruSpace.s16),
                Padding(
                  padding: side,
                  child: TextField(
                    controller: _field,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    onChanged: (_) => setState(() {}),
                    decoration: InputDecoration(
                      hintText:
                          '${ScanCreditPacks.minPages} to ${ScanCreditPacks.maxPages} pages',
                      errorText: _problem,
                    ),
                  ),
                ),
                const SizedBox(height: CruSpace.s12),
                Padding(
                  padding: side,
                  child: CruButton(
                    label: price == null ? 'Pay' : 'Pay ₹$price',
                    expand: true,
                    large: true,
                    onPressed: _ok
                        ? () => Navigator.pop(context, _customPages)
                        : null,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// The pages you have now, like a game's resource counter.
class _BalancePill extends StatelessWidget {
  const _BalancePill({required this.balance});

  final int balance;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return Container(
      padding: const EdgeInsets.fromLTRB(
        CruSpace.s8,
        CruSpace.s4,
        CruSpace.s12,
        CruSpace.s4,
      ),
      decoration: ShapeDecoration(color: c.inset, shape: const StadiumBorder()),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CruIcon(CruIcons.fileText, size: 16, color: c.accent),
          const SizedBox(width: CruSpace.s4),
          Text('$balance', style: CruType.caption.w600.tabular.tint(c.label)),
        ],
      ),
    );
  }
}

/// One shop card: name on top, the pile on a tinted stage, the page count,
/// and a price plate across the bottom. Sinks a little while pressed.
class _PackCard extends StatefulWidget {
  const _PackCard({
    required this.title,
    required this.count,
    required this.art,
    required this.price,
    required this.best,
    required this.selected,
    required this.onTap,
  });

  static const double width = 132;
  static const double height = 228;

  final String title;
  final String count;
  final Widget art;
  final String price;

  /// The biggest pack: its price plate is the filled one.
  final bool best;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_PackCard> createState() => _PackCardState();
}

class _PackCardState extends State<_PackCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    const inner = CruRadius.card - CruSpace.s4;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        HapticFeedback.selectionClick();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? 0.96 : 1,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          width: _PackCard.width,
          padding: const EdgeInsets.all(CruSpace.s4),
          decoration: BoxDecoration(
            color: c.inset,
            borderRadius: BorderRadius.circular(CruRadius.card),
            border: Border.all(
              color: widget.selected ? c.accent : c.hairline,
              width: widget.selected ? 2 : 1,
            ),
          ),
          child: Column(
            children: [
              const SizedBox(height: CruSpace.s8),
              Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: CruType.body.w600.tint(c.label),
              ),
              const SizedBox(height: CruSpace.s8),
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [c.accentWash, c.inset],
                    ),
                    borderRadius: BorderRadius.circular(inner),
                  ),
                  alignment: Alignment.center,
                  child: widget.art,
                ),
              ),
              const SizedBox(height: CruSpace.s8),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CruIcon(CruIcons.fileText, size: 18, color: c.accent),
                  const SizedBox(width: CruSpace.s4),
                  Text(
                    widget.count,
                    style: CruType.title2.tabular.tint(c.label),
                  ),
                ],
              ),
              const SizedBox(height: CruSpace.s8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
                decoration: BoxDecoration(
                  color: widget.best ? c.accent : c.surface,
                  borderRadius: BorderRadius.circular(inner),
                ),
                alignment: Alignment.center,
                child: Text(
                  widget.price,
                  maxLines: 1,
                  style: CruType.body.w600.tabular.tint(
                    widget.best ? c.surface : c.label,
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

/// A pile of [sheets] pages drawn in code, a little askew, the top one
/// lined like a written page. More sheets, taller pile.
class _PagePile extends StatelessWidget {
  const _PagePile({required this.sheets});

  final int sheets;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    return CustomPaint(
      size: const Size(92, 76),
      painter: _PilePainter(
        sheets: sheets,
        paper: c.surface,
        edge: c.hairline,
        line: c.separator,
        band: c.accentTint,
      ),
    );
  }
}

class _PilePainter extends CustomPainter {
  _PilePainter({
    required this.sheets,
    required this.paper,
    required this.edge,
    required this.line,
    required this.band,
  });

  final int sheets;
  final Color paper;
  final Color edge;
  final Color line;
  final Color band;

  @override
  void paint(Canvas canvas, Size size) {
    const w = 56.0, h = 40.0, step = 5.0;
    final fill = Paint()..color = paper;
    final stroke = Paint()
      ..color = edge
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final ink = Paint()
      ..color = line
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round;
    final pileHeight = h + (sheets - 1) * step;
    final base = (size.height + pileHeight) / 2;
    for (var i = 0; i < sheets; i++) {
      final cx = size.width / 2 + ((i * 7) % 5 - 2) * 1.5;
      final cy = base - h / 2 - i * step;
      final angle = ((i * 3) % 5 - 2) * 0.03;
      canvas.save();
      canvas.translate(cx, cy);
      canvas.rotate(angle);
      final r = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w, height: h),
        const Radius.circular(4),
      );
      canvas.drawRRect(r, fill);
      canvas.drawRRect(r, stroke);
      if (i == sheets - 1) {
        for (var l = 0; l < 3; l++) {
          final y = -h / 2 + 11 + l * 8.0;
          canvas.drawLine(
            Offset(-w / 2 + 9, y),
            Offset(w / 2 - (l == 2 ? 22 : 9), y),
            ink,
          );
        }
      }
      canvas.restore();
    }
    // A ream gets its paper band around the middle.
    if (sheets >= 6) {
      final top = base - pileHeight;
      canvas.drawRect(
        Rect.fromLTWH(size.width / 2 - 6, top + h / 2, 12, pileHeight - h / 2),
        Paint()..color = band,
      );
    }
  }

  @override
  bool shouldRepaint(_PilePainter old) =>
      old.sheets != sheets ||
      old.paper != paper ||
      old.edge != edge ||
      old.line != line ||
      old.band != band;
}
