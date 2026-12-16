import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/core/services/google_places_service.dart';
import 'package:doctor_management_app/core/theme/cru_theme.dart';
import 'package:doctor_management_app/core/utils/maps_link.dart';
import 'package:doctor_management_app/features/appointments/data/providers/appointments_providers.dart';
import 'package:crudoc_shared/widgets/cru/phosphor_icons.dart';

/// Result returned by [PlacesAutocompleteField] when the user selects a
/// place from the suggestions, containing both the address text and the
/// resolved lat/lng so the caller never needs a separate geocoding step.
class PlaceSelection {
  final String address;
  final double latitude;
  final double longitude;

  const PlaceSelection({
    required this.address,
    required this.latitude,
    required this.longitude,
  });
}

/// A text field with Google Places Autocomplete suggestions.
///
/// The suggestions open *above* the field, over whatever is there (the form,
/// or the map), so the keyboard never hides them. Pasting a Google Maps link
/// is not searched: the caller reads it with `pointFromMapsLink`.
///
/// Works on all platforms (Android, iOS, Windows, Web) because it uses
/// the Places API REST endpoint via [GooglePlacesService], not a
/// platform-specific SDK.
class PlacesAutocompleteField extends ConsumerStatefulWidget {
  /// Controller whose text is kept in sync with the selected/typed
  /// address. Must be disposed by the caller.
  final TextEditingController controller;

  /// Fires when the user taps a suggestion and coordinates are resolved.
  final ValueChanged<PlaceSelection>? onPlaceSelected;

  /// Fires on every edit the user types or pastes (never on text the app
  /// sets itself).
  final ValueChanged<String>? onTextChanged;

  /// Hint text shown when the field is empty.
  final String? hint;

  /// Whether the field is enabled. Disabled during save operations.
  final bool enabled;

  /// Makes the pin icon a button that opens or closes the map.
  final VoidCallback? onPinTap;

  /// The map is open: the pin shows filled.
  final bool pinActive;

  /// Put on the pin button, so the map can grow out of it.
  final Key? pinKey;

  const PlacesAutocompleteField({
    super.key,
    required this.controller,
    this.onPlaceSelected,
    this.onTextChanged,
    this.onPinTap,
    this.pinActive = false,
    this.pinKey,
    this.hint,
    this.enabled = true,
  });

  @override
  ConsumerState<PlacesAutocompleteField> createState() =>
      _PlacesAutocompleteFieldState();
}

