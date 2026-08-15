import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/endpoints.dart';
import '../domain/referral_data.dart';

class ReferralRepository {
  ReferralRepository(this._dio);
  final Dio _dio;

  Future<ReferralData> get() async {
    try {
      final res = await _dio.get(Endpoints.zashaReferral);
      final body = res.data as Map<String, dynamic>;
      return ReferralData.fromJson(body);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat data referral.');
    }
  }

  /// PUT /v1/zasha/referral/code — ubah kode referral mitra.
  /// Throw [ApiException] kalau duplikat (422) atau error lain.
  Future<String> updateCode(String kode) async {
    try {
      final res = await _dio.put(
        Endpoints.zashaReferralCode,
        data: {'referral_code': kode},
      );
      final body = res.data as Map<String, dynamic>;
      // Server boleh kembalikan kode final (sudah di-uppercase di server).
      // Kalau tidak ada, pakai kode yang dikirim.
      return (body['referral_code'] as String? ?? kode).toUpperCase();
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memperbarui kode referral.');
    }
  }
}

final referralRepositoryProvider = Provider<ReferralRepository>(
  (ref) => ReferralRepository(ref.read(dioProvider)),
);

final referralProvider = FutureProvider<ReferralData>((ref) {
  return ref.read(referralRepositoryProvider).get();
});
