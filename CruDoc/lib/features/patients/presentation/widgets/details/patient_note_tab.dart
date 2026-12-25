import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/utils/app_notice.dart';
import 'package:doctor_management_app/features/dental/presentation/providers/dental_desktop_providers.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/note_format.dart';
import 'package:doctor_management_app/features/dental/specialties/oralmed/oralmed_history.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/note_headings.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/patients/domain/patients_builder.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart'
    show PhysioRoundButton, PhysioTile, PhysioTone;
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// The copy button's icon, shared by every note.
const noteCopyIcon = CruIconData.glyph(PhosphorIconsRegular.copy);

/// Adds [text] under what the patient note already says, the way typing it
/// there would: a dentist's note lives in their oral medicine history, any
/// other note on the patient with its bold/italic/underline in a record
/// beside it. What is already written, and its styles, stay as they are.
/// Returns a function that puts the note back as it was, or null when there
/// was nothing to add or the note already has it.
Future<Future<void> Function()?> appendToPatientNote(
  ProviderContainer container, {
  required Patient patient,
  required bool dental,
  required String text,
}) async {
  final add = text.trim();
  if (add.isEmpty) return null;
  final kind = dental ? RecKind.omHistory : RecKind.noteStyle;
  final records = await container.read(
    patientRecordsProvider((patientId: patient.id, kind: kind)).future,
  );
  final existing = records.isEmpty ? null : records.first;
  final repo = container.read(patientRepositoryProvider);
  final current = dental
      ? omNoteText(existing)
      : (await repo.getPatient(patient.id))?.notes ?? patient.notes;
  if (current.contains(add)) return null;
  final next = current.trim().isEmpty ? add : '${current.trimRight()}\n\n$add';

  DentalRecord? record;
  if (dental) {
    final saved = existing?.data['notesRuns'];
    record = omNoteRecord(patient.id, existing, next, [
      if (saved is List)
        for (final r in saved)
          if (r is List)
            [
              for (final v in r)
                if (v is int) v,
            ],
    ]);
  } else {
    await repo.updateDoctorsNote(patient.id, next);
    // The styles belong to the text they were made on, which only grew.
    if (existing != null) {
      record = existing.copyWith(
        data: {'text': next, 'runs': existing.data['runs'] ?? const []},
        recordedAt: DateTime.now(),
      );
    }
  }
  if (record != null) {
    await container
        .read(dentalRecordsRepoProvider)
        .save(container.read(dentalDoctorIdProvider), record);
    container.invalidate(
      patientRecordsProvider((patientId: patient.id, kind: kind)),
    );
    container.invalidate(clinicRecordsProvider(kind));
  }

  final dentalRecords = container.read(dentalRecordsRepoProvider);
  final doctor = container.read(dentalDoctorIdProvider);
  final newRecord = record;
  // Everything read now, so it still works after the screen is gone.
  return () async {
    if (!dental) await repo.updateDoctorsNote(patient.id, current);
    if (existing != null) {
      await dentalRecords.save(doctor, existing);
    } else if (dental && newRecord != null) {
      // The note had no record: an empty one takes its place.
      await dentalRecords.save(
        doctor,
        omNoteRecord(patient.id, newRecord, '', const []),
      );
    }
    container.invalidate(
      patientRecordsProvider((patientId: patient.id, kind: kind)),
    );
    container.invalidate(clinicRecordsProvider(kind));
  };
}

/// A line above the note: condition, allergies and the like.
typedef NoteFact = ({
  String label,
  String value,
  CruIconData icon,
  PhysioTone? tone,
  VoidCallback? onTap,
});

/// The phone's patient note: a tab resting at the bottom of the patient
/// screen that pulls up to full height and is written in right there.
/// Saves itself when pushed down, when the app is left and when the screen
/// goes away.
///
/// Dentists' notes live in their oral medicine history record; everyone
/// else's is the note on the patient, with its bold/italic/underline kept
/// in a record beside it.
class PatientNoteTab extends ConsumerStatefulWidget {
  const PatientNoteTab({
    super.key,
    required this.patient,
    required this.dental,
    required this.canEdit,
    required this.closedHeight,
    this.facts = const [],
    this.onOpenChanged,
    this.startOpen = false,
  });

