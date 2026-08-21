import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/api/endpoints.dart';
import '../../core/nav/sepakat_nav.dart';
import '../../features/aktif/presentation/my_orders_provider.dart';
import '../../features/akun/presentation/profile_provider.dart';
import '../../features/bidding/data/bidding_mitra_repository.dart';
import '../../features/order/presentation/board_detail_provider.dart';
import '../../features/papan/presentation/board_provider.dart';
import '../../features/toko/data/jastip_repository.dart';
import '../../features/toko/presentation/jastip_detail_provider.dart';
import '../../router/app_router.dart';
import 'pusher_service.dart';

/// Orchestrator lifecycle Pusher berdasarkan profile mitra.
///
/// Pola:
///  - Watch `profileProvider`. Begitu profile loaded (mitraId tersedia)
///    → connect + subscribe `private-zasha.{mitraId}.notifications`.
///  - Mitra ganti (logout-login akun lain) → re-subscribe ke channel baru.
///  - Watch dispose (mis. user keluar dari shell ke /login) → disconnect.
///
/// Event handling:
///  - 'OrderSepakat' → invalidate `boardDetailProvider(uuid)` +
///    `myOrdersProvider(null)`. Layar Detail Order / tab Aktif yang lagi
///    nampilin order itu auto-rebuild → status update → tombol
///    Konfirmasi PIN muncul sendiri.
///
/// Pusher = jalur UTAMA update realtime (instan). Papan tetap punya
/// polling fallback ringan 30 detik selama layar visible (lihat
/// papan_screen.dart, case-27) — pelapis kalau connect/subscribe gagal
/// diam-diam atau event broadcast tidak nyampai. State Pusher
/// (`bool connected`) expose biar future UI bisa nampilin indicator.
class PusherController extends Notifier<bool> {
  int? _previousMitraId;

  // Debounce timer untuk _handleOrderBaru. Banyak OrderBaru beruntun
  // (mis. beberapa pelanggan posting sekaligus) digabung jadi 1 silentRefresh
  // dalam jendela 1,5 detik — cegah 429 akibat burst API call.
  Timer? _orderBaruDebounce;

  static const Duration _kOrderBaruDebounce = Duration(milliseconds: 1500);

  // Retry fetch daftar kategori (case-27): 3 percobaan, jeda 2s lalu 4s.
  static const int _kKategoriMaxAttempt = 3;
  static const Duration _kKategoriRetryBaseDelay = Duration(seconds: 2);

  bool _disposeRegistered = false;

  @override
  bool build() {
    // Provider tidak di-dispose walau semua watcher (_MitraShell) unmount.
    // Tanpa ini, ref mati saat navigasi keluar shell → handler Pusher crash
    // dengan "Bad state: Cannot use ref after disposed".
    ref.keepAlive();

    // onDispose hanya daftar SEKALI — guard biar tidak terdaftar ulang
    // setiap build() dipanggil akibat profileProvider rebuild.
    if (!_disposeRegistered) {
      _disposeRegistered = true;
      ref.onDispose(() {
        _orderBaruDebounce?.cancel();
        _disconnect();
      });
    }

    final profile = ref.watch(profileProvider).valueOrNull;
    final newMitraId = profile?.id;

    if (newMitraId != _previousMitraId) {
      if (newMitraId == null) {
        // Logout / profile gak ada lagi
        _disconnect();
      } else {
        _connectAndSubscribe(newMitraId);
      }
      _previousMitraId = newMitraId;
    }

    return newMitraId != null;
  }

