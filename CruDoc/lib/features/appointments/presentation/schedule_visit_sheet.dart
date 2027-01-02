import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart' hide Dialog, showDialog;
import 'package:doctor_management_app/core/ui/adaptive_alerts.dart';
import 'package:doctor_management_app/core/ui/adaptive_pickers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import 'package:doctor_management_app/core/layout/device_layout.dart';
import 'package:doctor_management_app/core/clinic/clinic_doctors_provider.dart';
import 'package:doctor_management_app/core/clinic/clinic_models.dart';
import 'package:doctor_management_app/core/clinic/clinic_session.dart';
import 'package:doctor_management_app/core/errors/visit_exceptions.dart';
import 'package:doctor_management_app/core/ui/cru_route.dart';
import 'package:doctor_management_app/features/advisor/presentation/booking_warning.dart';
import 'package:doctor_management_app/core/services/google_places_service.dart';
import 'package:doctor_management_app/core/utils/maps_link.dart';
import 'package:doctor_management_app/core/widgets/map_location_picker.dart';
import 'package:doctor_management_app/core/widgets/places_autocomplete_field.dart';
import 'package:doctor_management_app/features/appointments/data/model/visits_model.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:doctor_management_app/features/appointments/data/providers/visit_providers.dart';
import 'package:doctor_management_app/features/appointments/data/repo/visits_repo.dart';
import 'package:doctor_management_app/features/messaging/data/services/whatsapp_template_service.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/features/patients/data/providers/patient_providers.dart';
import 'package:doctor_management_app/features/mobile/check_in_now.dart';
import 'package:doctor_management_app/features/appointments/presentation/desktop_schedule_visit_dialog.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';
import 'package:doctor_management_app/core/utils/plan_modules.dart';
import 'package:doctor_management_app/features/voice/domain/voice_field_mentions.dart';
import 'package:doctor_management_app/features/voice/presentation/ai_blur_reveal.dart';
import 'package:doctor_management_app/features/voice/presentation/voice_dialog_hook.dart';
export 'package:doctor_management_app/features/appointments/presentation/desktop_schedule_visit_dialog.dart';

/// Opens a bottom sheet (or desktop dialog on desktop viewports) to schedule a visit for [patient].
/// Returns `true` when a visit was saved successfully.
///
/// [initialDate] is the day the caller was looking at; without one the
/// sheet opens on tomorrow, as it always has.
Future<bool> showScheduleVisitSheet(
  BuildContext context, {
  required Patient patient,
  required VisitRepository visitRepository,
  DateTime? initialDate,
}) {
  // Booking is the Appointments module: locked when it's not in the plan.
  if (!PlanModules.instance.require(context, 'appointments', 'Appointments')) {
    return Future.value(false);
  }
  if (usesDesktopLayout(context)) {
    return showDesktopScheduleVisitDialog(
      context,
      patient: patient,
      visitRepository: visitRepository,
      initialDate: initialDate,
    );
  }
  return showCruSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: context.cru.surface,
    shape: const RoundedSuperellipseBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(CruRadius.card)),
    ),
    builder: (_) => ScheduleVisitSheet(
      patient: patient,
      visitRepository: visitRepository,
      initialDate: initialDate,
    ),
  ).then((value) => value ?? false);
}

/// A home the patient is known by: text (an address or a Maps link) and the
/// pin, when known.
typedef _SavedHome = ({String text, double? lat, double? lng});

class ScheduleVisitSheet extends ConsumerStatefulWidget {
  const ScheduleVisitSheet({
    super.key,
    required this.patient,
    required this.visitRepository,
    this.initialDate,
  });

  final Patient patient;
  final VisitRepository visitRepository;

  /// The day to open on. A day already past is ignored: nothing can be
  /// booked into it.
  final DateTime? initialDate;

  @override
  ConsumerState<ScheduleVisitSheet> createState() => _ScheduleVisitSheetState();
}

