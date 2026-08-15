import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/endpoints.dart';

class KategoriItem {
  final int id;
  final String nama;

  const KategoriItem({required this.id, required this.nama});

  factory KategoriItem.fromJson(Map<String, dynamic> json) => KategoriItem(
        id: (json['id'] as num).toInt(),
        nama: (json['nama'] ?? '') as String,
      );
}

class KategoriRepository {
  final Dio _dio;
  const KategoriRepository(this._dio);

  Future<List<KategoriItem>> getAll() async {
    try {
      final res = await _dio.get(Endpoints.zashaKategori);
      final list = (res.data['data'] as List?) ?? [];
      return list.map((e) => KategoriItem.fromJson(e as Map<String, dynamic>)).toList();
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat kategori.');
    }
  }

  Future<List<KategoriItem>> getSaya() async {
    try {
      final res = await _dio.get(Endpoints.zashaKategoriSaya);
      final list = (res.data['data'] as List?) ?? [];
      return list.map((e) => KategoriItem.fromJson(e as Map<String, dynamic>)).toList();
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat kategori saya.');
    }
  }

  Future<void> simpan(List<int> ids) async {
    try {
      await _dio.post(Endpoints.zashaKategoriSimpan, data: {'kategori_ids': ids});
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menyimpan kategori.');
    }
  }
}

final kategoriRepositoryProvider = Provider<KategoriRepository>(
  (ref) => KategoriRepository(ref.read(dioProvider)),
);