class _PlacesAutocompleteFieldState
    extends ConsumerState<PlacesAutocompleteField> {
  final _places = GooglePlacesService.instance;
  final _focusNode = FocusNode();
  final _overlay = OverlayPortalController();
  final _link = LayerLink();
  final _fieldKey = GlobalKey();

  List<PlacePrediction> _predictions = [];
  bool _loading = false;
  bool _suppressSuggestions = false;
  Timer? _debounce;

  bool get _showing => _predictions.isNotEmpty && !_suppressSuggestions;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    super.dispose();
  }

  void _syncOverlay() {
    if (_showing) {
      if (!_overlay.isShowing) _overlay.show();
    } else if (_overlay.isShowing) {
      _overlay.hide();
    }
  }

  void _setPredictions(List<PlacePrediction> list, {bool? loading}) {
    setState(() {
      _predictions = list;
      if (loading != null) _loading = loading;
    });
    _syncOverlay();
  }

  void _onFocusChange() {
    if (!_focusNode.hasFocus && mounted) {
      // Clear suggestions when the field loses focus (with a small
      // delay so onTap on a suggestion can fire first).
      Future.delayed(const Duration(milliseconds: 200), () {
        if (mounted && !_focusNode.hasFocus) _setPredictions([]);
      });
    }
  }

  void _onChanged(String value) {
    widget.onTextChanged?.call(value);
    _suppressSuggestions = false;
    _debounce?.cancel();

    final trimmed = value.trim();
    // A pasted Maps link is not an address to search.
    if (trimmed.length < 3 || looksLikeMapsLink(trimmed)) {
      _setPredictions([], loading: false);
      return;
    }

    setState(() => _loading = true);

    // Debounce 350 ms so we don't hit the API on every keystroke.
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      if (!mounted) return;
      // Nearest to the doctor (or else the clinic) first.
      final near = await searchOriginNow(ref);
      final results = await _places.autocomplete(trimmed, near: near);
      if (!mounted || widget.controller.text.trim() != trimmed) return;
      _setPredictions(results, loading: false);
    });
  }

  Future<void> _onPredictionTap(PlacePrediction prediction) async {
    // Fill the field immediately with the description.
    widget.controller.text = prediction.description;
    _suppressSuggestions = true;
    _setPredictions([], loading: true);

    // Resolve lat/lng from the Place ID.
    final details = await _places.getPlaceDetails(prediction.placeId);
    if (!mounted) return;

    setState(() => _loading = false);

    if (details != null) {
      // Use the formatted address from the API if available.
      if (details.formattedAddress.isNotEmpty) {
        widget.controller.text = details.formattedAddress;
      }
      widget.onPlaceSelected?.call(
        PlaceSelection(
          address: widget.controller.text,
          latitude: details.latitude,
          longitude: details.longitude,
        ),
      );
    }
  }

  Widget _pinIcon(CruColors c) {
    final active = widget.pinActive;
    final icon = Icon(
      active ? PhosphorIconsRegular.mapPin : PhosphorIconsRegular.mapPin,
      size: CruSpace.s20,
      color: widget.onPinTap == null ? c.label3 : c.accent,
    );
    if (widget.onPinTap == null) return icon;
    return IconButton(
      key: widget.pinKey,
      tooltip: active ? 'Close map' : 'Choose on map',
      onPressed: widget.enabled ? widget.onPinTap : null,
      icon: icon,
    );
  }

  /// The Calm Clinical field (the caller shows the label above it). Dense
  /// with a control-sized icon box, so 44 px like the other Cru fields.
  InputDecoration get _decoration {
    final c = context.cru;
    return InputDecoration(
      hintText: widget.hint,
      isDense: true,
      suffixIconConstraints: const BoxConstraints(
        minWidth: CruSize.control,
        minHeight: CruSize.control,
      ),
      suffixIcon: _loading
          ? Padding(
              padding: const EdgeInsets.all(CruSpace.s12),
              child: SizedBox.square(
                dimension: CruSpace.s16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.accent,
                ),
              ),
            )
          : _pinIcon(c),
    );
  }

  /// The suggestions, anchored to the field's top edge and growing upward.
  Widget _suggestions(BuildContext overlayContext) {
    final c = overlayContext.cru;
    final box = _fieldKey.currentContext?.findRenderObject() as RenderBox?;
    final width = box?.size.width;
    // Room above the field, below the status bar.
    final above = box == null
        ? 220.0
        : box.localToGlobal(Offset.zero).dy -
              MediaQuery.paddingOf(overlayContext).top -
              CruSpace.s8;
    final maxHeight = math.max(120.0, math.min(320.0, above));
    return CompositedTransformFollower(
      link: _link,
      showWhenUnlinked: false,
      targetAnchor: Alignment.topLeft,
      followerAnchor: Alignment.bottomLeft,
      offset: const Offset(0, -CruSpace.s4),
      child: Align(
        alignment: Alignment.bottomLeft,
        child: TextFieldTapRegion(
          child: Material(
            color: c.surface,
            elevation: 6,
            shadowColor: c.label.withValues(alpha: 0.2),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(CruRadius.control),
              side: BorderSide(color: c.cardBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: maxHeight,
                minWidth: width ?? 0,
                maxWidth: width ?? double.infinity,
              ),
              child: ListView.separated(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                // Nearest match sits closest to the field.
                reverse: true,
                itemCount: _predictions.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: c.separator),
                itemBuilder: (context, index) {
                  final p = _predictions[index];
                  return ListTile(
                    dense: true,
                    leading: Icon(
                      PhosphorIconsRegular.mapPin,
                      size: CruSpace.s18,
                      color: c.label3,
                    ),
                    title: Text(
                      p.mainText,
                      style: CruType.callout.tint(c.label),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      p.secondaryText,
                      style: CruType.caption.tint(c.label2),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => _onPredictionTap(p),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Start finding where the doctor is while they type.
    ref.watch(addressSearchOriginProvider);

    final c = context.cru;
    return OverlayPortal(
      controller: _overlay,
      overlayChildBuilder: _suggestions,
      child: CompositedTransformTarget(
        link: _link,
        child: TextField(
          key: _fieldKey,
          controller: widget.controller,
          focusNode: _focusNode,
          enabled: widget.enabled,
          style: CruType.input.tint(c.label),
          keyboardType: TextInputType.text,
          onChanged: _onChanged,
          decoration: _decoration,
        ),
      ),
    );
  }
}
