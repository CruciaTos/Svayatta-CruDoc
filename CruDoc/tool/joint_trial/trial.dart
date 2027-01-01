import 'package:doctor_management_app/features/therapy/domain/joint_angle.dart';

/// Within this many degrees of the goniometer is good enough, and this many
/// in ten readings have to be (docs/camera_trial.md, part 2).
const kClose = 10, kNeeded = 9, kPeople = 20;

/// One movement measured with the app and with a goniometer. There is no name
/// in it: a person is a number.
class TrialReading {
  const TrialReading({
    required this.person,
    required this.move,
    required this.left,
    required this.at,
    this.one,
    this.two,
    this.goniometer,
  });

  factory TrialReading.fromJson(Map<String, dynamic> j) => TrialReading(
    person: j['person'] as int,
    move: JointMove.values.byName(j['move'] as String),
    left: j['left'] as bool,
    at: DateTime.parse(j['at'] as String),
    one: j['one'] as int?,
    two: j['two'] as int?,
    goniometer: j['goniometer'] as int?,
  );

  final int person;
  final JointMove move;
  final bool left;
  final DateTime at;

  /// What the app said from one photo and from two. Null when it gave none.
  final int? one;
  final int? two;
  final int? goniometer;

  Map<String, dynamic> toJson() => {
    'person': person,
    'move': move.name,
    'left': left,
    'at': at.toIso8601String(),
    'one': ?one,
    'two': ?two,
    'goniometer': ?goniometer,
  };
}

/// How many readings were near the goniometer's. One the app refused is not a
/// miss; it is counted by itself.
typedef TrialScore = ({int close, int all, int refused});

TrialScore trialScore(
  Iterable<TrialReading> readings,
  int? Function(TrialReading) said,
) {
  var close = 0, all = 0, refused = 0;
  for (final r in readings) {
    final app = said(r), real = r.goniometer;
    if (r.one == null && r.two == null) {
      refused++;
    } else if (app != null && real != null) {
      all++;
      if ((app - real).abs() <= kClose) close++;
    }
  }
  return (close: close, all: all, refused: refused);
}

/// Whether [score] meets the rule; null until there is enough to say.
bool? trialPasses(TrialScore score, int people) =>
    people < kPeople || score.all == 0
    ? null
    : score.close * 10 >= score.all * kNeeded;

/// The readings as a table to paste into a spreadsheet.
String trialTable(Iterable<TrialReading> readings) => [
  'Person\tMovement\tSide\tOne photo\tTwo photos\tGoniometer\tWhen',
  for (final r in readings)
    [
      r.person,
      '${r.move.region} ${r.move.move.toLowerCase()}',
      r.left ? 'left' : 'right',
      r.one ?? '',
      r.two ?? '',
      r.goniometer ?? '',
      r.at.toIso8601String().substring(0, 16).replaceFirst('T', ' '),
    ].join('\t'),
].join('\n');
