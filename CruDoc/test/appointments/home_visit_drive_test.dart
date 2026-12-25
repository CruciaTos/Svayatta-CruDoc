import 'dart:async';
import 'dart:convert';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/home_visit_drive.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/features/queue/domain/visit_stage.dart';

class _Gps extends GeolocatorPlatform {
  final moves = StreamController<Position>.broadcast();
  bool get followed => moves.hasListener;

  void at(double lat, double lng) => moves.add(
    Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime(2026),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    ),
  );

  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      moves.stream;
}

class _Queue implements QueueRepository {
  final moved = <VisitStage>[];
  @override
  Future<void> moveVisitToStage(
    Visit visit,
    VisitStage stage, {
    bool allowConcurrent = false,
  }) async => moved.add(stage);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('crudoc/trip');
  final now = DateTime(2026, 9, 23, 10);
  final visit = Visit(
    id: 'v',
    patientId: 'p',
    scheduledStart: now,
    durationMinutes: 30,
    address: 'Borivali',
    latitude: 19.02,
    longitude: 72,
    visitType: VisitType.home,
    status: VisitStatus.scheduled,
    treatmentType: 'Knee pain',
    createdAt: now,
    updatedAt: now,
  );
  QueueEntry token({DateTime? going, DateTime? arrived}) => QueueEntry(
    id: 'q',
    patientId: 'p',
    tokenNumber: 1,
    queueDate: '2026-09-23',
    status: QueueStatus.waiting,
    checkedInAt: now,
    linkedVisitId: 'v',
    createdAt: now,
    updatedAt: now,
    travelStartedAt: going,
    arrivedAt: arrived,
  );

  late _Gps gps;
  late _Queue repo;
  late StreamController<List<QueueEntry>> queue;
  late List<MethodCall> calls;
  late int asked;
  late int reopened;
  final screen = Object();

  void run(
    void Function(FakeAsync, HomeVisitDrive) body, {
    TargetPlatform on = TargetPlatform.android,
  }) => fakeAsync((time) {
    debugDefaultTargetPlatformOverride = on;
    GeolocatorPlatform.instance = gps = _Gps();
    ApiGateway.urlForTesting = 'https://gateway.test';
    ApiGateway.idToken = () async => 't';
    repo = _Queue();
    queue = StreamController();
    calls = [];
    asked = reopened = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (c) async {
          calls.add(c);
          return null;
        });
    http.runWithClient(
      () {
        final box = ProviderContainer(
          overrides: [
            todaysQueueProvider.overrideWith((_) => queue.stream),
            queueRepositoryProvider.overrideWithValue(repo),
            isPhysiotherapyProvider.overrideWithValue(true),
          ],
        );
        final drive = box.read(homeVisitDriveProvider);
        queue.add([token(going: now)]);
        time.flushMicrotasks();
        drive.open(screen, visit, name: 'Meera Shah', reopen: () => reopened++);
        time.elapse(const Duration(seconds: 1));
        gps.at(19, 72);
        time.elapse(const Duration(seconds: 1));
        body(time, drive);
        box.dispose();
        time.elapse(const Duration(seconds: 1));
      },
      () => MockClient((_) async {
        asked++;
        return http.Response(
          jsonEncode({
            'routes': [
              {
                'duration': '720s',
                'distanceMeters': 2200,
                // 19,72 to 19.02,72
                'polyline': {'encodedPolyline': r'''_}}rB_omvL_|B?'''},
              },
            ],
          }),
          200,
        );
      }),
    );
    debugDefaultTargetPlatformOverride = null;
  });

  Map<Object?, Object?> card() =>
      calls.lastWhere((c) => c.method == 'show').arguments
          as Map<Object?, Object?>;

  void tap(FakeAsync time, String what) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(MethodCall(what)),
          (_) {},
        );
    time.elapse(const Duration(seconds: 1));
  }

  test('the card follows the drive after the screen is closed', () {
    run((time, drive) {
      expect(card()['title'], '12 min · 2.2 km');
      expect(card()['text'], startsWith('Meera Shah · there by '));
      expect(card()['chip'], '12 min');
      expect(card()['progress'], 0);
      expect(card()['directions'], contains('destination=19.02,72.0'));

      drive.close(screen);
      gps.at(19.01, 72);
      time.elapse(const Duration(seconds: 1));
      expect(gps.followed, isTrue);
      expect(card()['title'], '6 min · 1.1 km');
      expect(card()['progress'], 50);
      expect(asked, 1);

      gps.at(19.0199, 72);
      time.elapse(const Duration(seconds: 1));
      expect(card()['title'], "You're there");
    });
  });

  test('arriving on the card moves the visit and ends the drive', () {
    run((time, drive) {
      drive.close(screen);
      tap(time, 'arrived');
      expect(repo.moved, [VisitStage.waiting]);
      expect(calls.last.method, 'hide');
      expect(gps.followed, isFalse);
    });
  });

  test('arriving in the app, or signing out, takes the card away', () {
    for (final next in [
      [token(going: now, arrived: now)],
      <QueueEntry>[],
    ]) {
      run((time, drive) {
        drive.close(screen);
        queue.add(next);
        time.elapse(const Duration(seconds: 1));
        expect(calls.last.method, 'hide');
        expect(gps.followed, isFalse);
      });
    }
  });

  test('a swiped card stays away and the phone is no longer followed', () {
    run((time, drive) {
      drive.close(screen);
      tap(time, 'dismissed');
      expect(calls.last.method, 'hide');
      calls.clear();
      gps.at(19.01, 72);
      time.elapse(const Duration(minutes: 2));
      expect(calls.where((c) => c.method == 'show'), isEmpty);
      expect(gps.followed, isFalse);
    });
  });

  test('a tap brings the trip back, once', () {
    run((time, drive) {
      tap(time, 'open');
      expect(reopened, 0);
      drive.close(screen);
      tap(time, 'open');
      expect(reopened, 1);
    });
  });

  test('an iPhone has no card, so closing the screen ends the drive', () {
    run((time, drive) {
      expect(gps.followed, isTrue);
      drive.close(screen);
      expect(gps.followed, isFalse);
      expect(calls, isEmpty);
    }, on: TargetPlatform.iOS);
  });
}
