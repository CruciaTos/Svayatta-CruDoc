import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:http/http.dart' as http;

import 'package:doctor_management_app/core/services/api_usage_service.dart';
import 'package:doctor_management_app/core/services/gateway_client.dart';
import 'package:doctor_management_app/core/services/maps_key.dart';

import 'package:doctor_management_app/core/services/places_service_stub.dart'
    if (dart.library.js) 'places_service_web.dart'
    as web_impl;

/// A single place suggestion returned by the Google Places Autocomplete API.
class PlacePrediction {
  /// Human-readable full description (e.g. "221B Baker Street, London").
  final String description;

  /// The Place ID used to fetch full details (lat/lng) from the Place
  /// Details endpoint.
  final String placeId;

  /// Structured main text (usually the place/street name) for richer UI
  /// display — e.g. bold the main text and show [secondaryText] dimmer.
  final String mainText;

  /// Structured secondary text (usually city/region/country).
  final String secondaryText;

  /// Straight-line distance from the search's origin (the clinic), when
  /// one was given.
  final int? distanceMeters;

  const PlacePrediction({
    required this.description,
    required this.placeId,
    required this.mainText,
    required this.secondaryText,
    this.distanceMeters,
  });

  factory PlacePrediction.fromJson(Map<String, dynamic> json) {
    final structured =
        json['structured_formatting'] as Map<String, dynamic>? ??
        const <String, dynamic>{};
    return PlacePrediction(
      description: json['description'] as String? ?? '',
      placeId: json['place_id'] as String? ?? '',
      mainText: structured['main_text'] as String? ?? '',
      secondaryText: structured['secondary_text'] as String? ?? '',
    );
  }
}

/// Resolved coordinates from a Place Details call.
class PlaceDetails {
  final double latitude;
  final double longitude;
  final String formattedAddress;

  const PlaceDetails({
    required this.latitude,
    required this.longitude,
    required this.formattedAddress,
  });
}

/// Thin wrapper around the Google Places Autocomplete and Place Details
/// REST APIs. Uses the same [MapsKey] that the rest of this app uses for
/// Geocoding and Static Maps, keeping credentials in one place.
///
/// Fully updated to use the Google Places API (New) endpoints to support
/// newly created Google Cloud Console projects where the legacy Places API
/// is disabled by default.
class GooglePlacesService {
  GooglePlacesService._();
  static final instance = GooglePlacesService._();

  /// Whether a Google Maps key is known yet ([MapsKey]), or the API gateway
  /// is enabled. Without one there are no suggestions: the address is typed
  /// in full.
  bool get isConfigured => GatewayClient.instance.enabled || MapsKey.isSet;

  /// How far around the origin to prefer results: a city practice.
  static const double _biasRadiusMeters = 30000;

  /// Real Google Places suggestions for [input], limited to
  /// [countryCode]. With [near] (the clinic), nearby places are preferred
  /// and the list is ordered closest first, each with its distance.
  ///
  /// Returns an empty list with no key, no match or no network. Never
  /// invents suggestions.
  Future<List<PlacePrediction>> autocomplete(
    String input, {
    String countryCode = 'in',
    ({double latitude, double longitude})? near,
  }) async {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return const [];
    final requestBody = <String, dynamic>{
      'input': trimmed,
      'includedRegionCodes': [countryCode.toUpperCase()],
      if (near != null) ...{
        'locationBias': {
          'circle': {
            'center': {
              'latitude': near.latitude,
              'longitude': near.longitude,
            },
            'radius': _biasRadiusMeters,
          },
        },
        // Makes Google return each place's distance from the clinic.
        'origin': {'latitude': near.latitude, 'longitude': near.longitude},
      },
    };

    if (GatewayClient.instance.enabled) {
      try {
        final body = await GatewayClient.instance.postJson(
          '/v1/places/autocomplete',
          requestBody,
        );
        ApiUsage.record(ApiService.places, feature: 'autocomplete');
        return _parseAutocompleteBody(body, near);
      } catch (e) {
        ApiUsage.record(
          ApiService.places,
          feature: 'autocomplete',
          error: true,
        );
        debugPrint('Places autocomplete failed: $e');
        return const [];
      }
    }

    final apiKey = await MapsKey.load();
    if (apiKey.isEmpty) return const [];

    if (kIsWeb) return web_impl.getWebAutocomplete(trimmed);

    try {
      final response = await http.post(
        Uri.parse('https://places.googleapis.com/v1/places:autocomplete'),
        headers: {'Content-Type': 'application/json', 'X-Goog-Api-Key': apiKey},
        body: jsonEncode(requestBody),
      );
      ApiUsage.record(
        ApiService.places,
        feature: 'autocomplete',
        error: response.statusCode != 200,
      );
      if (response.statusCode != 200) {
        debugPrint(
          'Places autocomplete ${response.statusCode}: ${response.body}',
        );
        return const [];
      }

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return _parseAutocompleteBody(body, near);
    } catch (e) {
      debugPrint('Places autocomplete failed: $e');
      return const [];
    }
  }

