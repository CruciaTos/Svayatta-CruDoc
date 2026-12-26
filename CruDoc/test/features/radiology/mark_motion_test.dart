import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:doctor_management_app/features/radiology/ai/rad_ai.dart';
import 'package:doctor_management_app/features/radiology/data/tooth_marks.dart';
import 'package:doctor_management_app/features/radiology/imaging/rad_pixels.dart';
import 'package:doctor_management_app/features/radiology/viewer/annotation_painter.dart';
import 'package:doctor_management_app/features/radiology/viewer/mark_motion.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_pane.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewer_prefs.dart';
import 'package:doctor_management_app/features/radiology/viewer/viewport.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

RadToothMark _m(
  String id, {
  double x = 0.1,
  String status = 'pending',
  RadMarkSource source = RadMarkSource.ai,
}) => RadToothMark(
  imageId: 'i',
  source: source,
  finding: RadAiFinding(
    id: id,
    kind: RadAiKind.caries,
    label: '',
    confidence: 0.8,
    box: Rect.fromLTWH(x, 0.2, 0.1, 0.2),
    status: status,
  ),
);

int _leftFirst(RadToothMark a, RadToothMark b) =>
    a.finding.box!.left.compareTo(b.finding.box!.left);

/// A clock with nothing on it yet, at rest.
RadMarkMotion _motion(WidgetTester t, [List<RadToothMark> marks = const []]) {
  final motion = RadMarkMotion(const TestVSync())..update(marks, scene: 'i');
  addTearDown(motion.dispose);
  return motion;
}

RadMarkLook _look(RadMarkMotion m, String id) =>
    m.look(m.items.singleWhere((i) => i.mark.id == id));

/// The line's width on a box large enough not to be drawn finer.
double _width(RadMarkLook l) => radBoxLine(200, l).width;

Future<void> _after(WidgetTester t, int ms) =>
    t.pump(Duration(milliseconds: ms));

