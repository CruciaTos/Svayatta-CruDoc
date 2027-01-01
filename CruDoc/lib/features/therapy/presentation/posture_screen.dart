import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'package:doctor_management_app/core/clinic/clinic_permission.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/dental/presentation/desktop/dental_ui.dart';
import 'package:doctor_management_app/features/dental/records/dental_records_repo.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/therapy/data/posture/posture_detector.dart';
import 'package:doctor_management_app/features/therapy/data/posture/posture_store.dart';
import 'package:doctor_management_app/features/therapy/domain/physio_photos_models.dart';
import 'package:doctor_management_app/features/therapy/domain/posture_models.dart';
import 'package:doctor_management_app/features/therapy/presentation/posture_editor.dart';
import 'package:doctor_management_app/features/therapy/presentation/widgets/physio_form.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// Opens [patient]'s posture check.
Future<void> openPosture(BuildContext context, Patient patient) {
  // Ready by the time the screen has slid in.
  for (final name in const ['front', 'back', 'side']) {
    unawaited(precacheImage(AssetImage(_figure(name)), context));
  }
  return Navigator.of(context, rootNavigator: true).push<void>(
    CruPageRoute(
      builder: (_) => Theme(
        data: Theme.of(context),
        child: PostureScreen(patient: patient),
      ),
    ),
  );
}

String _figure(String name) => 'assets/images/posture/$name.webp';

/// How the patient stands: a photo from the front, the back and each side,
/// and what was measured on them. The photos are the session's own, shared
/// with "Posture & Movement Photos".
class PostureScreen extends ConsumerStatefulWidget {
  const PostureScreen({super.key, required this.patient});

  final Patient patient;

  @override
  ConsumerState<PostureScreen> createState() => _PostureScreenState();
}

class _PostureScreenState extends ConsumerState<PostureScreen> {
  String? _setId;
  bool _busy = false;

  final _detector = createPostureDetector();

  Timer? _warmUp;

  @override
  void initState() {
    super.initState();
    // Once the screen has slid in and is drawn: starting the finder holds
    // Windows up for a moment.
    _warmUp = Timer(
      const Duration(milliseconds: 700),
      () => _detector?.warmUp(),
    );
  }

  @override
  void dispose() {
    _warmUp?.cancel();
    unawaited(
      _detector?.close().catchError(
        (Object e) => debugPrint('posture detector close failed: $e'),
      ),
    );
    super.dispose();
  }

