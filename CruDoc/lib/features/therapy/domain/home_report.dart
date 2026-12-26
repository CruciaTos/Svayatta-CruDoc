// What a patient sent back from their exercise page: which exercises they did
// each day, how much it hurt, and which were too hard or too easy.
//
// Anyone with the link can send it, so it is only ever "reported by patient".
// The page never makes an exercise harder: the physio reads this and decides.

/// One day, `{done: [exerciseId], pain: 0-10?, feel: {exerciseId: hard|easy}}`.
class HomeDay {
  const HomeDay({this.done = const {}, this.pain, this.feel = const {}});

  factory HomeDay.fromData(Object? raw) {
    final m = raw is Map ? raw : const <String, dynamic>{};
    final pain = m['pain'];
    return HomeDay(
      done: {
        if (m['done'] case final List l)
          for (final e in l) '$e',
      },
      pain: pain is num && pain >= 0 && pain <= 10 ? pain.toInt() : null,
      feel: {
        if (m['feel'] case final Map f)
          for (final e in f.entries)
            if (e.value == 'hard' || e.value == 'easy')
              '${e.key}': '${e.value}',
      },
    );
  }

  final Set<String> done;
  final int? pain;
  final Map<String, String> feel;

  Map<String, dynamic> toData() => {
    'done': [...done],
    'pain': pain,
    'feel': feel,
  };
}

/// Everything one patient reported (record kind `physioHomeReport`, one per
/// patient): `{stopAt, days: {yyyy-MM-dd: HomeDay}}`.
class HomeReport {
  const HomeReport({required this.days, this.stopAt = 7});

  factory HomeReport.fromData(Map<String, dynamic> data) => HomeReport(
    stopAt: (data['stopAt'] as num?)?.toInt() ?? 7,
    days: {
      if (data['days'] case final Map d)
        for (final e in d.entries)
          ?DateTime.tryParse('${e.key}'): HomeDay.fromData(e.value),
    },
  );

  /// By day, without a time.
  final Map<DateTime, HomeDay> days;

  /// The pain at which the page says to stop and call.
  final int stopAt;

  Map<String, dynamic> toData() => {
    'stopAt': stopAt,
    'days': {for (final e in days.entries) _key(e.key): e.value.toData()},
  };

  /// With the days of [other] over these: the server has the newer answer.
  HomeReport mergedWith(HomeReport other) =>
      HomeReport(days: {...days, ...other.days}, stopAt: other.stopAt);

  static String _key(DateTime d) =>
      '${d.year}-${'${d.month}'.padLeft(2, '0')}-${'${d.day}'.padLeft(2, '0')}';
}

/// How a patient is doing at home, for one line and the suggestions.
class HomeProgress {
  const HomeProgress._({
    required this.line,
    required this.stoppedDays,
    required this.painUp,
    required this.lastPain,
  });

  /// "Did 5 of 7 days. Pain 6 → 3. Shoulder raise marked too hard."
  final String line;

  /// Days since they last did any, when they were doing them and stopped;
  /// null when they have not.
  final int? stoppedDays;

  /// Pain is climbing, or reached the level at which they should call.
  final bool painUp;
  final int? lastPain;
}

/// Quiet this long after doing them counts as stopped.
const kHomeStoppedAfter = 4;

/// Null when nothing was reported in the last 30 days. [names] is what each
/// exercise is called.
HomeProgress? homeProgress(
  HomeReport report, {
  required DateTime now,
  Map<String, String> names = const {},
}) {
  final today = DateTime.utc(now.year, now.month, now.day);
  int ago(DateTime d) =>
      today.difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  // A phone's clock can be a day ahead; that day counts as today.
  final recent = [
    for (final e in report.days.entries)
      if (ago(e.key) <= 30)
        (ago: ago(e.key) < 0 ? 0 : ago(e.key), day: e.value),
  ]..sort((a, b) => b.ago.compareTo(a.ago));
  final said = [
    for (final d in recent)
      if (d.day.done.isNotEmpty || d.day.pain != null) d,
  ];
  if (said.isEmpty) return null;

  // Out of the days since they began, at most a week.
  final window = said.first.ago + 1 < 7 ? said.first.ago + 1 : 7;
  final did = {
    for (final d in said)
      if (d.ago < window && d.day.done.isNotEmpty) d.ago,
  }.length;
  final lastDid = [
    for (final d in said)
      if (d.day.done.isNotEmpty) d.ago,
  ].lastOrNull;

  final pains = [
    for (final d in said)
      if (d.ago < 14 && d.day.pain != null) d.day.pain!,
  ];
  final feel = <String, String>{};
  for (final d in said) {
    if (d.ago < 14) feel.addAll(d.day.feel);
  }
  String marked(String how, String words) {
    final l = [
      for (final e in feel.entries)
        if (e.value == how) names[e.key] ?? 'One exercise',
    ];
    return l.isEmpty ? '' : '${l.join(', ')} marked $words.';
  }

  final painUp =
      pains.isNotEmpty &&
      ((pains.last >= report.stopAt && said.last.ago < 7) ||
          (pains.length >= 3 &&
              pains.last - pains.first >= 2 &&
              pains[pains.length - 2] > pains.first));
  return HomeProgress._(
    line: [
      window == 1
          ? did == 1
                ? 'Did them today.'
                : 'Has not done them yet.'
          : 'Did $did of $window days.',
      if (pains.length > 1 && pains.first != pains.last)
        'Pain ${pains.first} → ${pains.last}.'
      else if (pains.isNotEmpty)
        'Pain ${pains.last}.',
      marked('hard', 'too hard'),
      marked('easy', 'too easy'),
    ].where((s) => s.isNotEmpty).join(' '),
    stoppedDays: lastDid != null && lastDid >= kHomeStoppedAfter
        ? lastDid
        : null,
    painUp: painUp,
    lastPain: pains.lastOrNull,
  );
}