  final Patient patient;
  final bool dental;
  final bool canEdit;
  final double closedHeight;

  final List<NoteFact> facts;
  final ValueChanged<bool>? onOpenChanged;

  /// In a sheet of its own: always full height, with nothing to push down.
  final bool startOpen;

  @override
  ConsumerState<PatientNoteTab> createState() => _PatientNoteTabState();
}

class _PatientNoteTabState extends ConsumerState<PatientNoteTab>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pull = AnimationController(
    vsync: this,
    value: widget.startOpen ? 1 : 0,
  );
  late bool _open = widget.startOpen;

  final _focus = FocusNode();
  final _scroll = ScrollController();

  /// Null until the stored note has loaded, so it is never overwritten.
  NoteController? _ctrl;

  /// Text and styles as stored, to skip saving an unchanged note.
  String _saved = '';

  /// The dental history record, or the style record for other specialities.
  DentalRecord? _record;
  DentalRecord? _seen;
  String _seenText = '';
  DateTime? _updated;

  late ProviderContainer _container;
  ScaffoldMessengerState? _messenger;

  String get _kind => widget.dental ? RecKind.omHistory : RecKind.noteStyle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Kept so the note can still be saved while the screen is going away.
    _container = ProviderScope.containerOf(context, listen: false);
    _messenger = ScaffoldMessenger.maybeOf(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _save();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _save();
    _ctrl?.dispose();
    _focus.dispose();
    _scroll.dispose();
    _pull.dispose();
    super.dispose();
  }

  String _snapshot() => '${_ctrl!.text.trimRight()}\n${_ctrl!.runs()}';

  /// Takes the stored note when it first loads, and again when it changes
  /// elsewhere, unless there is unsaved typing here.
  void _adopt(DentalRecord? record) {
    final old = _ctrl;
    final newRecord = old == null || !identical(record, _seen);
    // The note and its record reload one after the other, so only the one
    // that changed counts; the other may still be the version before.
    final newNote =
        !widget.dental && (old == null || widget.patient.notes != _seenText);
    if (!newRecord && !newNote) return;
    _seen = record;
    _seenText = widget.patient.notes;
    if (newRecord) _record = record;
    _updated = widget.dental ? record?.recordedAt : widget.patient.updatedAt;
    if (old != null && _snapshot() != _saved) return;
    final text = widget.dental
        ? omNoteText(record)
        : newNote
        ? widget.patient.notes
        : old!.text;
    // Our own save coming back.
    if (!newRecord && text.trimRight() == old.text.trimRight()) return;
    // Styles belong to the exact text they were made on.
    final styled =
        widget.dental || '${record?.data['text'] ?? ''}' == text.trimRight();
    final next = NoteController(
      text: text,
      runs: styled ? record?.data[widget.dental ? 'notesRuns' : 'runs'] : null,
    );
    if (old != null) {
      if (old.text == next.text && '${old.runs()}' == '${next.runs()}') {
        next.dispose();
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
    _ctrl = next;
    _saved = _snapshot();
  }

  Future<void> _save() async {
    final ctrl = _ctrl;
    if (ctrl == null || !widget.canEdit) return;
    final snapshot = _snapshot();
    if (snapshot == _saved) return;
    final before = _saved;
    _saved = snapshot;
    final text = ctrl.text.trimRight();
    final runs = ctrl.runs(text.length);
    final patientId = widget.patient.id;
    final dental = widget.dental;
    final kind = _kind;
    final existing = _record;
    final container = _container;
    final messenger = _messenger;

    DentalRecord? record;
    if (dental) {
      record = omNoteRecord(patientId, existing, text, runs);
    } else if (runs.isNotEmpty || existing != null) {
      final data = <String, dynamic>{'text': text, 'runs': runs};
      record = existing == null
          ? DentalRecord.create(patientId, kind, data)
          : existing.copyWith(data: data, recordedAt: DateTime.now());
    }
    _record = record ?? existing;
    _updated = DateTime.now();

    // A turn later: providers can't be changed while widgets are being
    // torn down.
    await Future<void>(() async {
      try {
        if (!dental) {
          await container
              .read(patientRepositoryProvider)
              .updateDoctorsNote(patientId, text);
        }
        if (record != null) {
          await container
              .read(dentalRecordsRepoProvider)
              .save(container.read(dentalDoctorIdProvider), record);
          container.invalidate(
            patientRecordsProvider((patientId: patientId, kind: kind)),
          );
          container.invalidate(clinicRecordsProvider(kind));
        }
      } catch (_) {
        _saved = before;
        messenger?.showIsland(
          const SnackBar(content: Text("Couldn't save the note. Try again.")),
        );
      }
    });
  }

  void _setOpen(bool open, {bool focus = false}) {
    if (widget.startOpen) return;
    _pull.animateTo(
      open ? 1 : 0,
      duration: CruMotion.of(context),
      curve: CruMotion.curve,
    );
    if (open != _open) {
      setState(() => _open = open);
      widget.onOpenChanged?.call(open);
    }
    if (open) {
      if (focus && widget.canEdit) _focus.requestFocus();
    } else {
      _focus.unfocus();
      if (_scroll.hasClients) _scroll.jumpTo(0);
      _save();
    }
  }

  void _drag(DragUpdateDetails d, double travel) {
    if (travel > 0) _pull.value -= d.primaryDelta! / travel;
  }

  void _dragEnd(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    _setOpen(v.abs() > 300 ? v < 0 : _pull.value > 0.5);
  }

  /// Open, a pull down anywhere on the note closes it once the text is
  /// scrolled to the top: the scroll's overscroll moves the sheet instead.
  bool _onScroll(ScrollNotification n, double travel) {
    if (!_open || widget.startOpen || travel <= 0) return false;
    if (n is OverscrollNotification &&
        n.dragDetails != null &&
        n.overscroll < 0) {
      _pull.value += n.overscroll / travel;
    } else if (n is ScrollEndNotification && _pull.value < 1) {
      final v = n.dragDetails?.primaryVelocity ?? 0;
      _setOpen(v > 300 ? false : _pull.value > 0.5);
    }
    return false;
  }

  void _insert(String Function(String before) build) {
    final ctrl = _ctrl;
    if (ctrl == null) return;
    _setOpen(true);
    final text = ctrl.text;
    final sel = ctrl.selection;
    final start = sel.isValid ? sel.start : text.length;
    final end = sel.isValid ? sel.end : text.length;
    final before = text.substring(0, start);
    final lead = before.isEmpty || before.endsWith('\n\n')
        ? ''
        : (before.endsWith('\n') ? '\n' : '\n\n');
    final block = build(text);
    // The cursor lands under the first heading inserted.
    final cursor = before.length + lead.length + block.indexOf('\n') + 1;
    ctrl.value = TextEditingValue(
      text: '$before$lead$block${text.substring(end)}',
      selection: TextSelection.collapsed(offset: cursor),
    );
    _focus.requestFocus();
  }

  void _insertHeading(String heading) => _insert((_) => '$heading:\n');

  /// Every heading the note doesn't have yet (all of them when it has all).
  void _insertAll(List<String> headings) => _insert((text) {
    final lower = text.toLowerCase();
    final missing = [
      for (final h in headings)
        if (!lower.contains('${h.toLowerCase()}:')) '$h:\n',
    ];
    return (missing.isEmpty ? [for (final h in headings) '$h:\n'] : missing)
        .join('\n');
  });

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _ctrl?.text ?? ''));
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(
      context,
    )?.showIsland(const SnackBar(content: Text('Note copied')));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final records = ref.watch(
      patientRecordsProvider((patientId: widget.patient.id, kind: _kind)),
    );
    if (records.hasValue) {
      final list = records.value!;
      _adopt(list.isEmpty ? null : list.first);
    }
    final headings = ref.watch(noteHeadingsProvider);
    final ctrl = _ctrl;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;

    return PopScope(
      canPop: widget.startOpen || !_open,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _open) _setOpen(false);
      },
      child: LayoutBuilder(
        builder: (context, box) {
          final full = box.maxHeight;
          final closed = widget.closedHeight.clamp(0.0, full);
          final travel = full - closed;

          final header = GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setOpen(!_open),
            onVerticalDragUpdate: widget.startOpen
                ? null
                : (d) => _drag(d, travel),
            onVerticalDragEnd: widget.startOpen ? null : _dragEnd,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s20,
                CruSpace.s8,
                CruSpace.s16,
                CruSpace.s8,
              ),
              child: Column(
                children: [
                  Container(
                    width: CruSpace.s32 + CruSpace.s4,
                    height: CruSpace.s4,
                    decoration: ShapeDecoration(
                      color: c.label3.withValues(alpha: 0.4),
                      shape: const StadiumBorder(),
                    ),
                  ),
                  const SizedBox(height: CruSpace.s12),
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Semantics(
                              header: true,
                              child: Text(
                                'Patient note',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: CruType.title2.tint(c.label),
                              ),
                            ),
                            if (_updated != null)
                              Text(
                                'Updated '
                                '${PatientFormat.weekdayDate(_updated!)}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: CruType.subhead.tabular.tint(c.label2),
                              ),
                          ],
                        ),
                      ),
                      if (ctrl != null)
                        // Only once there is something to copy.
                        ListenableBuilder(
                          listenable: ctrl,
                          builder: (context, _) => ctrl.text.trim().isEmpty
                              ? const SizedBox.shrink()
                              : PhysioRoundButton(
                                  icon: noteCopyIcon,
                                  label: 'Copy note',
                                  size: CruSize.control,
                                  floating: true,
                                  onTap: _copy,
                                ),
                        ),
                      if (widget.canEdit && ctrl != null) ...[
                        const SizedBox(width: CruSpace.s8),
                        NoteMenu(
                          label: 'Headings',
                          floating: true,
                          icon: CruIcons.queue,
                          items: () => [
                            (
                              label: 'All',
                              on: false,
                              onTap: () => _insertAll(headings),
                            ),
                            for (final h in headings)
                              (
                                label: h,
                                on: false,
                                onTap: () => _insertHeading(h),
                              ),
                          ],
                        ),
                        const SizedBox(width: CruSpace.s8),
                        NoteMenu(
                          label: 'Format',
                          floating: true,
                          text: 'Aa',
                          items: () => [
                            for (final (label, flag) in const [
                              ('Bold', NoteController.bold),
                              ('Italic', NoteController.italic),
                              ('Underline', NoteController.underline),
                            ])
                              (
                                label: label,
                                on: ctrl.has(flag),
                                onTap: () {
                                  _setOpen(true, focus: true);
                                  ctrl.toggle(flag);
                                },
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          );

          final content = SingleChildScrollView(
            controller: _scroll,
            // Always takes the drag, so a short note can still be pulled
            // down to close.
            physics: _open
                ? const AlwaysScrollableScrollPhysics(
                    parent: ClampingScrollPhysics(),
                  )
                : const NeverScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s20,
              0,
              CruSpace.s20,
              CruSpace.s24,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final f in widget.facts) _Fact(f),
                const SizedBox(height: CruSpace.s16),
                if (ctrl != null)
                  TextField(
                    controller: ctrl,
                    focusNode: _focus,
                    readOnly: !widget.canEdit,
                    maxLines: null,
                    minLines: _open ? 8 : 1,
                    textCapitalization: TextCapitalization.sentences,
                    style: CruType.body.tint(c.label),
                    cursorColor: c.accent,
                    decoration: InputDecoration.collapsed(
                      hintText: widget.canEdit
                          ? 'Write a note…'
                          : 'Nothing written yet',
                      hintStyle: CruType.body.tint(c.label3),
                    ),
                  ),
              ],
            ),
          );

          final sheet = Semantics(
            container: true,
            label: 'Patient note',
            child: Material(
              color: c.surface,
              clipBehavior: Clip.antiAlias,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(CruRadius.card),
              ),
              child: Ink(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, 0.42],
                    colors: [PhysioTone.people.wash(c), c.surface],
                  ),
                ),
                padding: EdgeInsets.zero,
                child: Padding(
                  padding: EdgeInsets.only(bottom: _open ? keyboard : 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      header,
                      Expanded(
                        // Closed, the whole tab is a handle: tap to write,
                        // swipe up to read.
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: _open
                              ? () => _focus.requestFocus()
                              : () => _setOpen(true, focus: true),
                          onVerticalDragUpdate: _open
                              ? null
                              : (d) => _drag(d, travel),
                          onVerticalDragEnd: _open ? null : _dragEnd,
                          child: AbsorbPointer(
                            // Fact rows stay tappable when open.
                            absorbing: !_open,
                            child: NotificationListener<ScrollNotification>(
                              onNotification: (n) => _onScroll(n, travel),
                              child: content,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );

          return AnimatedBuilder(
            animation: _pull,
            builder: (context, child) => Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: double.infinity,
                height: lerpDouble(closed, full, _pull.value),
                child: child,
              ),
            ),
            child: sheet,
          );
        },
      ),
    );
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.fact);

  final NoteFact fact;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final tap = fact.onTap;
    Widget body(bool hovered) => Padding(
      padding: const EdgeInsets.symmetric(vertical: CruSpace.s8),
      child: Row(
        children: [
          PhysioTile(icon: fact.icon, tone: fact.tone),
          const SizedBox(width: CruSpace.s12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(fact.label, style: CruType.subhead.tint(c.label2)),
                Text(
                  fact.value,
                  style: CruType.body.w600.tabular.tint(
                    hovered ? c.accentText : c.label,
                  ),
                ),
              ],
            ),
          ),
          if (tap != null) ...[
            const SizedBox(width: CruSpace.s8),
            CruIcon(CruIcons.chevronRight, size: 16, color: c.label3),
          ],
        ],
      ),
    );
    if (tap == null) return body(false);
    return CruPressable(
      onTap: tap,
      scaleOnPress: false,
      semanticLabel: '${fact.label}: ${fact.value}',
      builder: (context, hovered) => body(hovered),
    );
  }
}

