/// Sarvam page credits on sale. 1 page = 1 credit. The server prices every
/// order itself (functions/src); this table is only what the app shows, so
/// keep it the same as the server's.
abstract final class ScanCreditPacks {
  /// The fixed packs: pages to rupees.
  static const Map<int, int> packs = {10: 30, 25: 70, 50: 125};

  /// Any other count is this much a page.
  static const int rupeesPerPage = 3;

  static const int minPages = 10;
  static const int maxPages = 500;

  /// What [pages] costs, in rupees.
  static int priceFor(int pages) => packs[pages] ?? pages * rupeesPerPage;

  /// Whether the server would take an order for [pages].
  static bool isValid(int pages) => pages >= minPages && pages <= maxPages;
}
