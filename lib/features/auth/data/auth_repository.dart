import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import '../../../core/api/endpoints.dart';

class MitraAuthRepository {
  final Dio _dio = ApiClient.createDio();

  Future<Map<String, dynamic>> login({
    required String hp,
    required String password,
  }) async {
    try {
      final r = await _dio.post(
        Endpoints.authLogin,
        data: {
          'hp': hp,
          'password': password,
          'device_name': 'flutter_mitra',
        },
      );
      return r.data as Map<String, dynamic>;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) {
        throw Exception('Nomor HP atau password salah');
      }
      if (e.response?.statusCode == 403) {
        throw Exception(
          e.response?.data['message'] ?? 'Akun belum diverifikasi',
        );
      }
      throw Exception('Koneksi gagal. Cek internet kamu.');
    }
  }

  /// Register mitra (MVP). Backend: POST /v1/auth/zasha/register → 201
  /// { message, token, user }. Validasi 422 (NIK/HP duplikat, format) →
  /// ApiException.message berisi pesan backend yang sudah user-friendly.
  Future<Map<String, dynamic>> register({
    required String nama,
    required String hp,
    required String password,
    required String ktpNik,
    required String alamat,
    required double lat,
    required double lng,
    required String referralCode,
    required String golongan,
  }) async {
    try {
      final r = await _dio.post(
        Endpoints.authRegister,
        data: {
          'nama': nama,
          'hp': hp,
          'password': password,
          'ktp_nik': ktpNik,
          'alamat': alamat,
          'lokasi_lat': lat,
          'lokasi_lng': lng,
          'referral_code': referralCode,
          'golongan': golongan,
          'device_name': 'flutter_mitra',
        },
      );
      return r.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Registrasi gagal. Coba lagi.');
    }
  }
}
