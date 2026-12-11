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

/// A vine longer than this can be cut.
const double _worthTrimming = 95;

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

/// One person's money plant: what it is, when it was planted, and where
/// each trimmed vine is growing back from.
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
    fish: random.nextInt(50) == 0,
    born: now.subtract(plantStage * plantStartStage),
  );

  factory MoneyPlant.fromJson(Map<String, dynamic> json) {
    DateTime time(Object ms) => DateTime.fromMillisecondsSinceEpoch(ms as int);
    final held = json['overgrownSince'];
    return MoneyPlant(
      seed: json['seed'] as int,
      variety: PlantVariety.values.byName(json['variety'] as String),
      born: time(json['born'] as Object),
      fish: json['fish'] as bool,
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

  /// For each vine that has been trimmed, the time it now counts its
  /// growth from.
  final Map<int, DateTime> regrown;

  /// When the present spell of being overgrown began, remembered across a
  /// trim that did not end it.
  final DateTime? overgrownSince;

  MoneyPlant _with({
    bool? fish,
    Map<int, DateTime>? regrown,
    DateTime? Function()? overgrownSince,
  }) => MoneyPlant(
    seed: seed,
    variety: variety,
    born: born,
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

  /// How much of its full length [vine] has, 0 to 1.
  double grownAt(int vine, DateTime now) {
    final stages =
        now.difference(_startOf(vine)).inMilliseconds ~/
        plantStage.inMilliseconds;
    return (stages / vinePlans[vine].over).clamp(0.0, 1.0);
  }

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

  /// Three of the long vines, cut back to a third: the overgrowth first,
  /// then the longest. Null when none is long enough. Neglect is judged
  /// first, so a late trim does not save the goldfish.
  MoneyPlant? trimmedAt(DateTime now) {
    final shape = PlantGeometry.reference(seed);
    double length(int i) => grownAt(i, now) * shape.vines[i].length;
    final long =
        [
          for (var i = 0; i < vinePlans.length; i++)
            if (length(i) > _worthTrimming) i,
        ]..sort((a, b) {
          if (vinePlans[a].far != vinePlans[b].far) {
            return vinePlans[a].far ? -1 : 1;
          }
          return length(b).compareTo(length(a));
        });
    if (long.isEmpty) return null;

    final before = checkedAt(now);
    final cut = before._with(
      regrown: {
        ...regrown,
        for (final i in long.take(3))
          i: now.subtract(
            plantStage * (grownAt(i, now) / 3 * vinePlans[i].over),
          ),
      },
    );
    final stillOvergrown = cut._firstOvergrown(now) != null;
    return cut._with(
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

  /// Cuts back the long vines. False when there was nothing to cut.
  bool trim(DateTime now) {
    check(now);
    final next = state.value?.trimmedAt(now);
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
