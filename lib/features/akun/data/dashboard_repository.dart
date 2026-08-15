import 'package:zasha_core/zasha_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';

import '../../../core/api/endpoints.dart';
import '../domain/dashboard_data.dart';

class DashboardRepository {
  DashboardRepository(this._dio);
  final Dio _dio;

  Future<DashboardData> get() async {
    try {
      final res = await _dio.get(Endpoints.zashaDashboard);
      final body = res.data as Map<String, dynamic>;
      return DashboardData.fromJson(body);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat statistik.');
    }
  }
}

final dashboardRepositoryProvider = Provider<DashboardRepository>(
  (ref) => DashboardRepository(ref.read(dioProvider)),
);

final dashboardProvider = FutureProvider<DashboardData>((ref) {
  return ref.read(dashboardRepositoryProvider).get();
});
