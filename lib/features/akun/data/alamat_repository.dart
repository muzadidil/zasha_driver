import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/api/endpoints.dart';

/// Alamat tersimpan mitra dari API. Field name sesuai presenter backend
/// (label, alamat, lokasi_lat, lokasi_lng, is_default).
class MitraAlamat {
  final int id;
  final String label;
  final String alamat;
  final double? lokasiLat;
  final double? lokasiLng;
  final bool isDefault;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  const MitraAlamat({
    required this.id,
    required this.label,
    required this.alamat,
    this.lokasiLat,
    this.lokasiLng,
    required this.isDefault,
    this.createdAt,
    this.updatedAt,
  });

  bool get hasCoord => lokasiLat != null && lokasiLng != null;

  factory MitraAlamat.fromJson(Map<String, dynamic> json) {
    return MitraAlamat(
      id: (json['id'] as num).toInt(),
      label: (json['label'] ?? '') as String,
      alamat: (json['alamat'] ?? '') as String,
      lokasiLat: _toNullableDouble(json['lokasi_lat']),
      lokasiLng: _toNullableDouble(json['lokasi_lng']),
      isDefault: json['is_default'] == true,
      createdAt: _parseDate(json['created_at']),
      updatedAt: _parseDate(json['updated_at']),
    );
  }

  static double? _toNullableDouble(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}

/// Hasil GET /v1/zasha/alamats — list + meta `max` (5) + `total`.
class AlamatListResult {
  final List<MitraAlamat> alamats;
  final int max;
  final int total;

  const AlamatListResult({
    required this.alamats,
    required this.max,
    required this.total,
  });

  bool get isFull => total >= max;
}

/// Repository alamat tersimpan mitra. Endpoint /v1/zasha/alamats (guard
/// sanctum_zasha). Semua method melempar [ApiException] — UI cukup catch satu
/// tipe. Untuk 422 (mis. "Maksimal 5 alamat") pesan server dipakai apa adanya.
class AlamatRepository {
  final Dio _dio;

  AlamatRepository(this._dio);

  Future<AlamatListResult> getAlamats() async {
    try {
      final res = await _dio.get(Endpoints.alamats);
      final data = res.data as Map<String, dynamic>;
      final list = (data['alamats'] as List? ?? const [])
          .map((j) => MitraAlamat.fromJson(j as Map<String, dynamic>))
          .toList(growable: false);
      return AlamatListResult(
        alamats: list,
        max: (data['max'] as num?)?.toInt() ?? 5,
        total: (data['total'] as num?)?.toInt() ?? list.length,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat alamat.');
    }
  }

  Future<MitraAlamat> createAlamat({
    required String label,
    required String alamat,
    double? lokasiLat,
    double? lokasiLng,
    bool? isDefault,
  }) async {
    try {
      final res = await _dio.post(
        Endpoints.alamats,
        data: {
          'label': label,
          'alamat': alamat,
          'lokasi_lat': ?lokasiLat,
          'lokasi_lng': ?lokasiLng,
          'is_default': ?isDefault,
        },
      );
      final data = res.data as Map<String, dynamic>;
      return MitraAlamat.fromJson(data['alamat'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menambah alamat.');
    }
  }

  Future<MitraAlamat> updateAlamat({
    required int id,
    required String label,
    required String alamat,
    double? lokasiLat,
    double? lokasiLng,
    bool? isDefault,
  }) async {
    try {
      final res = await _dio.put(
        Endpoints.alamatById(id),
        data: {
          'label': label,
          'alamat': alamat,
          'lokasi_lat': ?lokasiLat,
          'lokasi_lng': ?lokasiLng,
          'is_default': ?isDefault,
        },
      );
      final data = res.data as Map<String, dynamic>;
      return MitraAlamat.fromJson(data['alamat'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memperbarui alamat.');
    }
  }

  Future<void> deleteAlamat(int id) async {
    try {
      await _dio.delete(Endpoints.alamatById(id));
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menghapus alamat.');
    }
  }

  Future<MitraAlamat> setDefaultAlamat(int id) async {
    try {
      final res = await _dio.post(Endpoints.alamatSetDefault(id));
      final data = res.data as Map<String, dynamic>;
      return MitraAlamat.fromJson(data['alamat'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal set alamat default.');
    }
  }
}

final alamatRepositoryProvider = Provider<AlamatRepository>((ref) {
  return AlamatRepository(ref.read(dioProvider));
});

/// Daftar alamat mitra (urut default-first, max 5).
/// Refresh: `ref.invalidate(alamatsProvider)`.
final alamatsProvider = FutureProvider.autoDispose<AlamatListResult>((ref) {
  return ref.read(alamatRepositoryProvider).getAlamats();
});
