import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/features/mobile/plant/plant_varieties.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vases.dart';
import 'package:doctor_management_app/features/mobile/plant/plant_vines.dart';

/// How long one stage of growth takes. A preview build can hurry it with
/// `--dart-define=PLANT_STAGE_MINUTES=1`.
const Duration plantStage = Duration(
  minutes: int.fromEnvironment('PLANT_STAGE_MINUTES', defaultValue: 360),
);

/// Stages run from 0 to this.
const int plantLastStage = 95;

/// The stage a new plant arrives at: full and tidy, with a few days before
/// it starts to overgrow.
const int plantStartStage = 40;

/// The goldfish dies once the plant has been overgrown this many stages
/// in a row (a week at the usual pace).
const int fishNeglectStages = 28;

/// How long a vine that ran wild and was cut right back rests before it
/// sets off again, in stages.
const int _restStages = 12;

/// How the plant is doing, in words.
enum PlantCondition {
  sapling('Sapling'),
  young('Young'),
  growing('Growing'),
  perfect('Perfect'),
  overgrown('Overgrown'),
  heavilyOvergrown('Heavily overgrown');

  const PlantCondition(this.label);

  final String label;
}

/// One person's money plant: what it is and how far along it has grown.
/// Which deal of fish a saved plant had. Raise it to give everyone a new one.
const fishDeal = 3;

@immutable
class MoneyPlant {
  const MoneyPlant({
    required this.seed,
    required this.variety,
    required this.born,
    this.fish = false,
    this.vase = PlantVase.round,
    this.regrown = const {},
    this.cuts = const {},
    this.overgrownSince,
  });

  /// A new plant: the variety, and whether a goldfish comes with it, are
  /// decided here once.
  factory MoneyPlant.sprout(math.Random random, DateTime now) => MoneyPlant(
    seed: random.nextInt(1 << 30),
    variety: PlantVariety.deal(random),
    fish: random.nextInt(3) == 0,
    born: now.subtract(plantStage * plantStartStage),
  );

  factory MoneyPlant.fromJson(Map<String, dynamic> json) {
    DateTime time(Object ms) => DateTime.fromMillisecondsSinceEpoch(ms as int);
    final held = json['overgrownSince'];
    return MoneyPlant(
      seed: json['seed'] as int,
      variety: PlantVariety.values.byName(json['variety'] as String),
      born: time(json['born'] as Object),
      // Plants from an earlier deal of fish get a fresh one, fixed by
      // their seed: fish or not, everyone starts again.
      fish: (json['fishDeal'] as int? ?? 1) >= fishDeal
          ? json['fish'] as bool
          : math.Random((json['seed'] as int) ^ 0xf15d).nextInt(3) == 0,
      vase: PlantVase.values.asNameMap()[json['vase']] ?? PlantVase.round,
      regrown: {
        for (final e in (json['regrown'] as Map<String, dynamic>).entries)
          int.parse(e.key): time(e.value as Object),
      },
      cuts: {
        for (final e
            in (json['cuts'] as Map<String, dynamic>? ?? const {}).entries)
          int.parse(e.key): e.value as int,
      },
      overgrownSince: held == null ? null : time(held as Object),
    );
  }

  Map<String, dynamic> toJson() => {
    'seed': seed,
    'variety': variety.name,
    'born': born.millisecondsSinceEpoch,
    'fish': fish,
    'fishDeal': fishDeal,
    'vase': vase.name,
    'regrown': {
      for (final e in regrown.entries)
        '${e.key}': e.value.millisecondsSinceEpoch,
    },
    'cuts': {for (final e in cuts.entries) '${e.key}': e.value},
    'overgrownSince': overgrownSince?.millisecondsSinceEpoch,
  };

  /// Shapes the vines, so they never move between launches.
  final int seed;
  final PlantVariety variety;
  final DateTime born;

  /// A goldfish lives in the bowl. Once lost it never comes back.
  final bool fish;

  /// What it stands in, as its owner chose.
  final PlantVase vase;

