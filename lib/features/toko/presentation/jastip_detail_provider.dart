import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/jastip_repository.dart';
import '../domain/jastip_order.dart';

/// Provider detail satu order jastip berdasarkan UUID.
///
/// Auto-dispose: mati saat tidak ada listener (mis. layar ditutup).
/// TIDAK ADA polling berkala — update via event Pusher (PusherController
/// panggil [applyStatus] / invalidate provider ini) + [silentRefresh] manual
/// yang dipanggil screen saat dibuka & saat app resume.
///
/// Public API:
///  - [silentRefresh] — refetch tanpa loading state (dipanggil screen saat
///    initState / app resume, BUKAN loop)
///  - [applyStatus]  — update status dari Pusher tanpa API call (instant UI)
///  - [applyOngkirSepakat] — khusus event OngkirSepakat: set status 'sepakat'
///    + harga_sepakat sekaligus. Payload event itu bawa harga_sepakat —
///    [applyStatus] saja tidak cukup, akan meninggalkan hargaSepakat lama
///    (null) sampai polling berikutnya.
class JastipDetailNotifier
    extends AutoDisposeFamilyAsyncNotifier<JastipOrder, String> {
  @override
  Future<JastipOrder> build(String uuid) async {
    return _fetch(uuid);
  }

  /// Refetch dari API. State TIDAK di-reset ke loading — data lama
  /// dipertahankan sampai data baru masuk (biar UI tidak kedip).
  Future<void> silentRefresh() async {
    try {
      final fresh = await _fetch(arg);
      state = AsyncData(fresh);
    } catch (e) {
      debugPrint('JastipDetailNotifier.silentRefresh($arg): $e');
      // Tetap pertahankan state lama — jangan crash tampilan.
    }
  }

  /// Terapkan status baru dari Pusher event tanpa API call.
  /// Dipakai untuk respons instan ketika backend broadcast perubahan status.
  void applyStatus(String newStatus) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(_withStatus(current, newStatus));
  }

  /// Terapkan status 'sepakat' + `harga_sepakat` sekaligus dari payload
  /// event Pusher OngkirSepakat. hargaSepakat null (payload gagal parse) →
  /// pertahankan nilai lama, jangan ditimpa null.
  void applyOngkirSepakat(int? hargaSepakat) {
    final current = state.valueOrNull;
    if (current == null) return;
    state = AsyncData(_withSepakat(current, hargaSepakat));
  }

  // ── Helpers ──────────────────────────────────────────────────────────────

  Future<JastipOrder> _fetch(String uuid) async {
    final found = await _tryFetchOnce(uuid);
    if (found != null) return found;

    // Retry sekali setelah delay singkat — absorb race transient (mis.
    // status baru saja berubah di backend tapi belum konsisten ke-index
    // ulang di endpoint list saat _fetch ini dipanggil). Tanpa retry, race
    // ini bisa lempar Exception tak tertangkap di build() awal →
    // AsyncError → layar "Detail tidak tersedia" walau order sebenarnya ada.
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final retried = await _tryFetchOnce(uuid);
    if (retried != null) return retried;

    throw Exception('Order jastip $uuid tidak ditemukan.');
  }

  /// Satu percobaan cek 3 daftar status (aktif/selesai/batal). Null kalau
  /// tidak ketemu di manapun — caller yang decide retry atau throw.
  Future<JastipOrder?> _tryFetchOnce(String uuid) async {
    final repo = ref.read(jastipRepositoryProvider);

    // Coba status aktif dulu (mencari / nego / sepakat / berjalan) — 1 call.
    final aktif = await repo.getOrders(status: null);
    final a = _findByUuid(aktif, uuid);
    if (a != null) return a;

    // Coba selesai — biasanya butuh setelah PIN confirm.
    final selesai = await repo.getOrders(status: 'selesai');
    final s = _findByUuid(selesai, uuid);
    if (s != null) return s;

    // Coba batal — terminal state terakhir.
    final batal = await repo.getOrders(status: 'batal');
    final b = _findByUuid(batal, uuid);
    if (b != null) return b;

    return null;
  }

  static JastipOrder? _findByUuid(List<JastipOrder> list, String uuid) {
    for (final o in list) {
      if (o.uuid == uuid) return o;
    }
    return null;
  }

  /// Buat salinan [JastipOrder] dengan status diganti. Domain class tidak
  /// punya copyWith jadi kita construct ulang — field lain TIDAK BOLEH
  /// berubah, jadi WAJIB disalin semua, bukan cuma sebagian.
  ///
  /// BUG (ditemukan 2 Agustus 2026, sudah lama ada): versi sebelumnya cuma
  /// menyalin sebagian field — `id`, `tokoLat`, `tokoLng`, `peran`,
  /// `menungguKurir`, `diantarKurirLain`, `kurir`, `talanganKurir`,
  /// `barangDiserahkanAt` DIAM-DIAM ke-reset ke default (0/null/false)
  /// setiap kali ada event Pusher yang memanggil applyStatus() — akibatnya
  /// peta full-screen jatuh ke "Data lokasi toko/pelanggan tidak lengkap"
  /// (tokoLat/tokoLng hilang) begitu status berubah pasca load awal, plus
  /// tombol Chat/banner kurir/talangan ikut salah tanpa disadari (silent,
  /// tidak crash — makanya lolos lama). `_withSepakat` di bawah SUDAH benar
  /// (comment-nya sendiri malah menyebut gap ini di `_withStatus`), jadi
  /// pola yang benar cuma perlu disamakan ke sini.
  static JastipOrder _withStatus(JastipOrder o, String status) {
    return JastipOrder(
      id: o.id,
      uuid: o.uuid,
      status: status,
      pelanggan: o.pelanggan,
      items: o.items,
      titikJemput: o.titikJemput,
      totalProduk: o.totalProduk,
      hargaAjuan: o.hargaAjuan,
      hargaSepakat: o.hargaSepakat,
      alamatAntar: o.alamatAntar,
      lat: o.lat,
      lng: o.lng,
      tokoLat: o.tokoLat,
      tokoLng: o.tokoLng,
      metodeBayar: o.metodeBayar,
      catatan: o.catatan,
      timeoutAt: o.timeoutAt,
      createdAt: o.createdAt,
      peran: o.peran,
      menungguKurir: o.menungguKurir,
      diantarKurirLain: o.diantarKurirLain,
      kurir: o.kurir,
      talanganKurir: o.talanganKurir,
      barangDiserahkanAt: o.barangDiserahkanAt,
      // Dipertahankan supaya banner "kamu membawa N pesanan" tidak berkedip
      // hilang saat status di-flip optimistis, lalu muncul lagi tiap poll.
      pesananDibawa: o.pesananDibawa,
    );
  }

  /// Salinan [JastipOrder] dengan status='sepakat' + hargaSepakat baru dari
  /// payload OngkirSepakat. Sama seperti [_withStatus] di atas — WAJIB
  /// menyalin SEMUA field, bukan sebagian (gap yang sama juga ada di sini
  /// sebelum diperbaiki 2 Agustus 2026: peran/menungguKurir/diantarKurirLain/
  /// kurir/talanganKurir/barangDiserahkanAt ikut ke-reset).
  static JastipOrder _withSepakat(JastipOrder o, int? hargaSepakat) {
    return JastipOrder(
      id: o.id,
      uuid: o.uuid,
      status: 'sepakat',
      pelanggan: o.pelanggan,
      items: o.items,
      titikJemput: o.titikJemput,
      totalProduk: o.totalProduk,
      hargaAjuan: o.hargaAjuan,
      hargaSepakat: hargaSepakat ?? o.hargaSepakat,
      alamatAntar: o.alamatAntar,
      lat: o.lat,
      lng: o.lng,
      tokoLat: o.tokoLat,
      tokoLng: o.tokoLng,
      metodeBayar: o.metodeBayar,
      catatan: o.catatan,
      timeoutAt: o.timeoutAt,
      createdAt: o.createdAt,
      peran: o.peran,
      menungguKurir: o.menungguKurir,
      diantarKurirLain: o.diantarKurirLain,
      kurir: o.kurir,
      talanganKurir: o.talanganKurir,
      barangDiserahkanAt: o.barangDiserahkanAt,
      pesananDibawa: o.pesananDibawa,
    );
  }
}

final jastipDetailProvider = AsyncNotifierProvider.autoDispose
    .family<JastipDetailNotifier, JastipOrder, String>(
  JastipDetailNotifier.new,
);
