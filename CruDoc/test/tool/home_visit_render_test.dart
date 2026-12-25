// ignore_for_file: unused_import
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:doctor_management_app/core/services/api_gateway.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/dashboard_providers.dart';
import 'package:doctor_management_app/features/mobile/mobile_home.dart';
import 'package:doctor_management_app/features/mobile/mobile_schedule.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/queue/data/model/queue_entry_model.dart';
import 'package:doctor_management_app/features/queue/data/provider/queue_providers.dart';
import 'package:doctor_management_app/features/queue/data/repo/queue_repository.dart';
import 'package:doctor_management_app/core/services/row_undo.dart';
import 'package:doctor_management_app/features/appointments/presentation/home_visit/home_visit_trip.dart';
import 'package:doctor_management_app/features/consult/presentation/consult_screen.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

import 'package:doctor_management_app/core/clinic/clinic_access.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/providers/specialty_provider.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/files/data/files_providers.dart';
import 'package:doctor_management_app/features/mobile/activity/activity_feed.dart'
    show activityUnreadProvider;
import 'package:doctor_management_app/features/dashboard/data/providers/doctor_identity_provider.dart';
import 'package:doctor_management_app/features/dashboard/data/providers/wrap_up_providers.dart';
import 'package:doctor_management_app/features/scribe/data/models/consultation_note.dart';
import 'package:doctor_management_app/features/inventory/data/models/medicine_model.dart';
import 'package:doctor_management_app/features/inventory/data/providers/inventory_providers.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/revenue/data/models/revenue_entry.dart';
import 'package:doctor_management_app/features/revenue/data/providers/revenue_providers.dart';
import 'package:doctor_management_app/features/subscription/data/doctor_subscription_service.dart';
import 'package:doctor_management_app/features/advisor/data/advisor_providers.dart';

import '../dashboard/dashboard_fixtures.dart' as f;
import '../patients/patients_fixtures.dart' show loadGoldenFonts;

/// Photographs a home visit: its cards, the card growing into the way there,
/// and each step of the trip. The map is a drawn stand-in. Run alone:
///   flutter test test/tool/home_visit_render_test.dart --dart-define=OUT=dir
const _out = String.fromEnvironment('OUT');

const _home = LatLng(19.2563, 72.85767);

/// Streets, a pin and the road, placed as the camera says.
class _Maps
    with MockPlatformInterfaceMixin
    implements GoogleMapsFlutterPlatform {
  @override
  void dispose({required int mapId}) {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      i.memberName.toString().startsWith('Symbol("on')
      ? const Stream<Never>.empty()
      : Future<Null>.value();
  @override
  Widget buildViewWithConfiguration(
    int creationId,
    void Function(int) onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
  }) => _Created(
    onCreated: () => onPlatformViewCreated(creationId),
    child: CustomPaint(
      size: Size.infinite,
      painter: _Streets(
        mapConfiguration.padding ?? EdgeInsets.zero,
        mapObjects,
      ),
    ),
  );
}

/// Says the map is there, as the real one does.
class _Created extends StatefulWidget {
  const _Created({required this.onCreated, required this.child});
  final VoidCallback onCreated;
  final Widget child;
  @override
  State<_Created> createState() => _CreatedState();
}