  Future<void> _connectAndSubscribe(int mitraId) async {
    try {
      await PusherService.instance.connect();
      await PusherService.instance.subscribeMitraNotif(
        mitraId: mitraId,
        onOrderSepakat: _handleOrderSepakat,
        onTawaranDitolak: _handleTawaranDitolak,
        onOrderKadaluarsa: _handleOrderKadaluarsa,
        onOngkirDitolak: _handleOngkirDitolak,
        onOrderDibatalkan: _handleOrderDibatalkanNotif,
        onOngkirSepakat: _handleOngkirSepakat,
        onJastipOrderBaru: _handleJastipOrderBaru,
      );
      // Subscribe board kategori channels supaya OrderBaru nongol tanpa
      // refresh manual. Gagal fetch kategori (sudah di-retry 3x) → [] →
      // skip subscribe, tidak crash; board masih tertutup polling fallback
      // 30 detik di papan_screen.dart (case-27).
      final ids = await _fetchKategoriIds();
      if (ids.isNotEmpty) {
        await PusherService.instance.subscribeKategoriBoard(
          kategoriIds: ids,
          onNewOrder: _handleOrderBaru,
          onOrderDibatalkan: _handleOrderDibatalkan,
          onOrderDiambil: _handleOrderDiambil,
          onHargaDinaikkan: _handleHargaDinaikkan,
        );
      }
    } catch (e) {
      // Pusher service udah handle quiet-fail internal — extra guard
      // di sini jaga-jaga kalau ada exception bocor.
      debugPrint('PusherController connect failed: $e');
    }
  }

  void _disconnect() {
    // Fire-and-forget — disconnect() sudah memanggil
    // unsubscribeKategoriChannels() di dalamnya.
    PusherService.instance.disconnect();
  }

  void _handleOrderSepakat(String uuid) {
    debugPrint('Pusher → OrderSepakat: $uuid');
    // Bidding order: invalidate board detail + tab Aktif.
    ref.invalidate(boardDetailProvider(uuid));
    ref.invalidate(myOrdersProvider(null));
    // Jastip order: update status langsung ke sepakat (silent fail kalau
    // bukan jastip / provider tidak aktif).
    try {
      ref.read(jastipDetailProvider(uuid).notifier).applyStatus('sepakat');
    } catch (_) {}
    ref.invalidate(jastipOrdersProvider(null));
    // Lempar ke halaman detail (gaya Gojek, mitra tidak perlu mampir tab
    // Aktif dulu) — BUKAN langsung /tracking lagi (Case 22). Payload
    // event ini cuma bawa uuid, tidak ada kategori, jadi keputusan
    // lanjut-ke-tracking-atau-tidak didelegasikan ke
    // order_detail_screen.dart (_maybeRedirectToTracking) yang sudah
    // punya data kategori penuh begitu order termuat. Latch cegah dobel
    // dgn FCM tap / detail screen.
    _navigateSepakat(uuid, '/order/$uuid');
  }

  /// Jastip: pelanggan MENERIMA tawaran ongkir mitra toko (event
  /// 'OngkirSepakat' — terpisah dari OrderSepakat bidding). Update status +
  /// harga_sepakat detail (applyOngkirSepakat, BUKAN applyStatus — payload
  /// event ini bawa harga_sepakat yang harus ikut ter-set instan) + lempar
  /// ke halaman pesanan toko (tracking + PIN jastip).
  void _handleOngkirSepakat(String uuid, int? hargaSepakat) {
    debugPrint('Pusher → OngkirSepakat (jastip): $uuid harga=$hargaSepakat');
    try {
      ref
          .read(jastipDetailProvider(uuid).notifier)
          .applyOngkirSepakat(hargaSepakat);
    } catch (_) {}
    ref.invalidate(jastipOrdersProvider(null));
    _navigateSepakat(uuid, '/toko/pesanan/$uuid');
  }