  /// Vines that count their growth from a time of their own: ones that have
  /// been cut.
  final Map<int, DateTime> regrown;

  /// How many stages of growth a cut left on a vine, so that it still looks
  /// cut until it has grown past it.
  final Map<int, int> cuts;

  /// When the present spell of being overgrown began, remembered across a
  /// trim that did not end it.
  final DateTime? overgrownSince;

  MoneyPlant _with({
    DateTime? born,
    bool? fish,
    PlantVase? vase,
    Map<int, DateTime>? regrown,
    Map<int, int>? cuts,
    DateTime? Function()? overgrownSince,
  }) => MoneyPlant(
    seed: seed,
    variety: variety,
    born: born ?? this.born,
    fish: fish ?? this.fish,
    vase: vase ?? this.vase,
    regrown: regrown ?? this.regrown,
    cuts: cuts ?? this.cuts,
    overgrownSince: overgrownSince == null
        ? this.overgrownSince
        : overgrownSince(),
  );

  int stageAt(DateTime now) =>
      (now.difference(born).inMilliseconds ~/ plantStage.inMilliseconds).clamp(
        0,
        plantLastStage,
      );

  /// When [vine] set off, or last started growing back.
  DateTime _startOf(int vine) =>
      regrown[vine] ?? born.add(plantStage * vinePlans[vine].from);

  /// How many stages of its growth [vine] has had.
  int _stagesOf(int vine, DateTime now) =>
      (now.difference(_startOf(vine)).inMilliseconds ~/
              plantStage.inMilliseconds)
          .clamp(0, vinePlans[vine].over);

  /// How much of its full length [vine] has, 0 to 1.
  double grownAt(int vine, DateTime now) =>
      _stagesOf(vine, now) / vinePlans[vine].over;

  MoneyPlant standingIn(PlantVase vase) => _with(vase: vase);

  /// How much of its full length [vine] had left after its last cut, or 0 if
  /// it was never cut.
  double cutAt(int vine) => (cuts[vine] ?? 0) / vinePlans[vine].over;

  /// When the earliest of the vines that are overgrown now became so.
  DateTime? _firstOvergrown(DateTime now) {
    DateTime? first;
    for (var i = 0; i < vinePlans.length; i++) {
      final after = vinePlans[i].overgrownAfter;
      if (after == null) continue;
      final at = _startOf(i).add(plantStage * after);
      if (at.isAfter(now)) continue;
      if (first == null || at.isBefore(first)) first = at;
    }
    return first;
  }

  /// Since when it has been overgrown without a break, or null if it is
  /// not.
  DateTime? overgrownSinceAt(DateTime now) {
    final first = _firstOvergrown(now);
    if (first == null) return null;
    final held = overgrownSince;
    return held != null && held.isBefore(first) ? held : first;
  }

  bool overgrownAt(DateTime now) => overgrownSinceAt(now) != null;

  /// Overgrown once any vine has run wild, heavily from the third. Before
  /// that, how full the vines around the bowl are, so a trim shows.
  PlantCondition conditionAt(DateTime now) {
    var wild = 0;
    var near = 0;
    var full = 0.0;
    for (var i = 0; i < vinePlans.length; i++) {
      final after = vinePlans[i].overgrownAfter;
      if (after == null) {
        near++;
        full += grownAt(i, now);
      } else if (!_startOf(i).add(plantStage * after).isAfter(now)) {
        wild++;
      }
    }
    if (wild >= 3) return PlantCondition.heavilyOvergrown;
    if (wild > 0) return PlantCondition.overgrown;
    full /= near;
    if (full < 0.15) return PlantCondition.sapling;
    if (full < 0.45) return PlantCondition.young;
    if (full < 0.8) return PlantCondition.growing;
    return PlantCondition.perfect;
  }

  /// This plant, without its goldfish if it has been neglected too long.
  MoneyPlant checkedAt(DateTime now) {
    if (!fish) return this;
    final since = overgrownSinceAt(now);
    if (since == null ||
        now.difference(since) < plantStage * fishNeglectStages) {
      return this;
    }
    return _with(fish: false);
  }