void main() {
  testWidgets('what is already there is at rest, with no ticker', (t) async {
    final m = _motion(t, [_m('a'), _m('b', status: 'accepted')]);
    final a = _look(m, 'a'), b = _look(m, 'b');
    expect((a.opacity, a.outset, a.scale, _width(a), a.solid), (1, 0, 1, 2, 0));
    expect((b.opacity, b.solid), (1, 1));
    expect(m.isActive, isFalse);
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('a small box is drawn finer, easing in as it shrinks', (t) async {
    final dashed = _look(_motion(t, [_m('a')]), 'a');
    expect(radBoxLine(200, dashed), (width: 2.0, dash: 6.0, gap: 4.0));
    expect(radBoxLine(32, dashed), (width: 2.0, dash: 6.0, gap: 4.0));
    expect(radBoxLine(24, dashed), (width: 1.5, dash: 3.0, gap: 2.5));
    expect(radBoxLine(5, dashed), (width: 1.5, dash: 3.0, gap: 2.5));
    // Half way between, half way there: zooming never makes it jump.
    expect(radBoxLine(28, dashed), (width: 1.75, dash: 4.5, gap: 3.25));
    final solid = _look(_motion(t, [_m('a', status: 'accepted')]), 'a');
    expect(radBoxLine(10, solid).gap, 0);
  });

  testWidgets('the cards start no clock when a suggestion is accepted', (
    t,
  ) async {
    final m = RadMarkMotion(const TestVSync(), lines: false)
      ..update([_m('a')], scene: 'i');
    addTearDown(m.dispose);
    m.update([_m('a', status: 'accepted')], scene: 'i');
    expect(_look(m, 'a').solid, 1);
    expect(m.isActive, isFalse);
  });

  testWidgets('boxes arrive left to right and end exactly at rest', (t) async {
    final m = _motion(t);
    m.update(
      [_m('c', x: 0.7), _m('a', x: 0.1), _m('b', x: 0.4)],
      scene: 'i',
      order: _leftFirst,
    );
    final start = _look(m, 'a');
    expect((start.opacity, start.outset), (0, 6));
    await _after(t, 0);
    await _after(t, 120);
    final a = _look(m, 'a'), b = _look(m, 'b'), c = _look(m, 'c');
    expect(a.appear, greaterThan(b.appear));
    expect(b.appear, greaterThan(c.appear));
    expect(c.appear, 0);
    await _after(t, 600);
    for (final id in ['a', 'b', 'c']) {
      final l = _look(m, id);
      expect((l.opacity, l.outset, l.scale, _width(l)), (1, 0, 1, 2));
    }
    expect(m.isActive, isFalse);
  });

  testWidgets('however many, all in by 700 ms', (t) async {
    final m = _motion(t);
    final many = [for (var i = 0; i < 40; i++) _m('$i', x: i / 50)];
    m.update(many, scene: 'i', order: _leftFirst);
    await _after(t, 0);
    await _after(t, 699);
    expect(m.isActive, isTrue);
    await _after(t, 2);
    expect(m.items.every((i) => m.look(i).opacity == 1), isTrue);
    expect(m.isActive, isFalse);
  });

  testWidgets('a change of mind carries on from where it was', (t) async {
    final m = _motion(t, [_m('a')]);
    // Accept, then reject part way.
    m.update([_m('a', status: 'accepted')], scene: 'i');
    await _after(t, 0);
    await _after(t, 80);
    final mid = _look(m, 'a').solid;
    expect(mid, inExclusiveRange(0, 1));
    m.update([], scene: 'i');
    expect(_look(m, 'a').solid, mid);
    expect(_look(m, 'a').opacity, 1);
    await _after(t, 100);
    final going = _look(m, 'a');
    expect(going.opacity, inExclusiveRange(0, 1));
    expect(going.scale, inExclusiveRange(0.96, 1));
    // Back again before it was gone: no jump.
    m.update([_m('a')], scene: 'i');
    expect(_look(m, 'a').opacity, going.opacity);
    await _after(t, 300);
    expect((_look(m, 'a').opacity, _look(m, 'a').solid), (1, 0));
    expect(m.isActive, isFalse);
  });

  testWidgets('a removed mark is drawn while it leaves, then gone', (t) async {
    final m = _motion(t, [_m('a'), _m('b')]);
    m.update([_m('b')], scene: 'i');
    expect(m.items.map((i) => i.mark.id), ['a', 'b']);
    await _after(t, 0);
    await _after(t, 150);
    expect(m.items, hasLength(2));
    await _after(t, 60);
    expect(m.items.map((i) => i.mark.id), ['b']);
    expect(m.isActive, isFalse);
  });

  testWidgets('a picked mark thickens, the others step back', (t) async {
    final m = _motion(t, [_m('a'), _m('b')]);
    m.update([_m('a'), _m('b')], scene: 'i', picked: 'a');
    await _after(t, 0);
    await _after(t, 250);
    expect((_width(_look(m, 'a')), _look(m, 'a').pick), (3, 1));
    expect(_look(m, 'b').opacity, closeTo(0.35, 1e-9));
    expect(m.isActive, isFalse);
    m.update([_m('a'), _m('b')], scene: 'i');
    await _after(t, 0);
    await _after(t, 250);
    expect((_width(_look(m, 'a')), _look(m, 'b').opacity), (2, 1));
    // Picked on another image: nothing here is dimmed.
    m.update([_m('a'), _m('b')], scene: 'i', picked: 'elsewhere');
    expect(m.isActive, isFalse);
  });

  testWidgets('the box being labelled is there at once and only fades', (
    t,
  ) async {
    final m = _motion(t, [_m('a')]);
    final draft = _m(kDraftMarkId, source: RadMarkSource.hand);
    m.update([_m('a'), draft], scene: 'i', picked: 'a');
    expect(_look(m, kDraftMarkId).opacity, 1);
    await _after(t, 0);
    await _after(t, 250);
    expect(_look(m, kDraftMarkId).opacity, 1);
    m.update([_m('a')], scene: 'i');
    await _after(t, 0);
    await _after(t, 100);
    expect(_look(m, kDraftMarkId).scale, 1);
    await _after(t, 51);
    expect(m.items, hasLength(1));
    await _after(t, 100);
    expect(m.isActive, isFalse);
  });

  testWidgets("'Show on the image' fades the boxes out", (t) async {
    final m = _motion(t, [_m('a')]);
    m.update([_m('a')], scene: 'i', show: false);
    await _after(t, 0);
    await _after(t, 100);
    expect(_look(m, 'a').opacity, inExclusiveRange(0, 1));
    await _after(t, 101);
    expect(_look(m, 'a').opacity, 0);
    expect(m.isActive, isFalse);
  });

  testWidgets('reduced motion goes straight to rest', (t) async {
    final m = _motion(t, [_m('a')]);
    m.update([_m('b')], scene: 'i', reading: true, picked: 'b', still: true);
    expect(m.items.map((i) => i.mark.id), ['b']);
    expect((_look(m, 'b').opacity, _width(_look(m, 'b')), m.line), (1, 3, 0));
    expect(m.isActive, isFalse);
  });

  testWidgets('another image goes straight to rest', (t) async {
    final m = _motion(t, [_m('a')]);
    m.update([_m('b')], scene: 'j');
    expect(m.items.map((i) => i.mark.id), ['b']);
    expect(_look(m, 'b').opacity, 1);
    expect(m.isActive, isFalse);
  });

  testWidgets('the reading line loops, fades and stops the ticker', (t) async {
    final m = _motion(t);
    m.update([], scene: 'i', reading: true);
    await _after(t, 0);
    await _after(t, 450);
    expect((m.line, m.sweep), (1, 0.25));
    await _after(t, 1800 * 3);
    expect(m.sweep, closeTo(0.25, 1e-9));
    expect(m.isActive, isTrue);
    m.update([], scene: 'i');
    await _after(t, 100);
    expect(m.line, inExclusiveRange(0, 1));
    await _after(t, 120);
    expect(m.line, 0);
    expect(m.isActive, isFalse);
  });

  testWidgets('the viewport asks for no frame at rest', (t) async {
    final pane = RadPane(studyId: 's', imageId: 'i')
      ..px = RadPixels(
        width: 400,
        height: 200,
        values: Float32List(400 * 200),
        minValue: 0,
        maxValue: 1,
        lowPct: 0,
        highPct: 1,
      );
    addTearDown(pane.dispose);
    Widget view(
      List<RadToothMark> marks, {
      bool reading = false,
      String? picked,
    }) => MaterialApp(
      theme: CruTheme.day(),
      home: Scaffold(
        body: RadViewport(
          pane: pane,
          host: _Host(),
          tool: RadTool.select,
          annotations: const [],
          selectedId: null,
          mmPerPx: null,
          canAnnotate: true,
          active: true,
          showActive: false,
          loupe: false,
          title: 'OPG',
          marks: marks,
          selectedMark: picked,
          reading: reading,
        ),
      ),
    );

    await t.pumpWidget(view([_m('a')]));
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);

    await t.pumpWidget(view([_m('a')], reading: true));
    await _after(t, 500);
    expect(t.binding.hasScheduledFrame, isTrue);

    // The line has its own layer: the image and the marks are not repainted.
    final layers = find.byWidgetPredicate(
      (w) => w is RepaintBoundary && w.child is CustomPaint,
    );
    List<int> paints() => [
      for (var i = 0; i < 3; i++)
        t
            .renderObject<RenderRepaintBoundary>(layers.at(i))
            .debugAsymmetricPaintCount,
    ];
    final before = paints();
    for (var i = 0; i < 5; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final after = paints();
    expect(after[0], before[0], reason: 'image');
    expect(after[1], before[1] + 5, reason: 'reading line');
    expect(after[2], before[2], reason: 'marks');

    await t.pumpWidget(view([_m('a'), _m('b', x: 0.5)]));
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);

    // Picking a box that is out of the pane brings it to the middle.
    pane
      ..scale = 4
      ..touch();
    await t.pumpWidget(view([_m('a'), _m('b', x: 0.5)], picked: 'a'));
    await t.pumpAndSettle();
    final middle = pane.toScreen(0.15 * 400, 0.3 * 200);
    expect((middle - pane.viewport.center(Offset.zero)).distance, lessThan(1));
    expect(pane.scale, 4);
    expect(t.binding.hasScheduledFrame, isFalse);

    // Low-end mode: nothing moves, the reading line included.
    CruMotion.forceReduced = true;
    addTearDown(() => CruMotion.forceReduced = false);
    await t.pumpWidget(view([_m('a'), _m('b', x: 0.5)], reading: true));
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);
  });
}

class _Host implements RadViewportHost {
  @override
  final RadViewerPrefs prefs = const RadViewerPrefs();
  @override
  final RadRoiCache roi = RadRoiCache();
  @override
  bool get sliceLock => false;
  @override
  void viewChanged(RadPane pane) {}
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw UnimplementedError('${i.memberName}');
}