  /// Push [location] lewat root navigator dengan latch anti-dobel per uuid.
  /// No-op aman kalau navigator belum siap (mis. app baru cold start), ATAU
  /// kalau mitra SUDAH berada di route [location] saat event masuk — tanpa
  /// guard ini, mitra yang sedang membuka halaman detail order yang sama
  /// akan dapat halaman itu ter-push dobel di atas dirinya sendiri (harus
  /// back 2x untuk keluar).
  void _navigateSepakat(String uuid, String location) {
    if (!SepakatNav.claim(uuid)) return;
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) return;
    final router = GoRouter.of(ctx);
    final currentPath = router.routerDelegate.currentConfiguration.uri.path;
    if (currentPath == location) return;
    router.push(location);
  }

  void _handleOngkirDitolak(String uuid) {
    debugPrint('Pusher → OngkirDitolak: $uuid');
    // Kembalikan tampilan ke form "Kirim Ongkir" — pelanggan tolak tawaran.
    try {
      ref.read(jastipDetailProvider(uuid).notifier).applyStatus('mencari');
    } catch (_) {}
    ref.invalidate(jastipOrdersProvider(null));
    _showSnackBar('Pelanggan menolak tawaran ongkir. Kirim ulang.');
  }

  /// Order yang SUDAH sepakat dengan mitra ini, dibatalkan PELANGGAN.
  /// Dikirim dari channel notif mitra (zasha.{id}.notifications) — beda
  /// dari _handleOrderDibatalkan (channel kategori.{id}, board list).
  /// Nutup gap: mitra yang sedang lihat tracking/detail/tab Aktif order ini
  /// perlu tahu tanpa polling — channel order.{uuid} di-guard pelanggan-only,
  /// jadi mitra tidak bisa subscribe itu langsung.
  void _handleOrderDibatalkanNotif(String uuid) {
    debugPrint('Pusher → OrderDibatalkan (notif mitra): $uuid');
    ref.invalidate(boardDetailProvider(uuid));
    ref.invalidate(myOrdersProvider(null));
    try {
      ref.read(jastipDetailProvider(uuid).notifier).applyStatus('batal');
    } catch (_) {}
    ref.invalidate(jastipOrdersProvider(null));
    _showSnackBar('Pelanggan membatalkan order.');
  }

  void _handleJastipOrderBaru() {
    debugPrint('Pusher → JastipOrderBaru: invalidate pesanan toko');
    ref.invalidate(jastipOrdersProvider(null));
  }

  void _handleTawaranDitolak(String uuid) {
    debugPrint('Pusher → TawaranDitolak: $uuid');
    _applyFinalStatusFromEvent(uuid, fallbackMessage: 'Tawaran Anda ditolak oleh pelanggan.');
  }

  void _handleOrderKadaluarsa(String uuid) {
    debugPrint('Pusher → OrderKadaluarsa: $uuid');
    _applyFinalStatusFromEvent(uuid, fallbackMessage: 'Order telah kadaluarsa.');
  }

  /// Fetch status final via my-offer-status lalu terapkan langsung ke state
  /// provider (tanpa invalidate board yang akan 404). Juga invalidate
  /// myOrders biar tab Aktif hapus order ini dari list.
  Future<void> _applyFinalStatusFromEvent(
    String uuid, {
    required String fallbackMessage,
  }) async {
    _showSnackBar(fallbackMessage);
    ref.invalidate(myOrdersProvider(null));

    final MyOfferStatusResult result;
    try {
      final repo = ref.read(biddingMitraRepositoryProvider);
      result = await repo.getMyOfferStatus(uuid);
    } catch (e) {
      debugPrint('PusherController: gagal getMyOfferStatus($uuid): $e');
      // Fallback: invalidate board. Board 404 → _FinalStatusLoader di UI.
      try {
        ref.invalidate(boardDetailProvider(uuid));
      } catch (_) {
        debugPrint('PusherController: ref sudah tidak valid saat fallback invalidate ($uuid)');
      }
      return;
    }

    // Guard setelah await — dengan keepAlive ref selalu valid, tapi tetap
    // wrap try-catch supaya tidak crash kalau ada kondisi edge-case.
    try {
      final notifier = ref.read(boardDetailProvider(uuid).notifier);
      notifier.applyFinalStatus(result.orderStatus, result.offerStatus);
    } catch (e) {
      debugPrint('PusherController: gagal applyFinalStatus($uuid): $e');
    }
  }

  /// Tampilkan SnackBar via root navigator. No-op kalau context belum siap.
  void _showSnackBar(String message) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) return;
    ScaffoldMessenger.of(ctx).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  void _handleOrderDibatalkan(String uuid) {
    debugPrint('Pusher → OrderDibatalkan: $uuid');
    ref.read(boardProvider.notifier).removeOrder(uuid);
  }

  /// Order dimenangkan mitra lain — TIDAK dihapus dari papan, cuma ditandai
  /// biar mitra yang sedang lihat papan langsung tahu tanpa buka detail dan
  /// dapat 404 (keluhan "notif masuk tapi buka kosong").
  void _handleOrderDiambil(String uuid) {
    debugPrint('Pusher → OrderDiambil: $uuid');
    ref.read(boardProvider.notifier).markDiambilMitraLain(uuid);
  }

  void _handleHargaDinaikkan(String uuid, int hargaAjuan) {
    debugPrint('Pusher → HargaDinaikkan: $uuid harga=$hargaAjuan');
    ref.read(boardProvider.notifier).updateHarga(uuid, hargaAjuan);
    // Update detail screen jika sedang terbuka untuk order ini.
    final detail = ref.read(boardDetailProvider(uuid)).valueOrNull;
    if (detail != null) {
      ref.read(boardDetailProvider(uuid).notifier).updateHarga(hargaAjuan);
    }
  }

  void _handleOrderBaru() {
    // Debounce: batalkan timer lama, mulai timer baru. Kalau OrderBaru masuk
    // lagi dalam 1,5 detik, hanya 1 silentRefresh yang akhirnya jalan.
    _orderBaruDebounce?.cancel();
    _orderBaruDebounce = Timer(_kOrderBaruDebounce, () {
      debugPrint('Pusher → OrderBaru: silentRefresh board (debounced)');
      // Error di-swallow — data lama tetap tampil, polling fallback nutup.
      ref.read(boardProvider.notifier).silentRefresh().catchError((_) {});
    });
  }

  /// Fetch semua ID kategori aktif dari GET /v1/kategoris (public, cached
  /// 5 menit di backend). Dipakai untuk menentukan channel yang di-subscribe.
  ///
  /// Case-27: dulu sekali gagal (network hiccup sesaat saat app baru buka)
  /// = subscribe board di-skip SELAMANYA sampai app di-force-close. Sekarang
  /// di-retry 3x dengan backoff dulu; kalau tetap gagal baru return []
  /// (caller skip subscribe, board mengandalkan polling fallback).
  Future<List<int>> _fetchKategoriIds() async {
    for (var attempt = 1; attempt <= _kKategoriMaxAttempt; attempt++) {
      try {
        final dio = ApiClient.createDio();
        final res = await dio.get(Endpoints.kategoris);
        final data = (res.data['data'] as List? ?? const []);
        return data
            .whereType<Map>()
            .map((k) => (k['id'] as num?)?.toInt())
            .whereType<int>()
            .toList(growable: false);
      } catch (e) {
        debugPrint(
          'PusherController: gagal fetch kategori (percobaan $attempt): $e',
        );
        if (attempt == _kKategoriMaxAttempt) return const [];
        await Future<void>.delayed(
          Duration(seconds: _kKategoriRetryBaseDelay.inSeconds * attempt),
        );
      }
    }
    return const [];
  }
}

/// Provider lifecycle Pusher. Mount via `ref.watch` di widget root
/// post-login (mis. _MitraShell). State `bool` = `true` saat profile
/// loaded (= Pusher attempt connected); future UI bisa pakai buat
/// indicator realtime status.
final pusherControllerProvider =
    NotifierProvider<PusherController, bool>(PusherController.new);