  List<PlacePrediction> _parseAutocompleteBody(
    Map<String, dynamic> body,
    ({double latitude, double longitude})? near,
  ) {
    final suggestions = body['suggestions'] as List<dynamic>? ?? const [];
    final list = <PlacePrediction>[];
    for (final suggestion in suggestions) {
      final prediction =
          (suggestion as Map<String, dynamic>)['placePrediction']
              as Map<String, dynamic>?;
      if (prediction == null) continue;
      final structured = prediction['structuredFormat'] as Map<String, dynamic>?;
      list.add(
        PlacePrediction(
          description:
              (prediction['text'] as Map<String, dynamic>?)?['text']
                  as String? ??
              '',
          placeId: prediction['placeId'] as String? ?? '',
          mainText:
              (structured?['mainText'] as Map<String, dynamic>?)?['text']
                  as String? ??
              '',
          secondaryText:
              (structured?['secondaryText'] as Map<String, dynamic>?)?['text']
                  as String? ??
              '',
          distanceMeters: (prediction['distanceMeters'] as num?)?.toInt(),
        ),
      );
    }

    // Closest first; Google's order breaks ties (and places without a
    // distance keep their relevance order, after those with one).
    if (near != null) {
      final ranked = [for (var i = 0; i < list.length; i++) (i, list[i])]
        ..sort((a, b) {
          final da = a.$2.distanceMeters;
          final db = b.$2.distanceMeters;
          if (da != null && db != null && da != db) return da.compareTo(db);
          if (da == null && db != null) return 1;
          if (da != null && db == null) return -1;
          return a.$1.compareTo(b.$1);
        });
      return [for (final r in ranked) r.$2];
    }
    return list;
  }

  final Map<String, ({double latitude, double longitude})?> _geocoded = {};