  /// The path of a new photo, from the camera or from the device.
  Future<String?> _pick() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      final r = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
        dialogTitle: 'Choose the photo',
      );
      return r?.files.firstOrNull?.path;
    }
    final source = await showPhysioForm<ImageSource>(
      context,
      const _SourceSheet(),
      tone: PhysioTone.body,
    );
    if (source == null) return null;
    return (await ImagePicker().pickImage(source: source))?.path;
  }

  Future<void> _photo(
    PostureView view,
    PhysioPhotoSet? shown,
    List<PhysioPhotoSet> sets,
  ) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final path = await _pick();
      if (path == null || !mounted) return;
      // Photos belong to the day they were taken: an older session is left
      // as it was, and today's is started when there is none.
      final now = DateTime.now();
      final today = shown != null && DateUtils.isSameDay(shown.date, now)
          ? shown
          : sets.where((s) => DateUtils.isSameDay(s.date, now)).firstOrNull;
      final saved = await savePosturePhoto(
        ref,
        patientId: widget.patient.id,
        into: today?.record,
        nextNumber: nextPhotoSession(sets),
        view: view,
        source: path,
      );
      if (!mounted) return;
      setState(() => _setId = saved.id);
      await _open(PhysioPhotoSet.fromRecord(saved), view, sets);
    } catch (e) {
      debugPrint('posture photo failed: $e');
      if (mounted) recToast(context, "Couldn't save the photo. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open(
    PhysioPhotoSet set,
    PostureView view,
    List<PhysioPhotoSet> sets,
  ) async {
    final path = set.photoFor(view.slot);
    if (path == null) return;
    final result = await Navigator.of(context, rootNavigator: true).push(
      CruPageRoute<PostureResult>(
        builder: (_) => Theme(
          data: Theme.of(context),
          child: PostureEditor(
            path: path,
            view: view,
            detector: _detector,
            saved: postureReadings(
              set.record,
            ).where((r) => r.view == view).firstOrNull,
          ),
        ),
      ),
    );
    if (!mounted || result == null) return;
    switch (result) {
      case PostureSaved(:final reading):
        try {
          await savePostureReading(ref, set.record, reading);
          if (mounted) recToast(context, '${view.label} saved');
        } catch (e) {
          debugPrint('posture reading not saved: $e');
          if (mounted) recToast(context, "Couldn't save it. Try again.");
        }
      case PostureRetake():
        // The button that led here is no longer busy with another photo.
        setState(() => _busy = false);
        await _photo(view, set, sets);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final canEdit = ref.watch(clinicCanProvider(ClinicPermission.clinicalEdit));
    final records = ref.watch(
      patientRecordsProvider((
        patientId: widget.patient.id,
        kind: RecKind.physioPhotoSet,
      )),
    );
    final sets = [
      for (final r in records.value ?? const <DentalRecord>[])
        PhysioPhotoSet.fromRecord(r),
    ]..sort((a, b) => b.date.compareTo(a.date));
    final set = sets.where((s) => s.id == _setId).firstOrNull ?? sets.firstOrNull;
    final readings = {
      if (set != null)
        for (final r in postureReadings(set.record)) r.view: r,
    };
    final notes = postureNotes(readings.values);
    final changes = set == null
        ? const <String>[]
        : postureChanges(
            latestPosture([
              for (final s in sets)
                if (s.date.isBefore(set.date)) s.record,
            ]),
            readings,
          );

    return PhysioPageFrame(
      tone: PhysioTone.body,
      title: 'Posture',
      line: widget.patient.fullName,
      children: [
        if (records.hasError)
          Text(
            "Couldn't load the photos. Try again.",
            style: CruType.body.tint(c.label2),
          )
        // Until the sessions are known, a new photo would start a second one
        // for today.
        else if (!records.hasValue)
          const Center(
            child: Padding(
              padding: EdgeInsets.all(CruSpace.s32),
              child: CircularProgressIndicator(),
            ),
          )
        else ...[
          if (sets.length > 1) ...[
            Wrap(
              spacing: CruSpace.s8,
              runSpacing: CruSpace.s8,
              children: [
                for (final s in sets.take(6))
                  PhysioChip(
                    label: DentalFormat.date(s.date),
                    selected: s.id == set?.id,
                    onTap: () => setState(() => _setId = s.id),
                  ),
              ],
            ),
            const SizedBox(height: CruSpace.s16),
          ],
          LayoutBuilder(
            builder: (context, box) {
              final across = box.maxWidth >= 520 ? 4 : 2;
              final width =
                  (box.maxWidth - CruSpace.s12 * (across - 1)) / across;
              return Wrap(
                spacing: CruSpace.s12,
                runSpacing: CruSpace.s12,
                children: [
                  for (final v in PostureView.values)
                    SizedBox(
                      width: width,
                      child: _ViewTile(
                        view: v,
                        path: set?.photoFor(v.slot),
                        reading: readings[v],
                        onTap: _busy || !canEdit
                            ? null
                            : set?.photoFor(v.slot) != null
                            ? () => _open(set!, v, sets)
                            : () => _photo(v, set, sets),
                      ),
                    ),
                ],
              );
            },
          ),
          const PhysioHeading('What the photos show'),
          CruCard(
            padding: const EdgeInsets.all(CruSpace.s16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (notes.isEmpty)
                  Text(
                    readings.isEmpty
                        ? 'Take a photo, check the points on it, and what '
                              'stands out is listed here.'
                        : 'Nothing stands out.',
                    style: CruType.body.tint(c.label2),
                  )
                else
                  for (final (i, n) in notes.indexed) ...[
                    if (i > 0) const SizedBox(height: CruSpace.s8),
                    Text(n, style: CruType.body.tabular.tint(c.label)),
                  ],
                const SizedBox(height: CruSpace.s12),
                Text(
                  'A photo shows how they stood at that moment. It is a '
                  'guide for your examination, not a diagnosis.',
                  style: CruType.callout.tint(c.label2),
                ),
              ],
            ),
          ),
          if (changes.isNotEmpty) ...[
            const PhysioHeading('Since the photos before'),
            CruCard(
              padding: const EdgeInsets.all(CruSpace.s16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (i, t) in changes.indexed) ...[
                    if (i > 0) const SizedBox(height: CruSpace.s8),
                    Text(t, style: CruType.body.tabular.tint(c.label)),
                  ],
                ],
              ),
            ),
          ],
          const PhysioHeading('For a photo you can measure'),
          Text(
            'Phone upright at hip height, about 3 metres away. Whole body in '
            'the picture, feet flat, arms relaxed. Ask before you take it.',
            style: CruType.body.tint(c.label2),
          ),
        ],
      ],
    );
  }
}

