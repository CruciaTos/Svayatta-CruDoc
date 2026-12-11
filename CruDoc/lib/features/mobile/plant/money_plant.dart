import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/features/mobile/plant/plant_varieties.dart';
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

/// A trim never takes the plant back past this stage.
const int _trimFloor = 24;

/// How many stages of growth one snip takes off, 1 to 7: nearly always 4
/// or fewer.
int trimDepth(math.Random random) {
  const chances = [22, 25, 22, 19, 6, 4, 2]; // out of 100, for 1 to 7
  var roll = random.nextInt(100);
  var stages = 1;
  while (roll >= chances[stages - 1]) {
    roll -= chances[stages - 1];
    stages++;
  }
  return stages;
}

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
const fishDeal = 2;

@immutable
class MoneyPlant {
  const MoneyPlant({
    required this.seed,
    required this.variety,
    required this.born,
    this.fish = false,
    this.regrown = const {},
    this.overgrownSince,
  });

  /// A new plant: the variety, and whether a goldfish comes with it, are
  /// decided here once.
  factory MoneyPlant.sprout(math.Random random, DateTime now) => MoneyPlant(
    seed: random.nextInt(1 << 30),
    variety: PlantVariety.deal(random),
    fish: random.nextInt(20) == 0,
    born: now.subtract(plantStage * plantStartStage),
  );

  factory MoneyPlant.fromJson(Map<String, dynamic> json) {
    DateTime time(Object ms) => DateTime.fromMillisecondsSinceEpoch(ms as int);
    final held = json['overgrownSince'];
    return MoneyPlant(
      seed: json['seed'] as int,
      variety: PlantVariety.values.byName(json['variety'] as String),
      born: time(json['born'] as Object),
      // Plants from before the fish were redone get a fresh deal, fixed by
      // their seed: fish or not, everyone starts again.
      fish: (json['fishDeal'] as int? ?? 1) >= fishDeal
          ? json['fish'] as bool
          : math.Random((json['seed'] as int) ^ 0xf15d).nextInt(20) == 0,
      regrown: {
        for (final e in (json['regrown'] as Map<String, dynamic>).entries)
          int.parse(e.key): time(e.value as Object),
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
    'regrown': {
      for (final e in regrown.entries)
        '${e.key}': e.value.millisecondsSinceEpoch,
    },
    'overgrownSince': overgrownSince?.millisecondsSinceEpoch,
  };

  /// Shapes the vines, so they never move between launches.
  final int seed;
  final PlantVariety variety;
  final DateTime born;

  /// A goldfish lives in the bowl. Once lost it never comes back.
  final bool fish;

  /// Vines that count their growth from a time of their own: ones cut back
  /// by an earlier version of the trim.
  final Map<int, DateTime> regrown;

  /// When the present spell of being overgrown began, remembered across a
  /// trim that did not end it.
  final DateTime? overgrownSince;

  MoneyPlant _with({
    DateTime? born,
    bool? fish,
    Map<int, DateTime>? regrown,
    DateTime? Function()? overgrownSince,
  }) => MoneyPlant(
    seed: seed,
    variety: variety,
    born: born ?? this.born,
    fish: fish ?? this.fish,
    regrown: regrown ?? this.regrown,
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

  /// The plant as it was [stages] stages of growth ago, growing on from
  /// there. Null when it is too small to cut. Neglect is judged first, so a
  /// late trim does not save the goldfish.
  MoneyPlant? trimmedAt(DateTime now, int stages) {
    final before = checkedAt(now);
    // A plant past its last stage has looked the same ever since, so count
    // it as no older than that.
    final oldest = now.subtract(plantStage * plantLastStage);
    final aged = before._with(born: born.isBefore(oldest) ? oldest : born);
    // When it last grew: just now, unless every vine has been full a while.
    var grew = aged.born;
    for (var i = 0; i < vinePlans.length; i++) {
      final had = aged._stagesOf(i, now);
      if (had == 0) continue;
      final at = aged._startOf(i).add(plantStage * had);
      if (at.isAfter(grew)) grew = at;
    }
    final age =
        grew.difference(aged.born).inMilliseconds ~/ plantStage.inMilliseconds;
    final cut = math.min(stages, age - _trimFloor);
    if (cut <= 0) return null;

    // Moving every start later by this much turns the clock back.
    final back = now.difference(grew) + plantStage * cut;
    final trimmed = aged._with(
      born: aged.born.add(back),
      regrown: {for (final e in regrown.entries) e.key: e.value.add(back)},
    );
    final stillOvergrown = trimmed._firstOvergrown(now) != null;
    return trimmed._with(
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
  final _random = math.Random();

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

  /// Snips a little off. False when the plant is too small to cut.
  bool trim(DateTime now) {
    check(now);
    final next = state.value?.trimmedAt(now, trimDepth(_random));
    if (next == null) return false;
    state = AsyncData(next);
    _save(next);
    return true;
  }

  Future<void> _save(MoneyPlant plant) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(plant.toJson()));
    } catch (_) {}
  }
}
