import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/api/endpoints.dart';

/// Repository laporan bug / penyalahgunaan mitra.
///
/// Backend: POST /v1/zasha/laporan-bug
/// Body: { kategori, title, deskripsi, severity }. `severity` selalu dikirim
/// "medium" — tidak diekspos ke mitra (keputusan produk: prioritas diatur
/// admin, bukan pelapor).
class LaporanBugRepository {
  final Dio _dio;

  LaporanBugRepository(this._dio);

  /// Kirim laporan. [kategori] = 'bug' | 'abuse'. Throw [ApiException] kalau
  /// gagal (validasi 422 / jaringan) — caller tampilkan pesan ke user.
  Future<void> kirim({
    required String kategori,
    required String title,
    required String deskripsi,
  }) async {
    try {
      await _dio.post(
        Endpoints.laporanBug,
        data: {
          'kategori': kategori,
          'title': title,
          'deskripsi': deskripsi,
          'severity': 'medium', // hardcoded — tidak ditampilkan ke mitra
        },
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengirim laporan.');
    }
  }
}

final laporanBugRepositoryProvider = Provider<LaporanBugRepository>((ref) {
  return LaporanBugRepository(ref.read(dioProvider));
});