class _ViewTile extends StatelessWidget {
  const _ViewTile({
    required this.view,
    required this.path,
    required this.reading,
    required this.onTap,
  });

  final PostureView view;
  final String? path;
  final PostureReading? reading;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final r = reading;
    final noted = r == null
        ? 0
        : postureMeasures(r).where((m) => m.noted).length;
    final state = path == null
        // The points came with the record; the photo is on another device.
        ? (r == null ? 'Add photo' : 'Photo on another device')
        : r == null
        ? 'Not measured yet'
        : noted == 0
        ? 'Nothing stands out'
        : '$noted to look at';
    return CruPressable(
      onTap: onTap,
      semanticLabel: '${view.label}. $state',
      builder: (context, hovered) => Container(
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(
          color: hovered ? cruHoverShade(c.surface, c) : c.surface,
          shape: cruShape(
            CruRadius.card,
            side: BorderSide(color: c.cardBorder),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 3 / 4,
              child: path == null
                  ? _Guide(view: view)
                  : Image.file(
                      File(path!),
                      fit: BoxFit.cover,
                      cacheWidth: 480,
                      errorBuilder: (_, _, _) => ColoredBox(color: c.inset),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(CruSpace.s12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(view.label, style: CruType.body.w600.tint(c.label)),
                  Text(
                    state,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: CruType.callout.tabular.tint(
                      noted > 0 ? c.amberText : c.label2,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// How to stand for this photo, until there is one.
class _Guide extends StatelessWidget {
  const _Guide({required this.view});

  final PostureView view;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    // One figure serves both sides: it faces right, as the right side does.
    final name = view.side ? 'side' : view.name;
    return ColoredBox(
      color: c.inset,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Transform.flip(
            flipX: view == PostureView.leftSide,
            child: Image.asset(
              _figure(name),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              opacity: const AlwaysStoppedAnimation(0.9),
            ),
          ),
          PositionedDirectional(
            end: CruSpace.s8,
            bottom: CruSpace.s8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface,
                shape: BoxShape.circle,
              ),
              child: Padding(
                padding: const EdgeInsets.all(CruSpace.s8),
                child: CruIcon(
                  const CruIconData.glyph(PhosphorIconsRegular.camera),
                  size: 20,
                  color: c.label2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SourceSheet extends StatelessWidget {
  const _SourceSheet();

  @override
  Widget build(BuildContext context) => PhysioFormSheet(
    title: 'Add photo',
    children: [
      CruButton(
        label: 'Take a photo',
        large: true,
        expand: true,
        onPressed: () => Navigator.of(context).pop(ImageSource.camera),
      ),
      const SizedBox(height: CruSpace.s12),
      CruButton(
        label: 'Choose from the phone',
        kind: CruButtonKind.secondary,
        large: true,
        expand: true,
        onPressed: () => Navigator.of(context).pop(ImageSource.gallery),
      ),
    ],
  );
}
