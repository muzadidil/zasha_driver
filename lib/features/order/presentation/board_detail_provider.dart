import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../bidding/data/bidding_mitra_repository.dart';

/// Notifier detail order untuk halaman /order/{uuid} dan /tracking/{uuid}.
///
/// Konversi dari FutureProvider → AsyncNotifier supaya bisa
/// [silentRefresh]: polling 3 detik di tracking_screen tanpa kedip /
/// reset scroll. Pola sama persis dengan boardProvider & myOrdersProvider.
///
/// Callers (tracking_screen, order_detail_screen) cukup pakai watch +
/// invalidate seperti biasa — API surface tidak berubah.
///
/// Refetch via `ref.invalidate(boardDetailProvider(uuid))` setelah
/// submit offer / confirmPin / batal / selesai biar `my_offer` & status
/// reflect data terbaru.
class BoardDetailNotifier
    extends FamilyAsyncNotifier<BoardDetailResult, String> {
  @override
  Future<BoardDetailResult> build(String arg) {
    return ref.read(biddingMitraRepositoryProvider).getBoardDetail(arg);
  }

  /// Silent refetch. State TIDAK reset ke loading — data lama tetap
  /// tampil sampai data baru masuk, lalu di-swap mulus.
  ///
  /// Throw [ApiException] kalau gagal. Caller decide handle:
  ///  - polling → catch + swallow (data lama dipertahankan)
  Future<void> silentRefresh() async {
    final result =
        await ref.read(biddingMitraRepositoryProvider).getBoardDetail(arg);
    state = AsyncData(result);
  }

  /// Terapkan status final (ditolak/expired) langsung ke state tanpa fetch
  /// board. Dipanggil saat event Pusher TawaranDitolak / OrderKadaluarsa
  /// masuk — board/{uuid} sudah 404 (order tidak aktif di board lagi).
  ///
  /// [orderStatus] → status order (mis. 'expired').
  /// [offerStatus] → status tawaran mitra (mis. 'rejected').
  void applyFinalStatus(String orderStatus, String? offerStatus) {
    final current = state.valueOrNull;
    if (current == null) return;
    final updatedOrder = current.order.copyWith(status: orderStatus);
    state = AsyncData((
      order: updatedOrder,
      myOffer: current.myOffer,
      hasOrderAktif: current.hasOrderAktif,
    ));
  }

  /// Update harga order detail secara langsung. Dipanggil saat realtime
  /// event 'HargaDinaikkan' masuk dan layar ini sedang terbuka.
  void updateHarga(int newHarga) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData((
      order: current.order.copyWith(hargaAjuan: newHarga),
      myOffer: current.myOffer,
      hasOrderAktif: current.hasOrderAktif,
    ));
  }
}

final boardDetailProvider = AsyncNotifierProvider.family<BoardDetailNotifier,
    BoardDetailResult, String>(BoardDetailNotifier.new);