  /// The plant with [vine] cut [at] (0 to 1) of the way along its full
  /// length, growing on from there; what branched off further out goes with
  /// it. Null when there is nothing there to cut. Neglect is judged first,
  /// so a late trim does not save the goldfish.
  MoneyPlant? snippedAt(DateTime now, int vine, double at) {
    final before = checkedAt(now);
    final plan = vinePlans[vine];
    final shape = PlantGeometry.reference(seed, vase);
    // One by the bowl always keeps a leaf or two.
    final least = plan.far
        ? 0
        : ((plan.bare + 14) / shape.vines[vine].length * plan.over).ceil();
    var keep = math.max(least, (at * plan.over).floor());
    // One that ran wild is not left as a bare stalk.
    if (plan.far && keep < 4) keep = 0;
    if (keep >= before._stagesOf(vine, now)) return null;

    final start = keep == 0
        ? now.add(plantStage * _restStages)
        : now.subtract(plantStage * keep);
    final starts = {...regrown, vine: start};
    final cut = {...cuts, vine: keep};
    for (var i = 0; i < vinePlans.length; i++) {
      if (vinePlans[i].offshootOf != vine) continue;
      final branch = (shape.branchOf(i) * plan.over).ceil();
      if (keep >= branch) continue;
      // It comes back once there is a stem to branch off again.
      final again = start.add(plantStage * branch);
      if (again.isAfter(_startOf(i))) starts[i] = again;
      cut[i] = 0;
    }
    final snipped = before._with(regrown: starts, cuts: cut);
    final stillOvergrown = snipped._firstOvergrown(now) != null;
    return snipped._with(
      overgrownSince: () =>
          stillOvergrown ? before.overgrownSinceAt(now) : null,
    );
  }
}

final moneyPlantProvider =
    AsyncNotifierProvider<MoneyPlantController, MoneyPlant>(
      MoneyPlantController.new,
    );

/// Keeps the plant on this phone.
class MoneyPlantController extends AsyncNotifier<MoneyPlant> {
  static const _key = 'money_plant_v1';

  @override
  Future<MoneyPlant> build() async {
    final now = DateTime.now();
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_key);
      if (stored != null) {
        try {
          final plant = MoneyPlant.fromJson(
            jsonDecode(stored) as Map<String, dynamic>,
          );
          final checked = plant.checkedAt(now);
          if (!identical(checked, plant)) await _save(checked);
          return checked;
        } catch (_) {
          // Unreadable: plant a new one over it.
        }
      }
      final plant = MoneyPlant.sprout(math.Random(), now);
      await _save(plant);
      return plant;
    } catch (_) {
      // No storage: still something on the desk.
      return MoneyPlant(
        seed: 7,
        variety: PlantVariety.goldenPothos,
        born: now.subtract(plantStage * plantStartStage),
      );
    }
  }

  /// Saves the loss of a neglected goldfish as the clock moves on.
  void check(DateTime now) {
    final plant = state.value;
    if (plant == null) return;
    final checked = plant.checkedAt(now);
    if (identical(checked, plant)) return;
    state = AsyncData(checked);
    _save(checked);
  }

  /// Cuts [vine] where it was touched (see [MoneyPlant.snippedAt]). False
  /// when there was nothing to cut.
  bool snip(DateTime now, int vine, double at) {
    check(now);
    final next = state.value?.snippedAt(now, vine, at);
    if (next == null) return false;
    state = AsyncData(next);
    _save(next);
    return true;
  }

  /// Moves the plant into another [vase].
  void choose(PlantVase vase) {
    final plant = state.value;
    if (plant == null || plant.vase == vase) return;
    final next = plant.standingIn(vase);
    state = AsyncData(next);
    _save(next);
  }

  Future<void> _save(MoneyPlant plant) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(plant.toJson()));
    } catch (_) {}
  }
}