class _ScheduleVisitSheetState extends ConsumerState<ScheduleVisitSheet>
    with VoiceDialogHook<ScheduleVisitSheet>, SingleTickerProviderStateMixin {
  /// The one "home address or Maps link" box.
  final _addressController = TextEditingController();

  late DateTime _selectedDate;
  TimeOfDay _selectedTime = const TimeOfDay(hour: 10, minute: 0);
  String _selectedDuration = '30 min';
  VisitType _selectedType = VisitType.clinic;
  String? _attendingDoctorUid;
  bool _isSaving = false;
  String? _errorText;

  /// The most of the screen the sheet may fill (less, with the keyboard up).
  /// It is only as tall as what it holds.
  static const _heightFactor = 0.785;

  /// The map grows out of the pin button into the form's room (0 → 1).
  late final AnimationController _mapAnim = AnimationController(
    vsync: this,
    duration: CruMotion.standard,
  );
  final _pinKey = GlobalKey();
  final _mapAreaKey = GlobalKey();

  // Coordinates resolved from Places Autocomplete, the map, or a Maps link —
  // if non-null, the repository can skip its separate geocoding call.
  double? _resolvedLat;
  double? _resolvedLng;

  /// The map is open over the form, above the address box.
  bool _mapOpen = false;

  /// A place chosen from the suggestions: the open map flies to it.
  MapPoint? _mapTarget;

  /// The chosen place's name, shown on the map while it rests there.
  String? _mapTargetLabel;

  // Live voice: a mentioned field waits in fog (pending), then its value
  // comes in out of a blur (reveal), as on the PC form.
  int _revealDate = 0;
  int _revealTime = 0;
  int _revealAddress = 0;
  bool _pendingDate = false;
  bool _pendingTime = false;
  bool _pendingAddress = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    final today = DateUtils.dateOnly(now);
    final asked = widget.initialDate;
    _selectedDate = asked != null && !DateUtils.dateOnly(asked).isBefore(today)
        ? DateUtils.dateOnly(asked)
        : now.add(const Duration(days: 1));
    // Opening on today with the morning already gone would offer a time
    // that has passed; start at the next half hour instead.
    if (DateUtils.isSameDay(_selectedDate, today)) {
      final nextSlot = now.add(Duration(minutes: 30 - now.minute % 30));
      if (nextSlot.hour > _selectedTime.hour ||
          (nextSlot.hour == _selectedTime.hour &&
              nextSlot.minute > _selectedTime.minute)) {
        _selectedTime = TimeOfDay(hour: nextSlot.hour, minute: nextSlot.minute);
      }
    }
  }

  @override
  void dispose() {
    _mapAnim.dispose();
    _addressController.dispose();
    super.dispose();
  }

  static const _durations = [
    '15 min',
    '30 min',
    '45 min',
    '60 min',
    '90 min',
    '120 min',
  ];

  int get _durationMinutes =>
      int.tryParse(_selectedDuration.split(' ').first) ?? 30;

  Future<void> _pickDate() async {
    final firstDate = DateTime.now();
    final picked = await pickDate(
      context,
      initialDate: _selectedDate.isBefore(firstDate)
          ? firstDate
          : _selectedDate,
      firstDate: firstDate,
      lastDate: firstDate.add(const Duration(days: 365 * 2)),
    );
    if (picked != null) setState(() => _selectedDate = picked);
  }

  Future<void> _pickTime() async {
    final picked = await pickTime(
      context,
      initialTime: _selectedTime,
    );
    if (picked != null) setState(() => _selectedTime = picked);
  }

  @override
  void onVoiceFill(VoiceFill f) {
    final raw = (f.rawText ?? '').toLowerCase();
    setState(() {
      if (f.date == null && VoiceFieldMentions.date(raw)) _pendingDate = true;
      if (f.time == null && VoiceFieldMentions.time(raw)) _pendingTime = true;
      if (f.address == null &&
          VoiceFieldMentions.address(raw) &&
          _addressController.text.isEmpty) {
        _pendingAddress = true;
      }

      if (f.date != null && _selectedDate != f.date) {
        _selectedDate = f.date!;
        _pendingDate = false;
        _revealDate++;
      }
      if (f.time != null && _selectedTime != f.time) {
        _selectedTime = f.time!;
        _pendingTime = false;
        _revealTime++;
      }
      final address = f.address;
      if (address != null &&
          address.isNotEmpty &&
          _addressController.text != address) {
        _addressController.text = address;
        // A spoken address names no point yet; the repository looks it up.
        final point = pointFromMapsLink(address);
        _resolvedLat = point?.latitude;
        _resolvedLng = point?.longitude;
        _pendingAddress = false;
        _revealAddress++;
      }

      // Toggles and the duration list change directly, with no blur.
      final minutes = f.durationMinutes;
      if (minutes != null) {
        final nearest = _durations
            .map((d) => int.parse(d.split(' ').first))
            .reduce(
              (a, b) => (a - minutes).abs() <= (b - minutes).abs() ? a : b,
            );
        _selectedDuration = '$nearest min';
      }
      if (f.homeVisit != null && PlanModules.instance.isOn('home_visits')) {
        _selectedType = f.homeVisit! ? VisitType.home : VisitType.clinic;
      }

      if (f.isFinal) {
        _pendingDate = false;
        _pendingTime = false;
        _pendingAddress = false;
      }
    });
  }

  @override
  void onVoiceConfirm() => _submit();

  @override
  List<String> voiceMissing() => [
    if (_selectedType == VisitType.home &&
        _addressController.text.trim().isEmpty)
      'address',
  ];

  @override
  String get voiceKind => 'appointment';

  Future<void> _submit({bool acknowledgeOverlap = false}) async {
    if (_isSaving) return;

    setState(() {
      _isSaving = true;
      _errorText = null;
    });

    final scheduledStart = DateTime(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
      _selectedTime.hour,
      _selectedTime.minute,
    );
    final now = DateTime.now();
    final home = _selectedType == VisitType.home;
    final typed = _addressController.text.trim();
    final isLink = home && looksLikeMapsLink(typed);
    var lat = _resolvedLat;
    var lng = _resolvedLng;
    var address = home && !isLink ? typed : '';
    String? mapsLink;
    if (isLink) {
      // The link is what the doctor gave us; keep it as it is.
      mapsLink = normalizedMapsLink(typed);
      if (lat != null && lng != null) {
        // Best effort: a readable address for the cards.
        try {
          address =
              await GooglePlacesService.instance
                  .reverseGeocode(lat, lng)
                  .timeout(const Duration(seconds: 4), onTimeout: () => null) ??
              '';
        } catch (_) {}
      }
    } else if (home && lat != null && lng != null) {
      mapsLink = mapsLinkForPoint(lat, lng);
    }
    if (!home) {
      lat = null;
      lng = null;
    }
    final visit = Visit(
      id: '',
      patientId: widget.patient.id,
      scheduledStart: scheduledStart,
      durationMinutes: _durationMinutes,
      address: address,
      latitude: lat,
      longitude: lng,
      mapsLink: mapsLink,
      visitType: _selectedType,
      status: VisitStatus.scheduled,
      attendingDoctorUid: _attendingDoctorUid ?? '',
      createdAt: now,
      updatedAt: now,
    );

    try {
      await widget.visitRepository.createVisit(
        visit,
        acknowledgeOverlap: acknowledgeOverlap,
      );
      if (home && typed.isNotEmpty && widget.patient.address.trim().isEmpty) {
        // A patient with no home on file gets this one, for next time. Best
        // effort: the visit is already saved, so a failure here is ignored.
        unawaited(_rememberHome(isLink ? normalizedMapsLink(typed) : typed));
      }
      if (!mounted) return;
      Navigator.pop(context, true);
    } on VisitOverlapWarning catch (e) {
      if (!mounted) return;
      setState(() => _isSaving = false);

      final proceed = await showCruConfirm(
        context,
        title: 'Overlapping visit',
        message:
            'This overlaps ${e.conflicts.length} existing visit(s) at this time. Save anyway?',
        confirmLabel: 'Save anyway',
      );

      if (proceed) {
        await _submit(acknowledgeOverlap: true);
      }
    } on VisitException catch (e) {
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorText = e.message;
      });
    } catch (e) {
      debugPrint('schedule visit failed: $e');
      if (!mounted) return;
      setState(() {
        _isSaving = false;
        _errorText = "Couldn't schedule the visit. Try again.";
      });
    }
  }

  /// A returning patient who walked in needs no day or time. Not offered
  /// from a later day: that is a booking.
  bool get _canBeHereNow {
    final asked = widget.initialDate;
    return _selectedType == VisitType.clinic &&
        PlanModules.instance.isOn('queue') &&
        (asked == null || DateUtils.isSameDay(asked, DateTime.now()));
  }

  void _hereNow() {
    final root = Navigator.of(context, rootNavigator: true).context;
    // Nothing was booked; the check-in says its own piece.
    Navigator.pop(context, false);
    unawaited(
      checkInNow(root, widget.patient, doctorUid: _attendingDoctorUid),
    );
  }

  Widget _buildVisitTypeToggle(CruColors c) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: ShapeDecoration(
        color: c.inset,
        shape: cruShape(CruRadius.segmentOuter),
      ),
      child: Row(
        children: VisitType.values.map((type) {
          final selected = type == _selectedType;
          return Expanded(
            child: Semantics(
              button: true,
              selected: selected,
              child: GestureDetector(
                onTap: _isSaving
                    ? null
                    : () => setState(() {
                        _selectedType = type;
                        if (type != VisitType.home) _setMapOpen(false);
                      }),
                child: AnimatedContainer(
                  duration: CruMotion.of(context, CruMotion.fast),
                  curve: CruMotion.curve,
                  height: CruSize.segmentItem + CruSpace.s8,
                  decoration: ShapeDecoration(
                    color: selected
                        ? c.segmentSelected
                        : c.segmentSelected.withValues(alpha: 0),
                    shape: cruShape(CruRadius.segmentInner),
                    shadows: selected ? c.segmentShadow : const [],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    type == VisitType.clinic ? 'Clinic' : 'Home visit',
                    style: CruType.subhead.w600.tint(
                      selected ? c.label : c.label2,
                    ),
                  ),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  /// Opens or closes the map, animated (call inside setState).
  void _setMapOpen(bool open) {
    if (_mapOpen == open) return;
    _mapOpen = open;
    _mapAnim.duration = CruMotion.of(context);
    open ? _mapAnim.forward() : _mapAnim.reverse();
  }

  /// A place is known: remember it for the save.
  void _setHome(double latitude, double longitude) {
    setState(() {
      _resolvedLat = latitude;
      _resolvedLng = longitude;
    });
  }

  /// The doctor typed or pasted: whatever place was known no longer holds,
  /// unless what they pasted is a Maps link that names one.
  void _onAddressTyped(String text) {
    final point = pointFromMapsLink(text);
    setState(() {
      _resolvedLat = point?.latitude;
      _resolvedLng = point?.longitude;
      // A typed place is not known yet; a link that names one is.
      _mapTarget = point;
      _mapTargetLabel = null;
    });
  }

  void _onPlaceChosen(PlaceSelection selection) {
    _setHome(selection.latitude, selection.longitude);
    // The map opens (or stays open) and flies to the place, its name on it.
    setState(() {
      if (supportsMapPicker) _setMapOpen(true);
      _mapTargetLabel = selection.address;
      _mapTarget = (
        latitude: selection.latitude,
        longitude: selection.longitude,
      );
    });
  }

  /// Saves [text] (an address or a Maps link) on the patient, with the pin
  /// when it is known. Never throws.
  Future<void> _rememberHome(String text) async {
    try {
      final point = pointFromMapsLink(text);
      final lat = _resolvedLat ?? point?.latitude;
      final lng = _resolvedLng ?? point?.longitude;
      await ref.read(patientRepositoryProvider).updatePatient(
        widget.patient.id,
        {
          'address': text,
          'addressLat': lat != null && lng != null ? lat : null,
          'addressLng': lat != null && lng != null ? lng : null,
        },
      );
    } catch (e) {
      debugPrint('remember home address failed: $e');
    }
  }

  /// The patient's saved home: the address on their profile, else the one
  /// from their latest home visit. A returning patient's home is filled in
  /// with one tap instead of found again.
  _SavedHome? _savedHome(List<Visit> visits) {
    final p = widget.patient;
    final own = p.address.trim();
    if (own.isNotEmpty) {
      return (text: own, lat: p.addressLat, lng: p.addressLng);
    }
    final v = _lastHome(visits);
    if (v == null) return null;
    final text = v.address.trim().isNotEmpty
        ? v.address.trim()
        : (v.mapsLink ?? '').trim();
    return (text: text, lat: v.latitude, lng: v.longitude);
  }

  /// The address of this patient's latest home visit, if any.
  Visit? _lastHome(List<Visit> visits) {
    Visit? best;
    for (final v in visits) {
      final has =
          v.address.trim().isNotEmpty ||
          (v.mapsLink?.trim().isNotEmpty ?? false) ||
          (v.latitude != null && v.longitude != null);
      if (!has) continue;
      if (best == null || v.scheduledStart.isAfter(best.scheduledStart)) {
        best = v;
      }
    }
    return best;
  }

  void _useSaved(_SavedHome home) {
    final text = home.text;
    _addressController.text = text;
    final lat = home.lat ?? pointFromMapsLink(text)?.latitude;
    final lng = home.lng ?? pointFromMapsLink(text)?.longitude;
    if (lat != null && lng != null) {
      _onPlaceChosen(
        PlaceSelection(address: text, latitude: lat, longitude: lng),
      );
    } else {
      setState(() {});
    }
  }

  void _onMapUse(MapPick pick) {
    _addressController.text = pick.address;
    _setHome(pick.latitude, pick.longitude);
    // Closed on a pick; the keyboard stays wherever it was.
    setState(() => _setMapOpen(false));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final dateLabel = DateFormat('d MMM yyyy').format(_selectedDate);
    final timeLabel = _selectedTime.format(context);
    final whatsApp = WhatsAppTemplateService.isValidWhatsAppPhone(
      widget.patient.phone,
    );

    final savedHome = _savedHome(
      ref.watch(visitsForPatientProvider(widget.patient.id)).value ?? const [],
    );
    final doctorsAsync = ref.watch(clinicDoctorsProvider);
    final doctors = doctorsAsync.value ?? const [];
    if (doctors.length > 1 && _attendingDoctorUid == null) {
      final currentAuthUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final isDoctor = ClinicSession.instance.access?.kind == MemberKind.doctor;
      _attendingDoctorUid =
          (isDoctor && doctors.any((d) => d.uid == currentAuthUid))
          ? currentAuthUid
          : doctors.first.uid;
    }

    final home =
        _selectedType == VisitType.home &&
        PlanModules.instance.isOn('home_visits');
    final isLink = looksLikeMapsLink(_addressController.text);
    // One column: header, the form (the map opens over it), the address box,
    // then the buttons. Each takes its own room, so nothing sits on top of
    // another and the buttons never cover a field.
    return _SheetFrame(
      heightFactor: _heightFactor,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              CruSpace.s24,
              CruSpace.s12,
              CruSpace.s24,
              0,
            ),
            // With the map open over a keyboard, the title gives its room
            // to the map.
            child: Builder(
              builder: (context) => _header(
                c,
                whatsApp,
                compact:
                    _mapOpen && MediaQuery.viewInsetsOf(context).bottom > 0,
              ),
            ),
          ),
          // As tall as the form, never more than the room left: the
          // address box follows right under it. The map opens over it.
          Flexible(
            child: Stack(
              key: _mapAreaKey,
              clipBehavior: Clip.none,
              children: [
                _form(c, doctors, dateLabel, timeLabel),
                if (home)
                  Positioned.fill(
                    child: _GrowFromPin(
                      animation: _mapAnim,
                      pinKey: _pinKey,
                      areaKey: _mapAreaKey,
                      padding: const EdgeInsets.fromLTRB(
                        CruSpace.s12,
                        CruSpace.s4,
                        CruSpace.s12,
                        CruSpace.s8,
                      ),
                      child: MapPickerPanel(
                        start: _resolvedLat == null || _resolvedLng == null
                            ? null
                            : (
                                latitude: _resolvedLat!,
                                longitude: _resolvedLng!,
                              ),
                        fallback: ref.read(clinicLocationProvider).value,
                        target: _mapTarget,
                        targetLabel: _mapTargetLabel,
                        onUse: _onMapUse,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (home)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                CruSpace.s24,
                CruSpace.s8,
                CruSpace.s24,
                0,
              ),
              child: CruFieldFrame(
                label: 'Location',
                optional: true,
                // A returning patient: their last home address, one tap.
                trailing:
                    savedHome == null ||
                        _addressController.text.trim().isNotEmpty
                    ? null
                    : CruLink(
                        label: 'Use saved address',
                        onPressed: _isSaving
                            ? null
                            : () => _useSaved(savedHome),
                      ),
                help: isLink
                    ? 'Maps link — directions will open from it'
                    : null,
                child: AiBlurReveal(
                  revealKey: _revealAddress,
                  isPending: _pendingAddress,
                  child: PlacesAutocompleteField(
                    controller: _addressController,
                    enabled: !_isSaving,
                    hint: 'Home address or Maps link',
                    onTextChanged: _onAddressTyped,
                    onPlaceSelected: _onPlaceChosen,
                    pinActive: _mapOpen,
                    pinKey: _pinKey,
                    onPinTap: supportsMapPicker
                        ? () => setState(() => _setMapOpen(!_mapOpen))
                        : null,
                  ),
                ),
              ),
            ),
          if (_errorText != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: CruSpace.s24),
              child: CruFieldError(_errorText!),
            ),
          _FooterPadding(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CruButton(
                  label: 'Cancel',
                  kind: CruButtonKind.secondary,
                  large: true,
                  onPressed: _isSaving ? null : () => Navigator.pop(context),
                ),
                const SizedBox(width: CruSpace.s8),
                CruButton(
                  label: _isSaving ? 'Scheduling…' : 'Schedule',
                  large: true,
                  onPressed: _isSaving ? null : _submit,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _header(CruColors c, bool whatsApp, {required bool compact}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Container(
            width: 44,
            height: 5,
            margin: EdgeInsets.only(
              bottom: compact ? CruSpace.s8 : CruSpace.s20,
            ),
            decoration: ShapeDecoration(
              color: c.track,
              shape: cruShape(CruRadius.full),
            ),
          ),
        ),
        if (!compact) ...[
          Text('Schedule session', style: CruType.title2.tint(c.label)),
          const SizedBox(height: CruSpace.s2),
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.patient.fullName,
                  style: CruType.subhead.w500.tint(c.label2),
                ),
              ),
              if (whatsApp) ...[
                CruIcon(CruIcons.whatsapp, size: 13, color: c.label3),
                const SizedBox(width: CruSpace.s4),
                Text(
                  'WhatsApp auto-notify',
                  style: CruType.caption.w500.tint(c.label3),
                ),
              ] else
                Text(
                  'No WhatsApp mobile',
                  style: CruType.caption.tint(c.label3),
                ),
            ],
          ),
          const SizedBox(height: CruSpace.s16),
        ],
      ],
    );
  }

  /// The visit type, date, time, duration and doctor: what the map covers.
  Widget _form(
    CruColors c,
    List<ClinicMember> doctors,
    String dateLabel,
    String timeLabel,
  ) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: CruSpace.s24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Home visits are their own module.
          if (PlanModules.instance.isOn('home_visits')) ...[
            _buildVisitTypeToggle(c),
            const SizedBox(height: CruSpace.s16),
          ],
          if (_canBeHereNow) ...[
            CruButton(
              label: 'Here now',
              icon: CruIcons.userCheck,
              kind: CruButtonKind.inset,
              large: true,
              expand: true,
              onPressed: _isSaving ? null : _hereNow,
            ),
            const SizedBox(height: CruSpace.s16),
          ],
          CruPickerField(
            label: 'Date',
            icon: CruIcons.calendar,
            value: dateLabel,
            placeholder: 'Pick a date',
            onTap: () {
              if (!_isSaving) _pickDate();
            },
            aiRevealKey: _revealDate,
            aiPending: _pendingDate,
          ),
          const SizedBox(height: CruSpace.s16),
          CruPickerField(
            label: 'Time',
            icon: CruIcons.clock,
            value: timeLabel,
            placeholder: 'Pick a time',
            onTap: () {
              if (!_isSaving) _pickTime();
            },
            aiRevealKey: _revealTime,
            aiPending: _pendingTime,
            aiStagger: const Duration(milliseconds: 60),
          ),
          const SizedBox(height: CruSpace.s16),
          CruDropdownField<String>(
            label: 'Duration',
            value: _selectedDuration,
            items: _durations,
            itemLabel: (d) => d,
            tabular: true,
            onChanged: _isSaving
                ? null
                : (value) => setState(() => _selectedDuration = value),
          ),
          if (doctors.length > 1) ...[
            const SizedBox(height: CruSpace.s16),
            CruDropdownField<String>(
              label: 'Doctor',
              icon: CruIcons.user,
              value: _attendingDoctorUid,
              items: [for (final d in doctors) d.uid],
              itemLabel: (uid) => doctors
                  .firstWhere((d) => d.uid == uid, orElse: () => doctors.first)
                  .name,
              onChanged: _isSaving
                  ? null
                  : (value) => setState(() => _attendingDoctorUid = value),
            ),
          ],
          if (!_isSaving)
            BookingWarning(
              doctorUid: _attendingDoctorUid,
              start: DateTime(
                _selectedDate.year,
                _selectedDate.month,
                _selectedDate.day,
                _selectedTime.hour,
                _selectedTime.minute,
              ),
              minutes: _durationMinutes,
              onUseStart: (at) => setState(() {
                _selectedDate = DateUtils.dateOnly(at);
                _selectedTime = TimeOfDay.fromDateTime(at);
              }),
            ),
          const SizedBox(height: CruSpace.s8),
        ],
      ),
    );
  }
}

