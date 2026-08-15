import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import '../../bidding/domain/bidding_order_mitra.dart';

/// Notifier order milik mitra by status.
///
/// `status` null  → backend default = aktif (sepakat + berjalan).
/// `status` 'selesai' | 'batal' → filter spesifik.
///
/// Konversi dari FutureProvider → AsyncNotifier supaya bisa
/// [silentRefresh]: polling 3 detik di tab Aktif tanpa kedip / reset
/// scroll. Pola sama persis dengan boardProvider.
///
/// Callers (akun_screen, tracking_screen) cukup pakai watch + invalidate
/// seperti biasa — API surface tidak berubah.
class MyOrdersNotifier
    extends FamilyAsyncNotifier<List<BiddingOrderMitra>, String?> {
  @override
  Future<List<BiddingOrderMitra>> build(String? arg) {
    return ref
        .read(biddingMitraRepositoryProvider)
        .getMyOrders(status: arg);
  }

  /// Silent refetch. State TIDAK reset ke loading — data lama tetap
  /// tampil sampai data baru masuk, lalu di-swap mulus.
  ///
  /// Throw [ApiException] kalau gagal. Caller decide handle:
  ///  - polling → catch + swallow (data lama dipertahankan)
  Future<void> silentRefresh() async {
    final result = await ref
        .read(biddingMitraRepositoryProvider)
        .getMyOrders(status: arg);
    state = AsyncData(result);
  }
}

final myOrdersProvider = AsyncNotifierProvider.family<MyOrdersNotifier,
    List<BiddingOrderMitra>, String?>(MyOrdersNotifier.new);