  /// Coordinates for a typed [address] (Geocoding API), remembered for the
  /// session. Null with no key, no match or no network.
  Future<({double latitude, double longitude})?> geocode(String address) async {
    final key = address.trim().toLowerCase();
    if (key.isEmpty) return null;
    if (_geocoded.containsKey(key)) return _geocoded[key];
    ({double latitude, double longitude})? result;
    if (GatewayClient.instance.enabled) {
      try {
        final body = await GatewayClient.instance.postJson('/v1/maps/geocode', {
          'address': address.trim(),
          'region': 'in',
        });
        ApiUsage.record(ApiService.places, feature: 'geocode');
        result = _parseGeocodeLocation(body);
      } catch (e) {
        ApiUsage.record(ApiService.places, feature: 'geocode', error: true);
        debugPrint('Geocoding failed: $e');
      }
    } else {
      final apiKey = await MapsKey.load();
      if (apiKey.isEmpty) return null;
      try {
        final response = await http.get(
          Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
            'address': address.trim(),
            'region': 'in',
            'key': apiKey,
          }),
        );
        ApiUsage.record(
          ApiService.places,
          feature: 'geocode',
          error: response.statusCode != 200,
        );
        if (response.statusCode == 200) {
          final body = jsonDecode(response.body) as Map<String, dynamic>;
          result = _parseGeocodeLocation(body);
        }
      } catch (e) {
        debugPrint('Geocoding failed: $e');
      }
    }
    _geocoded[key] = result;
    return result;
  }

  ({double latitude, double longitude})? _parseGeocodeLocation(
    Map<String, dynamic> body,
  ) {
    final results = body['results'] as List<dynamic>? ?? const [];
    if (results.isEmpty) return null;
    final location =
        ((results.first as Map<String, dynamic>)['geometry']
                as Map<String, dynamic>?)?['location']
            as Map<String, dynamic>?;
    final lat = (location?['lat'] as num?)?.toDouble();
    final lng = (location?['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;
    return (latitude: lat, longitude: lng);
  }

  /// The address at a point (Geocoding API). Null with no key, no match or
  /// no network.
  Future<String?> reverseGeocode(double latitude, double longitude) async {
    if (GatewayClient.instance.enabled) {
      try {
        final body = await GatewayClient.instance.postJson('/v1/maps/geocode', {
          'latitude': latitude,
          'longitude': longitude,
        });
        ApiUsage.record(ApiService.places, feature: 'geocode');
        return _parseReverseGeocodeAddress(body);
      } catch (e) {
        ApiUsage.record(ApiService.places, feature: 'geocode', error: true);
        debugPrint('Reverse geocoding failed: $e');
        return null;
      }
    }
    final apiKey = await MapsKey.load();
    if (apiKey.isEmpty) return null;
    try {
      final response = await http.get(
        Uri.https('maps.googleapis.com', '/maps/api/geocode/json', {
          'latlng': '$latitude,$longitude',
          'key': apiKey,
        }),
      );
      ApiUsage.record(
        ApiService.places,
        feature: 'geocode',
        error: response.statusCode != 200,
      );
      if (response.statusCode != 200) return null;
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return _parseReverseGeocodeAddress(body);
    } catch (e) {
      debugPrint('Reverse geocoding failed: $e');
    }
    return null;
  }

  String? _parseReverseGeocodeAddress(Map<String, dynamic> body) {
    for (final result in body['results'] as List<dynamic>? ?? const []) {
      final map = result as Map<String, dynamic>;
      // A bare plus code isn't an address anyone can read.
      if ((map['types'] as List<dynamic>?)?.contains('plus_code') ?? false) {
        continue;
      }
      return map['formatted_address'] as String?;
    }
    return null;
  }

  /// Fetches coordinates for [placeId] via the Place Details API.
  ///
  /// Returns `null` on any failure — never throws.
  Future<PlaceDetails?> getPlaceDetails(String placeId) async {
    if (placeId.isEmpty) {
      return null;
    }

    if (GatewayClient.instance.enabled) {
      try {
        final body = await GatewayClient.instance.postJson(
          '/v1/places/details',
          {
            'placeId': placeId,
            'fieldMask': 'id,formattedAddress,location',
          },
        );
        ApiUsage.record(ApiService.places, feature: 'place_details');
        return _parsePlaceDetails(body);
      } catch (_) {
        ApiUsage.record(
          ApiService.places,
          feature: 'place_details',
          error: true,
        );
        return null;
      }
    }

    final apiKey = await MapsKey.load();
    if (apiKey.isEmpty) return null;

    if (kIsWeb) {
      return web_impl.getWebPlaceDetails(placeId);
    }

    final uri = Uri.parse('https://places.googleapis.com/v1/places/$placeId');

    try {
      final response = await http.get(
        uri,
        headers: {
          'X-Goog-Api-Key': apiKey,
          'X-Goog-FieldMask': 'id,formattedAddress,location',
        },
      );
      ApiUsage.record(
        ApiService.places,
        feature: 'place_details',
        error: response.statusCode != 200,
      );
      if (response.statusCode != 200) return null;

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return _parsePlaceDetails(body);
    } catch (_) {
      return null;
    }
  }

  PlaceDetails? _parsePlaceDetails(Map<String, dynamic> body) {
    final formattedAddress = body['formattedAddress'] as String? ?? '';
    final location = body['location'] as Map<String, dynamic>?;
    final lat = (location?['latitude'] as num?)?.toDouble();
    final lng = (location?['longitude'] as num?)?.toDouble();
    if (lat == null || lng == null) return null;

    return PlaceDetails(
      latitude: lat,
      longitude: lng,
      formattedAddress: formattedAddress,
    );
  }
}