class _CreatedState extends State<_Created> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.onCreated());
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _Streets extends CustomPainter {
  _Streets(this.pad, this.objects);
  final EdgeInsets pad;
  final MapObjects objects;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(const Color(0xFFE8ECE4), BlendMode.src);
    final road = Paint()..color = Colors.white;
    for (var i = -10; i < 40; i++) {
      road.strokeWidth = i % 4 == 0 ? 12 : 5;
      canvas.drawLine(
        Offset(i * 46.0, 0),
        Offset(i * 46.0 + 90, size.height),
        road,
      );
      canvas.drawLine(
        Offset(0, i * 58.0),
        Offset(size.width, i * 58.0 - 60),
        road,
      );
    }
    final mid = pad.deflateRect(Offset.zero & size).center;
    Offset at(LatLng p) =>
        mid +
        Offset(
          (p.longitude - _home.longitude) * 9000,
          -(p.latitude - _home.latitude) * 9000,
        );
    for (final l in objects.polylines) {
      canvas.drawPoints(
        ui.PointMode.polygon,
        [for (final p in l.points) at(p)],
        Paint()
          ..color = l.color
          ..strokeWidth = l.width.toDouble()
          ..strokeCap = StrokeCap.round,
      );
    }
    for (final m in objects.markers) {
      canvas.drawCircle(at(m.position), 11, Paint()..color = Colors.green);
      canvas.drawCircle(at(m.position), 4, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(_Streets old) => true;
}

class _Gps extends GeolocatorPlatform {
  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.whileInUse;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) =>
      Stream.value(
        Position(
          latitude: 19.24,
          longitude: 72.845,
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
}

class _Queue extends Fake implements QueueRepository {
  _Queue(this.token);
  final ValueNotifier<QueueEntry> token;
  @override
  Future<(T, RowUndo?)> undoable<T>(
    Future<T> Function() action, {
    Iterable<String> entryIds = const [],
    Iterable<String> visitIds = const [],
    bool deletes = false,
  }) async => (await action(), null);
  @override
  dynamic noSuchMethod(Invocation i) {
    token.value = token.value.copyWith(status: QueueStatus.inConsultation);
    return Future.value(token.value);
  }
}

String _encode(List<LatLng> points) {
  final out = StringBuffer();
  var a = 0, b = 0;
  void put(int v) {
    v = v < 0 ? ~(v << 1) : v << 1;
    while (v >= 0x20) {
      out.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    out.writeCharCode(v + 63);
  }

  for (final p in points) {
    final x = (p.latitude * 1e5).round(), y = (p.longitude * 1e5).round();
    put(x - a);
    put(y - b);
    a = x;
    b = y;
  }
  return out.toString();
}

void main() {
  for (final evening in [false, true]) {
    testWidgets(
      'photographs a home visit, evening $evening',
      skip: _out.isEmpty,
      (t) async {
        Directory(_out).createSync(recursive: true);
        await loadGoldenFonts();
        SharedPreferences.setMockInitialValues({});
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        GoogleMapsFlutterPlatform.instance = _Maps();
        GeolocatorPlatform.instance = _Gps();
        ApiGateway.urlForTesting = 'https://gateway.test';
        ApiGateway.idToken = () async => 't';
        t.view.devicePixelRatio = 2;
        t.view.physicalSize = const Size(822, 1826);
        t.view.padding = const FakeViewPadding(top: 80, bottom: 48);
        t.view.viewPadding = const FakeViewPadding(top: 80, bottom: 48);
        addTearDown(t.view.reset);
        final now = DateTime(2026, 9, 23, 10);
        final patient = f.fixturePatients.first;
        final visit = Visit(
          id: 'v',
          patientId: patient.id,
          scheduledStart: DateTime(2026, 9, 23, 10, 20),
          durationMinutes: 30,
          address: '19.25630, 72.85767',
          latitude: _home.latitude,
          longitude: _home.longitude,
          visitType: VisitType.home,
          status: VisitStatus.scheduled,
          treatmentType: 'Knee pain',
          createdAt: now,
          updatedAt: now,
        );
        final queue = ValueNotifier<QueueEntry>(
          QueueEntry(
            id: 'q',
            patientId: patient.id,
            tokenNumber: 1,
            queueDate: '2026-09-23',
            status: QueueStatus.waiting,
            checkedInAt: visit.scheduledStart,
            linkedVisitId: 'v',
            createdAt: now,
            updatedAt: now,
          ),
        );
        Stream<List<QueueEntry>> tokens() async* {
          yield [queue.value];
          final c = Stream.periodic(const Duration(milliseconds: 20));
          yield* c.map((_) => [queue.value]);
        }

        final edge = GlobalKey();
        Future<void> shot(String name) async {
          await t.runAsync(() async {
            final img =
                await (edge.currentContext!.findRenderObject()!
                        as RenderRepaintBoundary)
                    .toImage(pixelRatio: 2);
            final b = await img.toByteData(format: ui.ImageByteFormat.png);
            File(
              '$_out/${evening ? 'eve' : 'day'}_$name.png',
            ).writeAsBytesSync(b!.buffer.asUint8List());
          });
        }

        Future<void> settle([int n = 12]) async {
          for (var i = 0; i < n; i++) {
            await t.pump(const Duration(milliseconds: 100));
          }
        }

        Widget app(Widget home) => ProviderScope(
          key: UniqueKey(),
          overrides: [
            dashboardNowProvider.overrideWithValue(now),
            recentRevenueEntriesProvider.overrideWith((_) => Stream.value([])),
            medicinesStreamProvider.overrideWith((_) => Stream.value([])),
            doctorIdentityProvider.overrideWithValue(f.fixtureIdentity),
            todaysScribeNotesProvider.overrideWithValue([]),
            subscriptionInfoProvider.overrideWith(
              (_) => Stream.value(f.fixturePlan),
            ),
            clinicAccessProvider.overrideWith(
              (_) => Stream.value(ClinicAccess.owner('dr-deshpande')),
            ),
            activityUnreadProvider.overrideWithValue(false),
            queueRepositoryProvider.overrideWithValue(_Queue(queue)),
            isPhysiotherapyProvider.overrideWithValue(true),
            isDentistProvider.overrideWithValue(false),
            patientRecordsProvider.overrideWith((_, _) async => []),
            patientFilesProvider.overrideWith((_, _) async => []),
            adviceProvider.overrideWithValue(const []),
            allVisitsProvider.overrideWith((_) => Stream.value([visit])),
            patientsStreamProvider.overrideWith((_) => Stream.value([patient])),
            todaysQueueProvider.overrideWith((_) => tokens()),
            allQueueProvider.overrideWith((_) => tokens()),
          ],
          child: RepaintBoundary(
            key: edge,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: evening ? CruTheme.evening() : CruTheme.day(),
              home: Scaffold(
                backgroundColor: evening
                    ? CruColors.evening.canvas
                    : const Color(0xFFDCE8FF),
                body: home,
              ),
            ),
          ),
        );
        await http.runWithClient(
          () async {
            await t.pumpWidget(
              app(const MobileHomeScreen(enabledModules: ['appointments'])),
            );
            await settle();
            if (find.text('Not now').evaluate().isNotEmpty) {
              await t.tap(find.text('Not now'));
              await settle();
            }
            await t.drag(find.byType(ListView).first, const Offset(0, -420));
            await settle();
            await shot('1_home');

            queue.value = queue.value.copyWith(travelStartedAt: now);
            await settle();
            await shot('2_home_going');
            await t.tap(find.text('Open the map'));
            await t.pump();
            for (var i = 0; i < 6; i++) {
              await t.pump(Duration(milliseconds: i == 0 ? 1 : 45));
              await shot('3_grow_$i');
            }
            await settle(20);
            await shot('4_trip');
            queue.value = queue.value.copyWith(
              arrivedAt: now.add(const Duration(minutes: 14)),
            );
            await settle();
            await shot('5_arrived');
            if (evening) {
              // On from the map into the consultation, and back into the card.
              await t.tap(find.text('Start treatment'));
              await t.pump();
              for (var i = 0; i < 6; i++) {
                await t.pump(const Duration(milliseconds: 60));
                await shot('6_treat_$i');
              }
              await settle();
              await shot('6_treating');
              expect(find.byType(ConsultScreen), findsOneWidget);
              expect(find.byType(HomeVisitTripScreen), findsNothing);
              await t.binding.handlePopRoute();
              await settle();
              await shot('6_home_treating');
              return;
            }
            final drag = await t.startGesture(const Offset(200, 60));
            await drag.moveBy(const Offset(0, 30));
            await drag.moveBy(const Offset(0, 170));
            await t.pump();
            await shot('5_drag');
            await drag.up();
            await t.pump();
            for (var i = 0; i < 5; i++) {
              await t.pump(const Duration(milliseconds: 60));
              await shot('5_shrink_$i');
            }
            await settle();
            await shot('6_home_arrived');

            queue.value = QueueEntry(
              id: 'q',
              patientId: patient.id,
              tokenNumber: 1,
              queueDate: '2026-09-23',
              status: QueueStatus.waiting,
              checkedInAt: visit.scheduledStart,
              linkedVisitId: 'v',
              createdAt: now,
              updatedAt: now,
            );
            await t.pumpWidget(
              app(const MobileScheduleScreen(enabledModules: ['appointments'])),
            );
            await settle(20);
            ProviderScope.containerOf(
              t.element(find.byType(MobileScheduleScreen)),
            ).read(mobileScheduleDayProvider.notifier).select(now);
            await settle(20);
            await shot('7_schedule_closed');
            await t.tap(find.textContaining('Priya').first);
            await settle();
            await shot('7_schedule');
          },
          () => MockClient(
            (_) async => http.Response(
              jsonEncode({
                'routes': [
                  {
                    'duration': '840s',
                    'distanceMeters': 5200,
                    'polyline': {
                      'encodedPolyline': _encode(const [
                        LatLng(19.24, 72.845),
                        LatLng(19.246, 72.846),
                        LatLng(19.248, 72.856),
                        _home,
                      ]),
                    },
                  },
                ],
              }),
              200,
            ),
          ),
        );
        await t.pumpWidget(const SizedBox());
        await t.pump(const Duration(seconds: 3));
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