/// A round button with a drop-down list.
class NoteMenu extends StatelessWidget {
  const NoteMenu({
    super.key,
    required this.label,
    required this.items,
    this.icon,
    this.text,
    this.floating = false,
  });

  /// White, for a tinted background.
  final bool floating;

  /// Spoken name; the button shows [icon] or [text].
  final String label;
  final CruIconData? icon;
  final String? text;

  /// Read when the menu opens, so ticks match the selection then.
  final List<({String label, bool on, VoidCallback onTap})> Function() items;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final fill = floating ? c.surface : c.inset;
    final ink = floating ? c.label : c.label2;
    return CruPressable(
      onTap: () async {
        final box = context.findRenderObject()! as RenderBox;
        final at = box.localToGlobal(Offset(0, box.size.height));
        final list = items();
        final chosen = await showMenu<int>(
          context: context,
          requestFocus: false,
          color: c.surface,
          elevation: 12,
          shadowColor: CruBrand.ink900.withValues(alpha: 0.28),
          shape: cruShape(
            CruRadius.card - CruSpace.s6,
            side: BorderSide(color: c.hairline),
          ),
          position: RelativeRect.fromLTRB(at.dx, at.dy, at.dx, 0),
          items: [
            for (var i = 0; i < list.length; i++)
              PopupMenuItem(
                value: i,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        list[i].label,
                        style: CruType.body.tint(c.label),
                      ),
                    ),
                    if (list[i].on)
                      CruIcon(CruIcons.check, size: 16, color: c.accent),
                  ],
                ),
              ),
          ],
        );
        if (chosen != null) list[chosen].onTap();
      },
      scaleOnPress: false,
      semanticLabel: label,
      builder: (context, hovered) => Container(
        width: CruSize.control,
        height: CruSize.control,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: hovered ? cruHoverShade(fill, c) : fill,
        ),
        child: icon != null
            ? CruIcon(icon!, size: 18, color: ink)
            : Text(text!, style: CruType.input.w600.tint(ink)),
      ),
    );
  }
}