/// The map, growing out of the pin button into its room as [animation] runs
/// (a pin flies to the map's middle on the way) and shrinking back into it
/// on close. Nothing is built while closed.
class _GrowFromPin extends StatelessWidget {
  const _GrowFromPin({
    required this.animation,
    required this.pinKey,
    required this.areaKey,
    required this.padding,
    required this.child,
  });

  final Animation<double> animation;
  final GlobalKey pinKey;
  final GlobalKey areaKey;
  final EdgeInsets padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = context.cru;
    final curved = CurvedAnimation(
      parent: animation,
      curve: CruMotion.curve,
      reverseCurve: CruMotion.curve.flipped,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final target = padding.deflateRect(Offset.zero & constraints.biggest);
        return AnimatedBuilder(
          animation: curved,
          builder: (context, _) {
            final t = curved.value;
            if (animation.isDismissed) return const SizedBox.shrink();
            // The pin button, in this box's coordinates (it sits below it).
            final area =
                areaKey.currentContext?.findRenderObject() as RenderBox?;
            final pin = pinKey.currentContext?.findRenderObject() as RenderBox?;
            final pinCentre = area != null && pin != null && pin.attached
                ? area.globalToLocal(
                    pin.localToGlobal(pin.size.center(Offset.zero)),
                  )
                : target.bottomRight;
            final knob = Rect.fromCircle(
              center: pinCentre,
              radius: CruSpace.s18,
            );
            final size = lerpDouble(CruSpace.s20, 40, t)!;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fromRect(
                  rect: Rect.lerp(knob, target, t)!,
                  child: Material(
                    color: c.surface.withValues(alpha: (t * 4).clamp(0.0, 1.0)),
                    clipBehavior: Clip.antiAlias,
                    borderRadius: BorderRadius.circular(
                      lerpDouble(CruSpace.s18, CruRadius.control, t)!,
                    ),
                    child: OverflowBox(
                      minWidth: target.width,
                      maxWidth: target.width,
                      minHeight: target.height,
                      maxHeight: target.height,
                      alignment: Alignment.topCenter,
                      child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
                    ),
                  ),
                ),
                // Flies out to the map's middle; the map's own pin takes over.
                if (!animation.isCompleted)
                  Positioned.fromRect(
                    rect: Rect.fromCenter(
                      center: Offset.lerp(pinCentre, target.center, t)!,
                      width: size,
                      height: size,
                    ),
                    child: IgnorePointer(
                      child: Icon(
                        PhosphorIconsRegular.mapPin,
                        size: size,
                        color: c.accent,
                      ),
                    ),
                  ),
              ],
            );
          },
        );
      },
    );
  }
}

/// As tall as ever, but never taller than the room the keyboard leaves. Only
/// this rebuilds while the keyboard slides, not the form inside it.
class _SheetFrame extends StatelessWidget {
  const _SheetFrame({required this.heightFactor, required this.child});

  final double heightFactor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final topPad = MediaQuery.paddingOf(context).top;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: math.min(
            screenHeight * heightFactor,
            screenHeight - topPad - keyboard,
          ),
        ),
        child: child,
      ),
    );
  }
}

/// The buttons' padding: tighter under them while the keyboard is up.
class _FooterPadding extends StatelessWidget {
  const _FooterPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        CruSpace.s24,
        CruSpace.s12,
        CruSpace.s24,
        keyboardUp ? CruSpace.s12 : CruSpace.s24,
      ),
      child: child,
    );
  }
}
