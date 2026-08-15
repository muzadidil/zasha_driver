import 'package:zasha_core/zasha_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import '../../bidding/domain/bidding_order_mitra.dart';

/// Filter kategori board. `null` = semua kategori.
///
/// NOTE Tahap 2A: chip kategori hardcoded di UI belum punya mapping
/// label → ID kategori real. Filter ini sengaja disiapkan supaya
/// boardProvider auto-refetch saat berubah, tapi semua chip masih set
/// null sampai endpoint kategori untuk mitra siap.
final boardKategoriFilterProvider = StateProvider<int?>((_) => null);

/// Notifier papan board.
///
/// Initial load via `build()` → trigger loading state seperti biasa.
/// Polling/pull-to-refresh pakai [silentRefresh] yang langsung update
/// `state = AsyncData(...)` TANPA balik ke loading — biar UI tidak
/// kedip dan scroll position terjaga.
class BoardNotifier extends AsyncNotifier<BoardResult> {
  @override
  Future<BoardResult> build() async {
    // ref.watch supaya auto refetch saat kategori filter berubah.
    final kategoriId = ref.watch(boardKategoriFilterProvider);
    return ref
        .read(biddingMitraRepositoryProvider)
        .getBoard(kategoriId: kategoriId);
  }

  /// Silent refetch. State TIDAK reset ke loading — data lama tetap
  /// tampil sampai data baru masuk, lalu di-swap mulus.
  ///
  /// Throw [ApiException] kalau gagal. Caller decide handle:
  ///  - polling   → catch + swallow (data lama dipertahankan)
  ///  - pull-to-refresh → catch + snackbar (kasih user feedback)
  Future<void> silentRefresh() async {
    final kategoriId = ref.read(boardKategoriFilterProvider);
    final result = await ref
        .read(biddingMitraRepositoryProvider)
        .getBoard(kategoriId: kategoriId);
    state = AsyncData(result);
  }

  /// Hapus order dari papan secara langsung by UUID. Dipanggil saat
  /// realtime event 'OrderDibatalkan' masuk — tidak perlu refetch.
  void removeOrder(String uuid) {
    final current = state.valueOrNull;
    if (current == null) return;
    final filtered = current.orders.where((o) => o.uuid != uuid).toList();
    if (filtered.length == current.orders.length) return;
    state = AsyncData((
      orders: filtered,
      pagination: current.pagination,
      hasOrderAktif: current.hasOrderAktif,
    ));
  }

  /// Tandai satu order sebagai sudah diambil mitra lain, TANPA hapus dari
  /// list. Dipanggil saat realtime event 'OrderDiambil' masuk — kartu tetap
  /// tampil tapi status berubah jadi 'sepakat' (OrderCard render badge
  /// "Diambil mitra lain" + disable tap), biar mitra yang lihat papan tidak
  /// bingung kartu tiba-tiba hilang tanpa penjelasan.
  void markDiambilMitraLain(String uuid) {
    final current = state.valueOrNull;
    if (current == null) return;
    final updated = current.orders.map((o) {
      return o.uuid == uuid
          ? o.copyWith(status: BiddingOrderMitra.statusSepakat)
          : o;
    }).toList();
    state = AsyncData((
      orders: updated,
      pagination: current.pagination,
      hasOrderAktif: current.hasOrderAktif,
    ));
  }

  /// Update harga satu order di papan secara langsung by UUID. Dipanggil saat
  /// realtime event 'HargaDinaikkan' masuk — tidak perlu refetch.
  void updateHarga(String uuid, int newHarga) {
    final current = state.valueOrNull;
    if (current == null) return;
    final updated = current.orders.map((o) {
      return o.uuid == uuid ? o.copyWith(hargaAjuan: newHarga) : o;
    }).toList();
    state = AsyncData((
      orders: updated,
      pagination: current.pagination,
      hasOrderAktif: current.hasOrderAktif,
    ));
  }
}

/// Provider papan board (AsyncNotifier — support silent refresh).
final boardProvider =
    AsyncNotifierProvider<BoardNotifier, BoardResult>(BoardNotifier.new);

/// Adapter [BiddingOrderMitra] → [OrderCardData] (UI shape).
///
/// Sengaja dipisah dari OrderCard biar minim risiko — rewrite OrderCard
/// untuk terima domain langsung akan touch lebih banyak file.
OrderCardData toOrderCardData(BiddingOrderMitra o) {
  // title bisa kosong di sebagian order — fallback ke deskripsi
  final title = (o.title?.isNotEmpty ?? false) ? o.title! : null;
  return OrderCardData(
    id: o.uuid,
    kategori: o.kategori.nama,
    deskripsi: title ?? (o.deskripsi ?? ''),
    budget: o.hargaAjuan,
    area: o.alamatArea ?? '—',
    distanceKm: o.jarakKm,
    timeoutAt: o.timeoutAt,
    metodeBayar: o.metodeBayar,
    tagged: false, // belum ada konsep tagging di board bidding
    badgeTeks: o.status == BiddingOrderMitra.statusNego ? 'NEGO' : null,
  );
}
