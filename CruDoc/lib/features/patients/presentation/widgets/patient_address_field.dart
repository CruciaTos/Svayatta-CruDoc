import 'package:flutter/material.dart';

import 'package:doctor_management_app/core/utils/maps_link.dart';
import 'package:doctor_management_app/core/widgets/places_autocomplete_field.dart';
import 'package:doctor_management_app/features/patients/data/models/patient.dart';
import 'package:doctor_management_app/shared/widgets/cru/cru.dart';

/// What the optional home address of a patient form holds: typed text or a
/// Maps link, and the pin when it is known. Never required, and never part of
/// whether a profile counts as complete.
class PatientAddressInput {
  PatientAddressInput([Patient? patient])
    : _old = patient,
      controller = TextEditingController(text: patient?.address ?? ''),
      lat = patient?.addressLat,
      lng = patient?.addressLng;

  final Patient? _old;
  final TextEditingController controller;
  double? lat;
  double? lng;

  bool get isNotEmpty => controller.text.trim().isNotEmpty;

  /// The doctor typed or pasted: a pin known for the old text no longer
  /// holds, unless what they pasted is a Maps link that names one.
  void onTyped(String text) {
    final point = pointFromMapsLink(text);
    lat = point?.latitude;
    lng = point?.longitude;
  }

  void onPlace(PlaceSelection place) {
    lat = place.latitude;
    lng = place.longitude;
  }

  /// The address as saved: no pin without an address.
  String get text => controller.text.trim();

  /// Only what differs from the patient being edited, so an untouched field
  /// never overwrites the saved address.
  Map<String, dynamic> changes() {
    final address = text;
    final pinLat = address.isEmpty ? null : lat;
    final pinLng = address.isEmpty ? null : lng;
    if (address == (_old?.address ?? '') &&
        pinLat == _old?.addressLat &&
        pinLng == _old?.addressLng) {
      return const {};
    }
    return {'address': address, 'addressLat': pinLat, 'addressLng': pinLng};
  }

  void dispose() => controller.dispose();
}

/// The optional "Address" field of both patient forms: a home address or a
/// pasted Maps link, with place suggestions.
class PatientAddressField extends StatelessWidget {
  const PatientAddressField({super.key, required this.input, this.onChanged});

  final PatientAddressInput input;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context) {
    return CruFieldFrame(
      label: 'Address',
      optional: true,
      child: PlacesAutocompleteField(
        controller: input.controller,
        hint: 'Home address or Maps link',
        onTextChanged: (text) {
          input.onTyped(text);
          onChanged?.call();
        },
        onPlaceSelected: (place) {
          input.onPlace(place);
          onChanged?.call();
        },
      ),
    );
  }
}
