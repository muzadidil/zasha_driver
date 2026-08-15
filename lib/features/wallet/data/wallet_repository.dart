import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/api/endpoints.dart';
import '../domain/topup_request.dart';
import '../domain/wallet_transaction.dart';

/// Halaman mutasi ter-paginate (items + info halaman).
typedef TransactionsPage = ({
  List<WalletTransaction> items,
  int currentPage,
  int lastPage,
  int total,
});

/// Repo endpoint wallet baru (mutasi + topup). Saldo breakdown
/// (GET /v1/zasha/wallet) tetap di BiddingMitraRepository.getWallet —
/// sengaja TIDAK dipindah biar walletProvider existing tidak berubah.
class WalletRepository {
  WalletRepository(this._dio);
  final Dio _dio;

  /// GET /v1/zasha/wallet/transactions?wallet=komisi|utama&page=N
  ///
  /// [wallet] wajib: 'komisi' (tab Bonus) atau 'utama' (tab Saldo Topup) —
  /// list SUDAH di-scope backend ke satu wallet, tidak lagi digabung.
  /// Backend fix `paginate(15)` — `perPage` disimpan di signature untuk
  /// kompat masa depan, tapi server abaikan (tetap 15/halaman).
  Future<TransactionsPage> getTransactions({
    required String wallet,
    int page = 1,
    int perPage = 15,
  }) async {
    try {
      final res = await _dio.get(
        Endpoints.walletTransactions,
        queryParameters: {'wallet': wallet, 'page': page, 'per_page': perPage},
      );
      final body = (res.data as Map).cast<String, dynamic>();
      final rawItems = (body['items'] as List?) ?? const [];
      final items = rawItems
          .whereType<Map>()
          .map((e) => WalletTransaction.fromJson(e.cast<String, dynamic>()))
          .toList(growable: false);
      final pg = (body['pagination'] as Map?)?.cast<String, dynamic>() ?? const {};
      return (
        items: items,
        currentPage: _toInt(pg['current_page'], page),
        lastPage: _toInt(pg['last_page'], page),
        total: _toInt(pg['total'], items.length),
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat riwayat mutasi.');
    }
  }

  /// POST /v1/zasha/topup { amount } → TopupRequest (201).
  Future<TopupRequest> requestTopup(int amount) async {
    try {
      final res = await _dio.post(
        Endpoints.topupCreate,
        data: {'amount': amount},
      );
      return TopupRequest.fromJson((res.data as Map).cast<String, dynamic>());
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal membuat topup. Coba lagi.');
    }
  }

  /// GET /v1/zasha/topup/{id}/status → TopupRequest (status + flags).
  Future<TopupRequest> getTopupStatus(String id) async {
    try {
      final res = await _dio.get(
        Endpoints.topupStatus(int.tryParse(id) ?? 0),
      );
      return TopupRequest.fromJson((res.data as Map).cast<String, dynamic>());
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat status topup.');
    }
  }

  static int _toInt(dynamic v, int fallback) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? fallback;
  }
}

/// Singleton repo via [dioProvider] (Dio + auth interceptor).
final walletRepositoryProvider = Provider<WalletRepository>((ref) {
  return WalletRepository(ref.read(dioProvider));
});
