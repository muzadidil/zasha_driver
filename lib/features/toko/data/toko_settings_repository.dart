import 'package:zasha_core/zasha_core.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/endpoints.dart';
import '../domain/toko_profil.dart';

/// Repository setting toko (profil, jam operasional, tarif, foto) untuk
/// MITRA. Semua method melempar [ApiException] kalau gagal — UI cukup catch
/// satu tipe. CRUD produk/warung sudah dipindah ke app `zasha_seller`
/// (lihat case-2-rencana-refactor-jastip.md) — file ini murni sisa setting
/// toko yang tetap dipakai fitur pesanan di `zasha_mitra`.
class TokoSettingsRepository {
  TokoSettingsRepository(this._dio);
  final Dio _dio;

  /// PATCH /v1/zasha/toko/toggle-aktif → toggle buka/tutup toko.
  /// Backend hanya balas { is_aktif: bool } — return nilai barunya saja;
  /// caller (UI) invalidate profileProvider supaya status ikut sinkron.
  Future<bool> toggleTokoAktif() async {
    try {
      final res = await _dio.patch(Endpoints.zashaTokoToggleAktif);
      final body = res.data;
      if (body is Map) {
        return body['is_aktif'] == true || body['is_aktif'] == 1;
      }
      return false;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengubah status toko.');
    }
  }

  /// GET /v1/zasha/toko → profil toko sendiri (jam operasional dkk),
  /// dipakai prefill form jam operasional.
  Future<TokoProfil> getTokoProfil() async {
    try {
      final res = await _dio.get(Endpoints.zashaToko);
      final body = res.data;
      return TokoProfil.fromJson(
        body is Map ? body.cast<String, dynamic>() : const {},
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat profil toko.');
    }
  }

  /// PUT /v1/zasha/toko/jam-operasional → mitra atur sendiri jam buka/tutup
  /// tokonya. [jamBuka]/[jamTutup] format "HH:mm" (mis. "08:00"); null =
  /// toko dianggap buka 24 jam untuk field itu.
  Future<TokoProfil> updateJamOperasional({
    String? jamBuka,
    String? jamTutup,
  }) async {
    try {
      final res = await _dio.put(
        Endpoints.zashaTokoJamOperasional,
        data: {'jam_buka': ?jamBuka, 'jam_tutup': ?jamTutup},
      );
      final body = res.data;
      final tokoRaw = body is Map ? body['toko'] : null;
      return TokoProfil.fromJson(
        tokoRaw is Map ? tokoRaw.cast<String, dynamic>() : const {},
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memperbarui jam operasional.');
    }
  }

  /// PUT /v1/zasha/toko/tarif → mitra atur sendiri tarif ongkir per km.
  /// [tarifPerKm] null = ongkir diurus di luar app / flat rate (fallback
  /// Rp 10.000 di kalkulasi backend) — dikirim eksplisit sebagai JSON null
  /// (bukan diomit) supaya mitra bisa mengosongkan tarif yang sudah diisi.
  Future<TokoProfil> updateTarif(double? tarifPerKm) async {
    try {
      final res = await _dio.put(
        Endpoints.zashaTokoTarif,
        data: {'tarif_per_km': tarifPerKm},
      );
      return _extractToko(res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memperbarui tarif ongkir.');
    }
  }

  /// POST /v1/zasha/toko/foto → ganti foto profil/logo toko sendiri.
  /// Response: { message, toko: {...} } — pakai `toko` buat update state
  /// lokal tanpa fetch ulang.
  Future<TokoProfil> uploadFotoToko(File foto) async {
    try {
      final res = await _dio.post(
        Endpoints.zashaTokoFoto,
        data: FormData.fromMap({
          'foto': await MultipartFile.fromFile(
            foto.path,
            filename: foto.path.split(Platform.pathSeparator).last,
          ),
        }),
      );
      return _extractToko(res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengubah foto profil toko.');
    }
  }

  /// POST /v1/zasha/toko/cover → ganti foto background/cover toko sendiri.
  Future<TokoProfil> uploadCoverToko(File foto) async {
    try {
      final res = await _dio.post(
        Endpoints.zashaTokoCover,
        data: FormData.fromMap({
          'foto': await MultipartFile.fromFile(
            foto.path,
            filename: foto.path.split(Platform.pathSeparator).last,
          ),
        }),
      );
      return _extractToko(res.data);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengubah foto cover toko.');
    }
  }

  TokoProfil _extractToko(dynamic data) {
    final body = data is Map ? data.cast<String, dynamic>() : const <String, dynamic>{};
    final toko = body['toko'];
    return TokoProfil.fromJson(
      toko is Map ? toko.cast<String, dynamic>() : const {},
    );
  }
}

/// Provider repo — singleton via [dioProvider] (pola sama dengan
/// jastipRepositoryProvider / biddingMitraRepositoryProvider).
final tokoSettingsRepositoryProvider = Provider<TokoSettingsRepository>(
  (ref) => TokoSettingsRepository(ref.read(dioProvider)),
);
