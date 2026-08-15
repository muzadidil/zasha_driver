import 'package:zasha_core/zasha_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import '../data/wallet_repository.dart';
import '../domain/topup_request.dart';
import '../domain/wallet_transaction.dart';

/// Saldo mitra (single source of truth). Auto-fetched dari
/// GET /v1/zasha/wallet via [BiddingMitraRepository.getWallet].
///
/// Invalidate setelah confirmPin sukses (komisi kepotong) atau setelah
/// topup berhasil biar UI sinkron dengan backend.
final walletProvider = FutureProvider<WalletBalance>((ref) {
  return ref.read(biddingMitraRepositoryProvider).getWallet();
});

/// Riwayat mutasi ter-paginate, family per wallet ('komisi' | 'utama') —
/// app tampilkan 2 tab terpisah (Bonus & Saldo Topup), masing-masing punya
/// state/paging sendiri. `build(wallet)` ambil halaman 1; [loadMore]
/// append halaman berikutnya (infinite scroll); pull-to-refresh cukup
/// `ref.invalidate(walletTransactionsProvider(wallet))`.
class WalletTransactionsNotifier
    extends FamilyAsyncNotifier<List<WalletTransaction>, String> {
  int _page = 1;
  int _lastPage = 1;
  bool _loadingMore = false;

  /// Masih ada halaman berikutnya untuk di-load.
  bool get hasMore => _page < _lastPage;

  @override
  Future<List<WalletTransaction>> build(String wallet) async {
    final pageData =
        await ref.read(walletRepositoryProvider).getTransactions(wallet: wallet, page: 1);
    _page = pageData.currentPage;
    _lastPage = pageData.lastPage;
    return pageData.items;
  }

  /// Append halaman berikutnya. No-op kalau sedang load / sudah habis /
  /// state belum punya data. Error di-swallow (list lama tetap tampil).
  Future<void> loadMore() async {
    if (_loadingMore || !hasMore) return;
    final current = state.valueOrNull;
    if (current == null) return;
    _loadingMore = true;
    try {
      final next = await ref
          .read(walletRepositoryProvider)
          .getTransactions(wallet: arg, page: _page + 1);
      _page = next.currentPage;
      _lastPage = next.lastPage;
      state = AsyncData([...current, ...next.items]);
    } on ApiException {
      // Diam — load-more gagal non-kritis, biar user scroll/retry lagi.
    } finally {
      _loadingMore = false;
    }
  }
}

final walletTransactionsProvider = AsyncNotifierProvider.family<
    WalletTransactionsNotifier, List<WalletTransaction>, String>(
  WalletTransactionsNotifier.new,
);

/// Request topup baru (side-effecting POST). autoDispose.family — tiap
/// nominal request fresh; caller `ref.invalidate` dulu untuk retry nominal
/// sama. Lempar [ApiException] kalau gagal (caller tampilkan message).
final topupRequestProvider =
    FutureProvider.autoDispose.family<TopupRequest, int>((ref, amount) {
  return ref.read(walletRepositoryProvider).requestTopup(amount);
});

/// Polling-friendly status topup. QRIS step `ref.invalidate` tiap 3 detik
/// untuk re-fetch; autoDispose biar bersih saat step ditutup.
final topupStatusProvider =
    FutureProvider.autoDispose.family<TopupRequest, int>((ref, id) {
  return ref.read(walletRepositoryProvider).getTopupStatus('$id');
});
