import 'package:zasha_core/zasha_core.dart';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/api/endpoints.dart';

/// Saran alamat dari Places Autocomplete (proxy backend /v1/zasha/places).
class PlaceSuggestion {
  final String placeId;
  final String description;
  final String mainText;
  final String secondaryText;

  const PlaceSuggestion({
    required this.placeId,
    required this.description,
    required this.mainText,
    required this.secondaryText,
  });

  factory PlaceSuggestion.fromJson(Map<String, dynamic> json) {
    final structured = (json['structured_formatting'] as Map?) ?? const {};
    return PlaceSuggestion(
      placeId: (json['place_id'] ?? '') as String,
      description: (json['description'] ?? '') as String,
      mainText:
          (structured['main_text'] ?? json['description'] ?? '') as String,
      secondaryText: (structured['secondary_text'] ?? '') as String,
    );
  }
}

/// Detail tempat (lat/lng + formatted address) dari place_id.
class PlaceDetails {
  final String formattedAddress;
  final double lat;
  final double lng;

  const PlaceDetails({
    required this.formattedAddress,
    required this.lat,
    required this.lng,
  });
}

/// Proxy Google Places untuk mitra. Endpoint /v1/zasha/places/* (guard
/// sanctum_zasha) — API key ada di server, di-cache. Semua method melempar
/// [ApiException] (pesan server diutamakan) supaya UI cukup catch satu tipe.
class PlacesRepository {
  final Dio _dio;

  PlacesRepository(this._dio);

  /// Cari saran alamat. Min 3 karakter (server-side validate juga). Session
  /// token wajib 36 char UUID — kelompokkan autocomplete + details dalam satu
  /// billing session (Google best practice).
  Future<List<PlaceSuggestion>> autocomplete(
    String query,
    String session,
  ) async {
    try {
      final res = await _dio.get(
        Endpoints.placesAutocomplete,
        queryParameters: {'q': query, 'session': session},
      );
      final data = res.data as Map<String, dynamic>;
      final preds = (data['predictions'] as List? ?? const []);
      return preds
          .map((p) => PlaceSuggestion.fromJson(p as Map<String, dynamic>))
          .toList(growable: false);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mencari alamat.');
    }
  }

  /// Ambil lat/lng dari place_id. Returns null kalau Google kembalikan hasil
  /// kosong (mis. place_id expired).
  Future<PlaceDetails?> details(String placeId, String session) async {
    try {
      final res = await _dio.get(
        Endpoints.placesDetails,
        queryParameters: {'place_id': placeId, 'session': session},
      );
      final data = res.data as Map<String, dynamic>;
      final result = data['result'];
      if (result is! Map<String, dynamic>) return null;
      final geometry = result['geometry'];
      if (geometry is! Map) return null;
      final location = geometry['location'];
      if (location is! Map) return null;
      final lat = (location['lat'] as num?)?.toDouble();
      final lng = (location['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) return null;
      return PlaceDetails(
        formattedAddress:
            (result['formatted_address'] ?? result['name'] ?? '') as String,
        lat: lat,
        lng: lng,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat detail lokasi.');
    }
  }

  /// Reverse geocode: koord → formatted address. Null kalau Google gak punya
  /// alamat untuk koord tsb (mis. tengah laut).
  Future<String?> reverse(double lat, double lng) async {
    try {
      final res = await _dio.get(
        Endpoints.placesReverse,
        queryParameters: {'lat': lat, 'lng': lng},
      );
      final data = res.data as Map<String, dynamic>;
      final addr = data['address'];
      return addr is String ? addr : null;
    } on DioException catch (e) {
      throw ApiException.fromDio(
        e,
        fallback: 'Gagal memuat alamat dari koordinat.',
      );
    }
  }
}

final placesRepositoryProvider = Provider<PlacesRepository>((ref) {
  return PlacesRepository(ref.read(dioProvider));
});

/// Generate UUID v4 (36 char dgn dashes) untuk session token Places
/// autocomplete + details. Tidak perlu cryptographically secure — Google cuma
/// butuh string unik per session.
String generatePlacesSessionToken() {
  final r = Random.secure();
  String hex(int n) {
    final buf = StringBuffer();
    for (int i = 0; i < n; i++) {
      buf.write(r.nextInt(16).toRadixString(16));
    }
    return buf.toString();
  }

  final variant = const ['8', '9', 'a', 'b'][r.nextInt(4)];
  return '${hex(8)}-${hex(4)}-4${hex(3)}-$variant${hex(3)}-${hex(12)}';
}
