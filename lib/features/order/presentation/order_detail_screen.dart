import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';
import '../../../core/config/polling_config.dart';
import '../../../core/location/location_tracking_controller.dart';
import '../../../core/nav/sepakat_nav.dart';
import '../../../shared/widgets/route_tracking_map.dart';
import '../../akun/data/lokasi_mode.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import '../../bidding/domain/bidding_order_mitra.dart';
import '../../bidding/domain/order_offer_mitra.dart';
import 'board_detail_provider.dart';
import 'widgets/handover_pin_confirm_sheet.dart';
import 'widgets/order_action_sheets.dart';
import 'widgets/order_nota_pdf.dart';
import 'widgets/pelanggan_review_sheet.dart';
import 'widgets/pin_verbal_confirm_sheet.dart';

class OrderDetailScreen extends ConsumerStatefulWidget {
  final String orderId; // UUID dari /order/:id
  const OrderDetailScreen({super.key, required this.orderId});

  @override
  ConsumerState<OrderDetailScreen> createState() =>
      _OrderDetailScreenState();
}

class _OrderDetailScreenState extends ConsumerState<OrderDetailScreen>
    with WidgetsBindingObserver {
  bool _appInForeground = true;

  // Sekali per instance — order sepakat & saya pemenang → langsung lempar
  // ke halaman tracking (gaya Gojek), tidak berhenti di detail lama.
  bool _redirectedToTracking = false;

  // Polling fallback — websocket (Reverb) bisa mati di shared hosting;
  // tanpa ini perubahan status (tawaran diterima, dibatalkan, dll) tidak
  // pernah sampai ke layar ini sampai user refresh manual.
  Timer? _fallbackPoll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Refresh saat layar dibuka. Update instan via event Reverb
    // (OrderSepakat/OrderDibatalkan via PusherController), PLUS polling
    // fallback (interval dari PollingConfig — admin atur via Filament)
    // selama order belum final.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pollOnce();
      _syncLocationTracking();
    });
    _fallbackPoll = Timer.periodic(PollingConfig.interval, (_) {
      if (!mounted || !PollingConfig.orderDetailEnabled || !_appInForeground) {
        return;
      }
      final detail =
          ref.read(boardDetailProvider(widget.orderId)).valueOrNull;
      if (detail != null && detail.order.isFinal) return;
      _pollOnce();
    });
  }

  @override
  void dispose() {
    _fallbackPoll?.cancel();
    // Stop GPS sampling pas leave screen — TAPI guard biar gak kill sampling
    // yang masih dibutuhkan screen lain (tracking_screen) untuk order yang
    // sama. Cuma stop kalau status order udah BUKAN sepakat. Status masih
    // sepakat = biarkan; screen lain yang aktif / status transition via
    // ref.listen yang nanti stop. Controller idempotent (no-op kalau gak
    // running) jadi aman dipanggil.
    final detail =
        ref.read(boardDetailProvider(widget.orderId)).valueOrNull;
    if (detail == null ||
        detail.order.status != BiddingOrderMitra.statusSepakat) {
      ref.read(locationTrackingControllerProvider.notifier).stop();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh SEKALI saat app kembali ke foreground — bukan loop.
    final inForeground = state == AppLifecycleState.resumed;
    if (_appInForeground != inForeground) {
      _appInForeground = inForeground;
      _syncLocationTracking();
      if (inForeground) _pollOnce();
    }
  }

  /// Sync GPS sampling sesuai status order + app foreground. Sampling aktif
  /// kalau: app foreground + status order = sepakat. Status berubah / app
  /// background → stop. Controller idempotent: `start` ulang dengan uuid
  /// sama = noop. Kalau order_detail & tracking sama-sama mount untuk uuid
  /// yang sama, double `start` tidak bikin double sampler.
  ///
  /// KHUSUS Jastip multi-lokasi (kategori.tipeLokasi=='jastip' &&
  /// pickups.length>1): polling 5-detik TIDAK PERNAH jalan sama sekali —
  /// order ini pakai checkpoint on-demand ("Menuju Lokasi N", case-15)
  /// sebagai gantinya. Order lain (Ojek/Umum/Jastip 1-titik) TIDAK
  /// berubah. Lihat case-15-prompt-tracking-checkpoint-ganti-polling.md.
  void _syncLocationTracking() {
    if (!mounted) return;
    final detail =
        ref.read(boardDetailProvider(widget.orderId)).valueOrNull;
    final order = detail?.order;
    final isJastipMultiLokasi =
        order?.kategori.tipeLokasi == 'jastip' && (order?.pickups.length ?? 0) > 1;
    final shouldTrack = _appInForeground &&
        !isJastipMultiLokasi &&
        (order?.status == BiddingOrderMitra.statusSepakat);
    final notifier = ref.read(locationTrackingControllerProvider.notifier);
    if (shouldTrack) {
      notifier.start(widget.orderId);
    } else {
      notifier.stop();
    }
  }

  void _pollOnce() {
    if (!mounted) return;
    // Pakai invalidate() (bukan silentRefresh) — terbukti reliable trigger
    // build ulang dengan data terbaru. valueOrNull pattern di build
    // pertahankan no-flicker walau AsyncValue sempat ke loading.
    ref.invalidate(boardDetailProvider(widget.orderId));
  }

  /// Redirect sekali ke /tracking/{uuid} kalau order sudah sepakat dan
  /// tawaran saya tidak ditolak (heuristik winner yang sama dengan bottom
  /// panel PIN). pushReplacement — detail lama dicabut dari stack supaya
  /// tombol back dari tracking tidak balik ke halaman ini lagi.
  void _maybeRedirectToTracking(BoardDetailResult? detail) {
    if (_redirectedToTracking || detail == null) return;
    final order = detail.order;
    final notRejected = !(detail.myOffer?.isRejected ?? false);
    if (!(notRejected && order.isSepakat)) return;
    // Jastip: tracking_screen.dart tidak boleh tampil sama sekali sejak
    // sepakat (Case 22) — order_detail_screen ITU SENDIRI sudah punya
    // semua yang dibutuhkan (PIN verbal, pickup cards, dst). Kategori
    // lain (ojek/umum/kurir) tidak berubah, tetap redirect seperti biasa.
    if (order.kategori.tipeLokasi == 'jastip') return;
    _redirectedToTracking = true;
    // Jalur lain (Pusher/FCM) baru saja menavigasikan uuid ini → cukup
    // tandai, jangan tumpuk halaman tracking kedua.
    if (!SepakatNav.claim(widget.orderId)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.pushReplacement('/tracking/${widget.orderId}');
    });
  }

  @override
  Widget build(BuildContext context) {
    final detailAsync = ref.watch(boardDetailProvider(widget.orderId));

    // Re-sync GPS sampling saat status order berubah ke/dari sepakat
    // (mis. PIN sukses → selesai) — bukan terkait polling lagi.
    ref.listen<AsyncValue<BoardDetailResult>>(
      boardDetailProvider(widget.orderId),
      (prev, next) {
        final prevStatus = prev?.valueOrNull?.order.status;
        final nextStatus = next.valueOrNull?.order.status;
        if (prevStatus != nextStatus) _syncLocationTracking();
      },
    );

    // Snackbar 1x kalau permission lokasi ditolak. Controller set flag,
    // listener tampilin snackbar, lalu acknowledge biar flag reset.
    ref.listen<LocationTrackingState>(
      locationTrackingControllerProvider,
      (prev, next) {
        if (next.permissionDenied && !(prev?.permissionDenied ?? false)) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Aktifkan izin lokasi untuk berbagi posisi ke pelanggan.',
              ),
              backgroundColor: AppColors.warning,
              behavior: SnackBarBehavior.floating,
            ),
          );
          ref
              .read(locationTrackingControllerProvider.notifier)
              .acknowledgePermissionDenied();
        }
      },
    );

    // Pakai data TERAKHIR (valueOrNull) — body & bottom panel TIDAK
    // kolaps ke kosong saat refetch / invalidate. Loading & error
    // scaffold hanya muncul saat first load (belum pernah ada data).
    // Sama pola tracking_screen — fix untuk "tombol PIN ilang pas refetch".
    final detail = detailAsync.valueOrNull;

    // Order sepakat + saya pemenang → lempar ke tracking (gaya Gojek).
    // Latch SepakatNav cegah dobel dengan navigasi dari Pusher/FCM yang
    // mungkin baru saja jalan.
    _maybeRedirectToTracking(detail);

    final appBar = AppBar(
      title: const Text('Detail Order'),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_rounded),
        onPressed: () => context.pop(),
      ),
      actions: [
        IconButton(
          icon: const Icon(Icons.flag_outlined),
          tooltip: 'Laporkan',
          onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Order dilaporkan ke admin.')),
          ),
        ),
      ],
    );

    if (detail == null) {
      if (detailAsync.hasError) {
        final err = detailAsync.error;
        // 404 = order sudah tidak ada di board (expired / ditolak).
        // Jangan tampil error generic — fetch status final via my-offer-status.
        if (err is ApiException && err.isNotFound) {
          return _FinalStatusLoader(
            uuid: widget.orderId,
            appBar: appBar,
          );
        }
        return Scaffold(
          backgroundColor: AppColors.bgWash,
          appBar: appBar,
          body: _DetailError(
            message:
                err is ApiException ? err.message : 'Gagal memuat order.',
            onRetry: () =>
                ref.invalidate(boardDetailProvider(widget.orderId)),
          ),
        );
      }
      return Scaffold(
        backgroundColor: AppColors.bgWash,
        appBar: appBar,
        body: const Center(
          child: CircularProgressIndicator(color: AppColors.slate800),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: appBar,
      body: Stack(
        children: [
          // Peta full-screen di belakang sheet — dulu mini-map embedded di
          // dalam ListView, sekarang pola sama dengan tracking_screen.dart
          // (map full-screen + DraggableScrollableSheet draggable di depan)
          // supaya mitra bisa cek kondisi area lokasi secara leluasa.
          Positioned.fill(
            child: _DetailMap(order: detail.order),
          ),
          _DetailSheet(detail: detail),
          // Badge overlay "Lokasi dibagi" — muncul HANYA pas sampling aktif.
          // Watch s.isTracking saja biar re-render tipis. Posisi: pojok
          // kanan-atas body (di bawah AppBar — Scaffold.body coord system
          // mulai dari bawah AppBar, jadi top: 8 = 8px di bawah AppBar).
          Positioned(
            top: 8,
            right: 12,
            child: const _LocationBadge(),
          ),
        ],
      ),
      bottomNavigationBar:
          _BottomActionPanel(uuid: widget.orderId, detail: detail),
    );
  }
}

class _LocationBadge extends ConsumerWidget {
  const _LocationBadge();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isTracking = ref.watch(
      locationTrackingControllerProvider.select((s) => s.isTracking),
    );
    if (!isTracking) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.success,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.success.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: const [
          Icon(
            Icons.my_location_rounded,
            size: 14,
            color: Colors.white,
          ),
          SizedBox(width: 6),
          Text(
            'Lokasi dibagi',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: Colors.white,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

/// Titik penjemputan/belanja — sumber terpadu: field pickup (kategori
/// jastip dari form bidding) dulu, fallback koordinat toko (produk
/// jastip katalog). Null = kategori biasa tanpa pickup.
ll.LatLng? _pickupLatLngOf(BiddingOrderMitra order) {
  final pLat = order.pickupLat;
  final pLng = order.pickupLng;
  if (pLat != null && pLng != null) return ll.LatLng(pLat, pLng);
  final tLat = order.jastipToko?.lat;
  final tLng = order.jastipToko?.lng;
  if (tLat == null || tLng == null) return null;
  return ll.LatLng(tLat, tLng);
}

/// Peta full-screen di belakang `_DetailSheet` — 4 kondisi:
/// 1. Jastip multi-lokasi (`pickups.length > 1`) + koordinat pelanggan →
///    rute mitra → titik 1 → titik 2 → ... → pelanggan via
///    `RouteTrackingMap` (case-29, murni baru — sebelumnya tidak ada peta
///    sama sekali untuk kasus ini).
/// 2. Ada titik pickup tunggal (pickup field atau jastipToko) + koordinat
///    pelanggan (post-sepakat) → rute mitra → pickup → pelanggan via
///    `RouteTrackingMap`.
/// 3. Ada titik pickup saja (pre-sepakat: lokasi pelanggan masih disensor)
///    → peta titik penjemputan/belanja via `OrderLocationMap`.
/// 4. Tanpa pickup (kategori biasa) → peta pelanggan via `OrderLocationMap`
///    (null-safe: tidak render map apa pun pre-sepakat).
class _DetailMap extends StatelessWidget {
  final BiddingOrderMitra order;
  const _DetailMap({required this.order});

  @override
  Widget build(BuildContext context) {
    final hasPelanggan = order.lokasiLat != null && order.lokasiLng != null;
    final pelanggan =
        hasPelanggan ? ll.LatLng(order.lokasiLat!, order.lokasiLng!) : null;
    // Padding bawah kira-kira setinggi initialChildSize sheet (0.40) supaya
    // marker/FAB tidak ketutup.
    final bottomPad = MediaQuery.sizeOf(context).height * 0.40;
    final padding = EdgeInsets.only(bottom: bottomPad);

    // Titik pickup jastip TIDAK PERNAH disensor (server kirim ke semua
    // audience termasuk pre-sepakat, lihat BiddingPresenter §pickups).
    // Koordinat pelanggan JUGA sudah tidak disensor sejak 2 Agustus 2026
    // (PIN unik per order jadi pengaman utama) — tapi kalau kebetulan
    // null (order lama/data belum lengkap), rute tetap digambar antar
    // titik pickup saja, TIDAK menunggu pelanggan tersedia (case-34).
    final multiPickups = [...order.pickups]
      ..sort((a, b) => a.urutan.compareTo(b.urutan));
    if (multiPickups.length > 1) {
      return RouteTrackingMap(
        waypoints: [
          for (final p in multiPickups) ll.LatLng(p.lat, p.lng),
          ?pelanggan,
        ],
        labels: [
          for (final p in multiPickups) 'Titik ${p.urutan + 1}',
          if (pelanggan != null) 'Pelanggan',
        ],
        padding: padding,
      );
    }

    final pickup = _pickupLatLngOf(order);
    if (pickup != null) {
      // Rute pickup → pelanggan kalau koordinat pelanggan tersedia; kalau
      // belum, tetap tampilkan titik pickup saja (RouteTrackingMap null-safe
      // untuk 1 waypoint) — TIDAK menunggu pelanggan tersedia (case-34/case
      // polyline mitra 9 Agustus 2026).
      return RouteTrackingMap(
        waypoints: [pickup, ?pelanggan],
        labels: ['Penjemputan / Belanja', if (pelanggan != null) 'Pelanggan'],
        padding: padding,
      );
    }
    if (pelanggan != null) {
      return OrderLocationMap(
        pelanggan: gmaps.LatLng(pelanggan.latitude, pelanggan.longitude),
        padding: padding,
      );
    }
    return Container(color: AppColors.bgWash);
  }
}

/// Sheet draggable gaya Gojek (sama pola `tracking_screen.dart`) — isi =
/// seluruh konten `_DetailBody` (deskripsi, rincian, harga, rating
/// pelanggan). Logic di dalam `_DetailBody` tidak berubah, cuma dipindah
/// dari ListView(body) ke sini.
class _DetailSheet extends StatelessWidget {
  final BoardDetailResult detail;
  const _DetailSheet({required this.detail});

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.40,
      minChildSize: 0.24,
      maxChildSize: 0.86,
      builder: (context, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.12),
              blurRadius: 24,
              offset: const Offset(0, -6),
            ),
          ],
        ),
        child: _DetailBody(detail: detail, scrollController: scrollCtrl),
      ),
    );
  }
}

class _DetailBody extends ConsumerWidget {
  final BoardDetailResult detail;
  final ScrollController scrollController;
  const _DetailBody({required this.detail, required this.scrollController});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = detail.order;
    // Komisi backend dihitung dari harga_sepakat (hasil nego), BUKAN
    // harga_ajuan (tawaran awal sebelum nego) — lihat
    // BiddingService::confirmPin. Order yang belum sepakat (masih
    // mencari/nego) belum punya hargaSepakat, jadi fallback ke hargaAjuan
    // (perkiraan sebelum nego selesai).
    final hargaUntukKomisi = order.hargaSepakat ?? order.hargaAjuan;
    final komisi = (hargaUntukKomisi * 0.05).round();

    return ListView(
      controller: scrollController,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 120),
      children: [
        // Grabber — sama pola tracking_screen.dart.
        Center(
          child: Container(
            width: 44,
            height: 4.5,
            decoration: BoxDecoration(
              color: AppColors.slate200,
              borderRadius: BorderRadius.circular(100),
            ),
          ),
        ),
        const SizedBox(height: 14),
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.bgWash,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      order.kategori.nama,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.slate800,
                      ),
                    ),
                  ),
                  const Spacer(),
                  _StatusBadge(status: order.status),
                  // Timer timeout cuma relevan SELAMA order masih dicari
                  // mitra (mencari/nego). Begitu sepakat/berjalan/selesai,
                  // `timeout_at` cuma sisa timestamp lama — dulu tetap
                  // dirender dan bikin badge "Expired" nempel di sebelah
                  // "SEPAKAT" (membingungkan, seolah order bermasalah).
                  if (order.timeoutAt != null && order.isBiddable) ...[
                    const SizedBox(width: 6),
                    Row(
                      children: [
                        const Icon(
                          Icons.timer_outlined,
                          size: 14,
                          color: AppColors.warning,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          Formatters.agoOrCountdown(order.timeoutAt!),
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppColors.warning,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              const Text(
                'Deskripsi pekerjaan',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate400,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _descOf(order),
                style: const TextStyle(
                  fontSize: 15,
                  color: AppColors.slate800,
                  height: 1.5,
                ),
              ),
              // Jadwal pelaksanaan (kategori butuh_jadwal — travel/charter):
              // mitra harus tahu tanggal acara SEBELUM menawar.
              if (order.jadwalMulai != null) ...[
                const SizedBox(height: 14),
                const Text(
                  'Jadwal acara',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate400,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(
                      Icons.event_outlined,
                      size: 16,
                      color: AppColors.slate800,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      Formatters.tanggalWaktu(order.jadwalMulai!),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.slate800,
                      ),
                    ),
                  ],
                ),
              ],
              _rincianSection(order),
              _pickupItemsSection(context, ref, order),
              // Download nota PDF — tersedia setelah deal (sepakat/berjalan/
              // selesai). Rincian item nota diambil dari tabel rincian
              // pelanggan; tanpa rincian tetap jadi 1 baris deskripsi.
              if (const {
                BiddingOrderMitra.statusSepakat,
                BiddingOrderMitra.statusBerjalan,
                BiddingOrderMitra.statusSelesai,
              }.contains(order.status)) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        await exportOrderNotaPdf(order: order);
                      } catch (_) {
                        messenger.showSnackBar(
                          const SnackBar(
                            content:
                                Text('Gagal membuat PDF nota. Coba lagi.'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.picture_as_pdf_outlined,
                        size: 18, color: AppColors.gold),
                    label: const Text(
                      'Download Nota PDF',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.slate800,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.slate200),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
              // Rincian harga (jarak x tarif) — hanya relevan untuk kategori
              // 2-titik (ojek/jastip/kurir). alamatPickup != null adalah
              // sinyal client-side terbaik yang tersedia saat ini; kalaupun
              // meleset, backend balas 422 dan sheet menampilkan state netral.
              if (order.alamatPickup != null) ...[
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () => _AuditHargaSheet.show(context, order),
                    icon: const Icon(Icons.receipt_long_outlined,
                        size: 18, color: AppColors.gold),
                    label: const Text(
                      'Lihat Rincian Harga',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.slate800,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: AppColors.slate200),
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 16),
              _kv(
                Icons.location_on_outlined,
                'Area',
                order.alamatArea ?? '—',
              ),
              _kv(
                Icons.payments_outlined,
                'Metode bayar',
                order.metodeBayar ?? 'Cash',
              ),
              _kv(
                Icons.person_outline_rounded,
                'Pelanggan',
                order.pelanggan.nama,
              ),
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.navy.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: const [
                    Icon(
                      Icons.lock_outline_rounded,
                      size: 16,
                      color: AppColors.slate800,
                    ),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Nomor & lokasi lengkap muncul setelah pelanggan terima tawaranmu.',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppColors.slate600,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _Card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Rincian',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              const SizedBox(height: 12),
              _row(
                order.hargaSepakat != null
                    ? 'Harga sepakat'
                    : 'Harga ajuan pelanggan',
                Formatters.rupiah(hargaUntukKomisi),
                bold: true,
              ),
              const SizedBox(height: 6),
              _row(
                'Komisi Zasha (5%)',
                Formatters.rupiah(komisi),
                color: AppColors.goldDark,
              ),
              const Divider(height: 24, color: AppColors.slate200),
              _row(
                'Kamu terima',
                '${Formatters.rupiah(hargaUntukKomisi)} penuh',
                color: AppColors.success,
                bold: true,
              ),
              const SizedBox(height: 8),
              const Text(
                '*Komisi 5% dipotong dari SALDOMU, bukan dari bayaran pelanggan. Kamu terima budget penuh dari pelanggan.',
                style: TextStyle(
                  fontSize: 11,
                  color: AppColors.slate400,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _PelangganRatingCard(pelanggan: order.pelanggan),
      ],
    );
  }

  String _descOf(BiddingOrderMitra o) {
    final t = o.title?.trim();
    if (t != null && t.isNotEmpty) {
      final d = o.deskripsi?.trim();
      if (d != null && d.isNotEmpty) return '$t\n\n$d';
      return t;
    }
    return o.deskripsi?.trim() ?? '—';
  }

  /// Section "Rincian dari pelanggan" — breakdown item + nominal yang
  /// pelanggan isi via mode tabel saat posting order. AUTO-HIDE total kalau
  /// tidak ada data (return [SizedBox.shrink]).
  ///
  /// Shape kanonik backend: array of {keterangan: string, nominal: int}
  /// (migration add_title_and_rincian). Field di model bertipe `dynamic`
  /// jadi render defensif — lihat [_rincianContent].
  Widget _rincianSection(BiddingOrderMitra o) {
    final content = _rincianContent(o.rincian);
    if (content == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        const Text(
          'Rincian dari pelanggan',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: AppColors.slate400,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.bgWash,
            borderRadius: BorderRadius.circular(12),
          ),
          child: content,
        ),
      ],
    );
  }

  /// Bangun isi rincian secara DEFENSIF. Return null = tidak ada yang layak
  /// ditampilkan → caller auto-hide section.
  ///  - null / kosong / semua item kosong → null.
  ///  - List of objects → baris "{keterangan} — Rp {nominal}" + Total.
  ///  - String → paragraf bebas.
  ///  - format lain (Map / dll) → fallback JSON pretty / toString.
  Widget? _rincianContent(dynamic rincian) {
    if (rincian == null) return null;

    // Bentuk kanonik: array of {keterangan, nominal}.
    if (rincian is List) {
      final rows = <Widget>[];
      var total = 0;
      var anyNominal = false;
      for (final item in rincian) {
        if (item is Map) {
          final ket = (item['keterangan'] ?? '').toString().trim();
          final nominal = _asIntOrNull(item['nominal']);
          // Skip baris yang benar-benar kosong (no keterangan + no nominal).
          if (ket.isEmpty && (nominal == null || nominal == 0)) continue;
          if (nominal != null) {
            total += nominal;
            anyNominal = true;
          }
          rows.add(_row(
            ket.isEmpty ? '—' : ket,
            nominal != null ? Formatters.rupiah(nominal) : '—',
          ));
        } else {
          // Item bukan objek — tampilkan apa adanya (defensif).
          final s = item?.toString().trim() ?? '';
          if (s.isEmpty) continue;
          rows.add(_row(s, ''));
        }
      }
      if (rows.isEmpty) return null;

      final children = <Widget>[];
      for (var i = 0; i < rows.length; i++) {
        if (i > 0) children.add(const SizedBox(height: 6));
        children.add(rows[i]);
      }
      if (anyNominal) {
        children.add(const Divider(height: 20, color: AppColors.slate200));
        children.add(_row(
          'Total',
          Formatters.rupiah(total),
          color: AppColors.slate800,
          bold: true,
        ));
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    }

    // String bebas → paragraf.
    if (rincian is String) {
      final s = rincian.trim();
      if (s.isEmpty) return null;
      return Text(
        s,
        style: const TextStyle(
          fontSize: 13,
          color: AppColors.slate800,
          height: 1.5,
        ),
      );
    }

    // Format tak terduga (Map / lainnya) → fallback JSON pretty / toString.
    String fallback;
    try {
      fallback = const JsonEncoder.withIndent('  ').convert(rincian);
    } catch (_) {
      fallback = rincian.toString();
    }
    final s = fallback.trim();
    if (s.isEmpty) return null;
    return Text(
      s,
      style: const TextStyle(
        fontSize: 12,
        color: AppColors.slate600,
        height: 1.5,
      ),
    );
  }

  static int? _asIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  // ── Rincian item PER TITIK LOKASI (kategori Jastip form biasa, >1 titik
  // pickup) — beda dari _rincianSection() di atas (deskripsi/tabel GLOBAL
  // lama). Order dengan `pickups` kosong (order 1-titik lama, atau kategori
  // lain sama sekali) tidak render section ini sama sekali. Mitra bisa
  // koreksi harga_satuan tiap baris SETELAH sepakat/berjalan (tap ikon
  // pensil → dialog nominal baru → PATCH endpoint, lihat
  // MitraOrderApiController::updatePickupItemHarga di backend).
  Widget _pickupItemsSection(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra o,
  ) {
    if (o.pickups.isEmpty) return const SizedBox.shrink();
    final canEdit = o.isSepakat || o.isBerjalan;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        Text(
          'Rincian per lokasi (${o.pickups.length} titik)',
          style: const TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: AppColors.slate400,
          ),
        ),
        const SizedBox(height: 6),
        for (int i = 0; i < o.pickups.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _pickupItemCard(context, ref, o, o.pickups[i], i, canEdit,
              prevVisited: i == 0 || o.pickups[i - 1].isVisited,
              nextPickup: i + 1 < o.pickups.length ? o.pickups[i + 1] : null),
        ],
      ],
    );
  }

  Widget _pickupItemCard(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra o,
    OrderPickupRef pickup,
    int index,
    bool canEdit, {
    required bool prevVisited,
    required OrderPickupRef? nextPickup,
  }) {
    // Tombol check-in HANYA relevan untuk order multi-lokasi (>1 pickup)
    // yang sedang berjalan (§5 master spec) — order 1-titik/lama tetap
    // pakai SlideToConfirm existing, tidak ada tombol per-lokasi ini.
    // Sequential: cuma titik yang lokasi sebelumnya sudah visited (atau
    // titik pertama) yang boleh menampilkan aksi (case-20).
    final isCurrent = prevVisited;
    // Case-34: tombol per-lokasi muncul sejak status `sepakat` (bukan nunggu
    // `berjalan`) — swipe PIN pertama + sheet PIN yang dulu jadi gerbang
    // sepakat→berjalan SUDAH DIHAPUS (duplikat). Transisi itu sekarang
    // dipicu otomatis oleh aksi pertama di kartu ini (_ensureBerjalan).
    final isAktif = o.isSepakat || o.isBerjalan;
    final showCheckIn =
        o.pickups.length > 1 && isAktif && isCurrent && !pickup.isVisited;
    // "Menuju Lokasi N" — checkpoint on-demand (case-15), khusus Jastip
    // multi-lokasi, hanya untuk titik pertama sebelum check-in pertama.
    // Untuk titik ke-2 dst, checkpoint "menuju" dipicu lewat tombol gabungan
    // "Selesai Belanja & Menuju ..." di kartu titik SEBELUMNYA (case-20),
    // bukan tombol berdiri sendiri di sini lagi.
    final showMenuju = o.kategori.tipeLokasi == 'jastip' &&
        o.pickups.length > 1 &&
        isAktif &&
        index == 0 &&
        !pickup.isVisited;
    // Setelah check-in di titik yang bukan terakhir → 1 tombol gabungan
    // "Selesai Belanja & Menuju Lokasi N+1" (checkout + trigger menuju
    // titik berikutnya, reuse endpoint menujuPickup yang sudah ada).
    final showSelesaiBelanjaLanjut = o.kategori.tipeLokasi == 'jastip' &&
        o.pickups.length > 1 &&
        isAktif &&
        pickup.isVisited &&
        nextPickup != null;
    // Titik TERAKHIR: setelah check-in, tidak ada titik pickup berikutnya —
    // backend sudah auto-generate PIN handover & _BottomActionPanel
    // (PRIORITAS 1b) otomatis menampilkan "Konfirmasi Serah Terima".
    // Label ini murni UI penutup, TIDAK memanggil API (tidak ada endpoint
    // "menuju pelanggan" — lihat case-20 analisa).
    final showSelesaiBelanjaTerakhir = o.kategori.tipeLokasi == 'jastip' &&
        o.pickups.length > 1 &&
        isAktif &&
        pickup.isVisited &&
        nextPickup == null;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.bgWash,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 20,
                height: 20,
                margin: const EdgeInsets.only(top: 1),
                decoration: BoxDecoration(
                  color: pickup.isVisited ? AppColors.success : AppColors.navy,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: pickup.isVisited
                      ? const Icon(Icons.check_rounded,
                          size: 13, color: Colors.white)
                      : Text(
                          '${index + 1}',
                          style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  pickup.alamat,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                  ),
                ),
              ),
            ],
          ),
          if (pickup.items.isEmpty) ...[
            const SizedBox(height: 6),
            const Text(
              'Tidak ada rincian item untuk lokasi ini.',
              style: TextStyle(fontSize: 12, color: AppColors.slate400),
            ),
          ] else ...[
            const SizedBox(height: 8),
            for (int j = 0; j < pickup.items.length; j++) ...[
              if (j > 0) const SizedBox(height: 6),
              _pickupItemRow(context, ref, o, pickup.items[j], canEdit),
            ],
            const Divider(height: 18, color: AppColors.slate200),
            _row(
              'Total lokasi ini',
              Formatters.rupiah(pickup.totalItems),
              color: AppColors.slate800,
              bold: true,
            ),
          ],
          if (showMenuju) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _menujuPickup(context, ref, o, pickup),
                icon: const Icon(Icons.navigation_rounded, size: 16),
                label: Text('Menuju ${pickup.alamat}'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.navy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
          if (showCheckIn) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _checkInPickup(context, ref, o, pickup),
                icon: const Icon(Icons.my_location_rounded, size: 16),
                label: Text('Saya sudah di ${pickup.alamat}'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.navy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
          // Gabungan "Selesai Belanja & Menuju Lokasi N+1" (case-20) — 1 tap
          // menggantikan tombol "Menuju" berdiri sendiri di kartu berikutnya.
          if (showSelesaiBelanjaLanjut) ...[
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () =>
                    _menujuPickup(context, ref, o, nextPickup),
                icon: const Icon(Icons.navigation_rounded, size: 16),
                label: Text(
                    'Selesai Belanja & Menuju Lokasi ${index + 2}'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.navy,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
          // Titik terakhir setelah check-in — murni penutup UI, TIDAK ada
          // API call (tidak ada endpoint "menuju pelanggan"); panel bawah
          // sudah otomatis menampilkan "Konfirmasi Serah Terima" begitu
          // semua titik visited (lihat _BottomActionPanel PRIORITAS 1b).
          if (showSelesaiBelanjaTerakhir) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.success.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Center(
                child: Text(
                  'Selesai Belanja & Menuju Lokasi Pelanggan',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.success,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// "Menuju Lokasi N" (case-15) — ambil SATU GPS reading sesaat (bukan
  /// sampling terus) dan kirim ke checkpoint endpoint. Backend broadcast
  /// sekali ke pelanggan untuk re-center peta. Kalau GPS gagal (timeout/
  /// izin mati), tampilkan error — mitra bisa tap ulang manual, tidak ada
  /// retry otomatis.
  /// Jastip multi-lokasi: gerbang `sepakat → berjalan` (POTONG KOMISI 5%)
  /// TIDAK lagi lewat swipe "Saya sudah berada di titik lokasi" + sheet PIN
  /// di awal — dua layar itu duplikat dari rincian + tombol per-lokasi yang
  /// sudah ada di layar ini (keputusan user 9 Agustus 2026, case-34).
  ///
  /// Komisi sekarang dipotong di UJUNG kerjaan: saat mitra check-in di titik
  /// TERAKHIR (semua belanja beres). Itu juga syarat backend meng-generate
  /// PIN handover — `checkInPickup` cuma generate PIN kalau status sudah
  /// `berjalan` (MitraOrderApiController:612), jadi transisi ini WAJIB
  /// terjadi sebelum check-in terakhir dikirim, bukan sesudahnya.
  ///
  /// Sebelum titik terakhir, mitra kerja bebas tanpa saldo terpotong.
  ///
  /// Return `true` kalau order sudah/berhasil jadi `berjalan` — caller lanjut
  /// ke aksinya. `false` = gagal (mis. saldo kurang), caller batal.
  Future<bool> _ensureBerjalan(
    ScaffoldMessengerState messenger,
    WidgetRef ref,
    BiddingOrderMitra o,
  ) async {
    if (!o.isSepakat) return true;
    try {
      await ref.read(biddingMitraRepositoryProvider).confirmPinVerbal(o.uuid);
      ref.invalidate(boardDetailProvider(o.uuid));
      return true;
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return false;
    }
  }

  Future<void> _menujuPickup(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra o,
    OrderPickupRef pickup,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) {
        throw const LocationServiceDisabledException();
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        throw const PermissionDeniedException(
          'Izin lokasi ditolak.',
        );
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 5),
      );
      await ref.read(biddingMitraRepositoryProvider).menujuPickup(
            o.uuid,
            pickup.id,
            pos.latitude,
            pos.longitude,
          );
      messenger.showSnackBar(
        SnackBar(content: Text('Checkpoint "Menuju ${pickup.alamat}" terkirim.')),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Gagal ambil lokasi. Coba lagi.')),
      );
    }
  }

  /// Check-in self-report ("Saya sudah di [lokasi]") — no geofence,
  /// idempotent. Non-blocking: mitra tetap bisa lanjut ke lokasi lain /
  /// koreksi harga tanpa menunggu apa pun. Kalau ini titik TERAKHIR,
  /// backend auto-generate PIN handover kedua (bottom panel akan
  /// otomatis menampilkan tombol "Konfirmasi Serah Terima" begitu semua
  /// pickup.isVisited == true, lihat _BottomActionPanel).
  Future<void> _checkInPickup(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra o,
    OrderPickupRef pickup,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    // Check-in TERAKHIR (semua titik lain sudah visited) = kerjaan beres →
    // potong komisi + transisi ke `berjalan` DULU, supaya backend
    // meng-generate PIN handover saat check-in ini diproses dan tombol
    // "Konfirmasi Serah Terima" (tahap 5) langsung muncul.
    final isCheckInTerakhir =
        o.pickups.where((p) => !p.isVisited).length == 1 && !pickup.isVisited;
    if (isCheckInTerakhir && !await _ensureBerjalan(messenger, ref, o)) return;
    try {
      await ref
          .read(biddingMitraRepositoryProvider)
          .checkInPickup(o.uuid, pickup.id);
      ref.invalidate(boardDetailProvider(o.uuid));
      messenger.showSnackBar(
        SnackBar(content: Text('Check-in di "${pickup.alamat}" tercatat.')),
      );
    } on ApiException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _pickupItemRow(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra o,
    OrderPickupItemRef item,
    bool canEdit,
  ) {
    return Row(
      children: [
        Expanded(
          child: Text(
            '${item.namaItem} · ${item.qty}x',
            style: const TextStyle(fontSize: 13, color: AppColors.slate600),
          ),
        ),
        Text(
          Formatters.rupiah(item.subtotal),
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.slate800,
          ),
        ),
        if (canEdit) ...[
          const SizedBox(width: 4),
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: () => _editPickupItemHarga(context, ref, o, item),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(
                Icons.edit_outlined,
                size: 15,
                color: AppColors.gold,
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// Dialog koreksi harga satuan 1 item — "ternyata gorengan naik, maka
  /// harga saya naikkan". Overwrite langsung, tidak ada histori harga lama.
  Future<void> _editPickupItemHarga(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra o,
    OrderPickupItemRef item,
  ) async {
    final ctrl = TextEditingController(text: item.hargaSatuan.toString());
    final result = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Koreksi Harga — ${item.namaItem}'),
        content: TextField(
          controller: ctrl,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(
            prefixText: 'Rp ',
            labelText: 'Harga satuan baru',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Batal'),
          ),
          FilledButton(
            onPressed: () {
              final v = int.tryParse(ctrl.text.trim());
              Navigator.of(ctx).pop(v);
            },
            child: const Text('Simpan'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result == null || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(biddingMitraRepositoryProvider)
          .updatePickupItemHarga(o.uuid, item.id, result);
      if (!context.mounted) return;
      // Refetch full order — total per lokasi & total keseluruhan ikut
      // ke-update dari respons backend (dihitung on-the-fly server-side).
      ref.invalidate(boardDetailProvider(o.uuid));
      messenger.showSnackBar(
        const SnackBar(content: Text('Harga item diperbarui.')),
      );
    } on ApiException catch (e) {
      if (!context.mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Widget _kv(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: AppColors.slate400),
            const SizedBox(width: 8),
            SizedBox(
              width: 90,
              child: Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.slate600,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate800,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _row(String l, String v,
          {Color color = AppColors.slate800, bool bold = false}) =>
      Row(
        children: [
          Expanded(
            child: Text(
              l,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
              ),
            ),
          ),
          Text(
            v,
            style: TextStyle(
              fontSize: 14,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      );

}

class _PelangganRatingCard extends StatelessWidget {
  final OrderPelangganRef pelanggan;
  const _PelangganRatingCard({required this.pelanggan});

  @override
  Widget build(BuildContext context) {
    final avg = pelanggan.avgRating;
    final total = pelanggan.totalOrder ?? 0;

    final pelangganId = pelanggan.id;

    return _Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: pelangganId == null
            ? null
            : () => PelangganReviewSheet.show(
                  context,
                  pelangganId: pelangganId,
                  nama: pelanggan.nama,
                  ratingAvg: avg,
                  totalOrder: total,
                ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: AppColors.navy.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.person_rounded,
                size: 22,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    pelanggan.nama,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.slate800,
                    ),
                  ),
                  const SizedBox(height: 2),
                  if (avg != null)
                    Row(
                      children: [
                        const Icon(Icons.star_rounded,
                            size: 14, color: AppColors.gold),
                        const SizedBox(width: 4),
                        Text(
                          '$avg · $total order',
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.slate600,
                          ),
                        ),
                      ],
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.gold.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        'Pelanggan baru',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.goldDark,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (pelangganId != null)
              const Icon(
                Icons.chevron_right_rounded,
                size: 20,
                color: AppColors.slate400,
              ),
          ],
        ),
      ),
    );
  }
}

class _BottomActionPanel extends ConsumerWidget {
  final String uuid;
  final BoardDetailResult detail;
  const _BottomActionPanel({required this.uuid, required this.detail});

  Future<void> _telepon(BuildContext context, String? hp) async {
    if (hp == null || hp.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Nomor pelanggan belum tersedia.'),
      ));
      return;
    }
    final uri = Uri.parse('tel:$hp');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Tidak bisa membuka aplikasi telepon.'),
      ));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final order = detail.order;
    final myOffer = detail.myOffer;
    final hasAktif = detail.hasOrderAktif;

    // Pemenang? Status sepakat/berjalan/selesai DAN my_offer BUKAN rejected
    // (bisa null — backend audience mitra_active mungkin tidak kirim
    // my_offer untuk pemenang).
    //
    // NOTE: heuristik ini AMAN untuk skenario 1 mitra (development /
    // soft-launch awal). Untuk multi-mitra konkuren — perkuat dengan
    // flag eksplisit dari backend (mis. `body.is_winner` atau
    // `order.zasha_id == auth.id`). Keselamatan komisi tetap dijaga
    // backend di endpoint confirmPin (cek winner-ship server-side, 403
    // kalau bukan), jadi heuristik UI ini cuma soal UX yang benar.
    final notRejected = !(myOffer?.isRejected ?? false);
    final iAmWinner = notRejected &&
        (order.isSepakat || order.isBerjalan || order.isSelesai);

    // Jastip multi-lokasi: swipe "Saya sudah berada di titik lokasi" + sheet
    // "Konfirmasi PIN Pelanggan" DIHAPUS (case-34) — duplikat dari rincian +
    // tombol per-lokasi + PIN serah terima yang sudah ada di layar ini.
    // Order ini langsung ditangani PRIORITAS 1b di bawah, baik saat status
    // `sepakat` maupun `berjalan`.
    final isJastipMultiLokasi =
        order.kategori.tipeLokasi == 'jastip' && order.pickups.length > 1;

    // ── PRIORITAS 1 — Pemenang status sepakat → Konfirmasi PIN ───────────
    // WAJIB di atas case "MENUNGGU" supaya tombol PIN muncul walau
    // my_offer.status masih tercatat sebagai accepted di response.
    // Kategori lain (Ojek/Kurir/Umum) TIDAK BERUBAH — tetap lewat swipe ini.
    if (iAmWinner && order.isSepakat && !isJastipMultiLokasi) {
      return _bottomShell(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Action row [Chat] [Telepon] — sama persis layout matched_screen
            // pelanggan: Chat outlined kiri, Telepon elevated navy kanan.
            // Berdampingan dgn slider PIN, tidak menggantikan.
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    // order.id wajib > 0 untuk channel chat.
                    onPressed: (order.id ?? 0) > 0
                        ? () => context.push(
                              '/chat/${order.id}',
                              extra: {'pelangganNama': order.pelanggan.nama},
                            )
                        : null,
                    icon: const Icon(Icons.forum_outlined, size: 16),
                    label: const Text('Chat'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.slate800,
                      backgroundColor: AppColors.bgWash,
                      side: const BorderSide(color: AppColors.slate200),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _telepon(context, order.pelanggan.hp),
                    icon: const Icon(Icons.call, size: 16),
                    label: const Text('Telepon'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.navy,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            SlideToConfirm(
              label: 'Saya sudah berada di titik lokasi',
              // Jastip/Ojek/Kurir → PIN pertama 4-digit verbal-only (swipe,
              // case 14 + case 21 perluasan kurir). Kategori Umum → tetap
              // form input PIN 6-digit tervalidasi.
              onConfirmed: () => order.kategori.pinVerbalOnly
                  ? showPinVerbalConfirmSheet(
                      context,
                      uuid,
                      pin: order.pinVerbal,
                      order: order,
                    )
                  : showPinConfirmSheet(context, uuid),
            ),
          ],
        ),
      );
    }

    // ── PRIORITAS 1b — Pemenang, berjalan, MULTI-LOKASI (>1 pickup) ────────
    // Order Jastip multi-lokasi (§5-§6 master spec): PIN pertama sudah
    // dikonfirmasi (sepakat→berjalan, komisi terpotong), sekarang mitra
    // check-in tiap titik (checklist ada di body card _pickupItemsSection)
    // lalu konfirmasi PIN KEDUA (handover) setelah semua titik visited.
    // Order 1-titik/lama TIDAK PERNAH masuk cabang ini (pickups.length<=1
    // tidak pernah mencapai status berjalan lewat confirmPin — dan kalau
    // pun ada data lama nyasar ke sini, guard length>1 mencegahnya).
    if (iAmWinner && (order.isSepakat || order.isBerjalan) && order.pickups.length > 1) {
      final allVisited = order.pickups.every((p) => p.isVisited);
      return _bottomShell(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: (order.id ?? 0) > 0
                        ? () => context.push(
                              '/chat/${order.id}',
                              extra: {'pelangganNama': order.pelanggan.nama},
                            )
                        : null,
                    icon: const Icon(Icons.forum_outlined, size: 16),
                    label: const Text('Chat'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.slate800,
                      backgroundColor: AppColors.bgWash,
                      side: const BorderSide(color: AppColors.slate200),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _telepon(context, order.pelanggan.hp),
                    icon: const Icon(Icons.call, size: 16),
                    label: const Text('Telepon'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.navy,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (allVisited)
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => showHandoverPinConfirmSheet(
                    context,
                    uuid,
                    pinHandover: order.pinHandover,
                    order: order,
                  ),
                  icon: const Icon(Icons.pin_outlined, size: 18),
                  label: const Text('Konfirmasi Serah Terima'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.success,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: const [
                    Icon(Icons.info_outline_rounded,
                        size: 16, color: AppColors.warning),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Check-in semua titik lokasi dulu (lihat rincian di atas) sebelum serah terima ke pelanggan.',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    // ── PRIORITAS 2 — Pemenang status selesai → Beri Nilai / Sudah Dinilai ──
    // Alur baru (backend): PIN langsung SELESAI (tidak via berjalan).
    // State 'berjalan' kalau muncul (legacy / race) di-fold ke selesai
    // defensively biar UI gak fallback ke "tidak menerima tawaran".
    //
    // Auto-open rating sheet udah di-chain dari PIN sheet, tapi user
    // bisa skip / order udah selesai dari session lain → tetap kasih
    // tombol manual "Beri Nilai" di sini. Kalau sudah dinilai
    // (ratedOrdersProvider) → info read-only "Sudah kamu nilai".
    if (iAmWinner && (order.isSelesai || order.isBerjalan)) {
      final rated = ref.watch(ratedOrdersProvider).contains(uuid);
      if (rated) {
        return _bottomShell(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.success.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: const [
                Icon(Icons.star_rounded,
                    size: 18, color: AppColors.success),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Sudah kamu nilai. Terima kasih!',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.success,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      }
      return _bottomShell(
        child: SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: () => showRatingPelangganSheet(context, uuid),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.success,
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
            child: const Text(
              'Beri Nilai Pelanggan',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
            ),
          ),
        ),
      );
    }

    // ── Order sudah tidak biddable (sepakat tanpa winner, batal, expired) ──
    if (!order.isBiddable) {
      return _bottomShell(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.slate200,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.info_outline_rounded,
                  size: 18, color: AppColors.slate600),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Order ini sudah tidak menerima tawaran (status: ${order.status}).',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // ── Sudah pernah submit offer (status biddable) → read-only MENUNGGU ──
    if (myOffer != null) {
      return _bottomShell(child: _MyOfferPanel(offer: myOffer));
    }

    // Punya order aktif lain — block submit
    if (hasAktif) {
      return _bottomShell(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: AppColors.warning.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: const [
                  Icon(Icons.warning_amber_rounded,
                      size: 18, color: AppColors.warning),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Selesaikan order aktifmu dulu sebelum kirim tawaran baru.',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.warning,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.slate200,
                  disabledBackgroundColor: AppColors.slate200,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                ),
                child: const Text(
                  'Kirim Tawaran',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: AppColors.slate400,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Default: tombol kirim tawaran aktif
    return _bottomShell(
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: () => _openSheet(context, ref, order),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.success,
            padding: const EdgeInsets.symmetric(vertical: 16),
          ),
          child: const Text(
            'Kirim Tawaran',
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
          ),
        ),
      ),
    );
  }

  void _openSheet(
    BuildContext context,
    WidgetRef ref,
    BiddingOrderMitra order,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: _KirimTawaranSheet(
          uuid: uuid,
          defaultHarga: order.hargaAjuan,
          hargaMinimum: order.kategori.hargaMinimum,
        ),
      ),
    );
  }

  Widget _bottomShell({required Widget child}) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.06),
              blurRadius: 20,
              offset: const Offset(0, -4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

class _MyOfferPanel extends StatelessWidget {
  final OrderOfferMitra offer;
  const _MyOfferPanel({required this.offer});

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = _statusLook(offer.status);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    const Text(
                      'Tawaranmu',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.slate600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 9,
                          fontWeight: FontWeight.w900,
                          color: color,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  Formatters.rupiah(offer.hargaTawar),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  (String, Color, IconData) _statusLook(String status) {
    switch (status) {
      case OrderOfferMitra.statusAccepted:
        return ('DITERIMA', AppColors.success, Icons.check_circle_rounded);
      case OrderOfferMitra.statusRejected:
        return ('DITOLAK', AppColors.danger, Icons.cancel_rounded);
      default:
        return ('MENUNGGU', AppColors.warning, Icons.schedule_rounded);
    }
  }
}

class _KirimTawaranSheet extends ConsumerStatefulWidget {
  final String uuid;
  final int defaultHarga;
  final int hargaMinimum;

  const _KirimTawaranSheet({
    required this.uuid,
    required this.defaultHarga,
    required this.hargaMinimum,
  });

  @override
  ConsumerState<_KirimTawaranSheet> createState() => _KirimTawaranSheetState();
}

class _KirimTawaranSheetState extends ConsumerState<_KirimTawaranSheet> {
  static const int _step = 5000;
  static const int _max = 10000000;

  late int _harga;
  bool _submitting = false;
  String? _error;

  // Long-press auto-repeat
  bool _pressing = false;

  int get _hargaMin => widget.hargaMinimum > 0 ? widget.hargaMinimum : _step;

  @override
  void initState() {
    super.initState();
    // Harga awal = harga ajuan pelanggan, tapi minimal hargaMin
    _harga = widget.defaultHarga.clamp(_hargaMin, _max);
  }

  void _increment() {
    if (_submitting) return;
    setState(() {
      _harga = (_harga + _step).clamp(_hargaMin, _max);
      _error = null;
    });
  }

  void _decrement() {
    if (_submitting) return;
    if (_harga <= _hargaMin) return;
    setState(() {
      _harga = (_harga - _step).clamp(_hargaMin, _max);
      _error = null;
    });
  }

  Future<void> _startRepeat(void Function() action) async {
    _pressing = true;
    action();
    await Future.delayed(const Duration(milliseconds: 400));
    while (_pressing && mounted) {
      action();
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  void _stopRepeat() => _pressing = false;

  String? _validate() {
    if (_harga < _hargaMin) return 'Minimal ${Formatters.rupiah(_hargaMin)}';
    if (_harga > _max) return 'Maksimal ${Formatters.rupiah(_max)}';
    return null;
  }

  Future<void> _submit() async {
    final err = _validate();
    if (err != null) {
      setState(() => _error = err);
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    setState(() {
      _submitting = true;
      _error = null;
    });

    // Mode "dinamis": ambil GPS terkini → jarak ke pelanggan dihitung dari
    // posisi sekarang (jastip/kurir). Gagal/denied/timeout → null, backend
    // fallback ke alamat default mitra (mode "tetap").
    double? lat;
    double? lng;
    if (ref.read(lokasiModeProvider) == LokasiMode.dinamis) {
      final pos = await _tryCurrentPosition();
      lat = pos?.latitude;
      lng = pos?.longitude;
    }
    if (!mounted) return;

    try {
      await ref
          .read(biddingMitraRepositoryProvider)
          .submitOffer(widget.uuid, _harga, lat: lat, lng: lng);
      // Sheet bisa ketutup selama request → guard sebelum sentuh ref/UI.
      if (!mounted) return;
      // Refresh detail biar my_offer kebaca
      ref.invalidate(boardDetailProvider(widget.uuid));
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Tawaran terkirim, tunggu pelanggan pilih.'),
          backgroundColor: AppColors.success,
        ),
      );
    } on ApiException catch (e) {
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (_) {
      setState(() {
        _submitting = false;
        _error = 'Gagal mengirim tawaran. Coba lagi.';
      });
    }
  }

  /// Ambil posisi GPS sekali (mode dinamis). Null kalau service mati /
  /// permission ditolak / timeout — caller fallback ke alamat default.
  Future<Position?> _tryCurrentPosition() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return null;
      }
      return await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 8),
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: AppColors.slate200,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const Text(
            'Kirim Tawaran',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Default = harga ajuan pelanggan. Boleh kamu ubah.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.slate600,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          // ── Stepper harga ─────────────────────────────────────────────────
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // Tombol [-]
              GestureDetector(
                onTap: _harga <= _hargaMin ? null : _decrement,
                onLongPressStart: _harga <= _hargaMin
                    ? null
                    : (_) => _startRepeat(_decrement),
                onLongPressEnd: (_) => _stopRepeat(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _harga <= _hargaMin
                        ? AppColors.slate200
                        : AppColors.navy.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.remove_rounded,
                    size: 26,
                    color: _harga <= _hargaMin
                        ? AppColors.slate400
                        : AppColors.slate800,
                  ),
                ),
              ),
              const SizedBox(width: 16),
              // Angka harga di tengah
              Expanded(
                child: Column(
                  children: [
                    Text(
                      Formatters.rupiah(_harga),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.w900,
                        color: AppColors.slate800,
                      ),
                    ),
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 11,
                            color: AppColors.danger,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              // Tombol [+]
              GestureDetector(
                onTap: _harga >= _max ? null : _increment,
                onLongPressStart: _harga >= _max
                    ? null
                    : (_) => _startRepeat(_increment),
                onLongPressEnd: (_) => _stopRepeat(),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 120),
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: _harga >= _max
                        ? AppColors.slate200
                        : AppColors.navy,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.add_rounded,
                    size: 26,
                    color: _harga >= _max ? AppColors.slate400 : Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.bgWash,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 14, color: AppColors.slate600),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Min ${Formatters.rupiah(_hargaMin)} · Step ${Formatters.rupiah(_step)} · Maks ${Formatters.rupiah(_max)}',
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.slate600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _submitting ? null : () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    side: const BorderSide(color: AppColors.slate200),
                    foregroundColor: AppColors.slate600,
                  ),
                  child: const Text('Batal'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.success,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: _submitting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Kirim',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = _look();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w800,
          color: color,
          letterSpacing: 0.5,
        ),
      ),
    );
  }

  (String, Color) _look() {
    switch (status) {
      case BiddingOrderMitra.statusMencari:
        return ('MENCARI', AppColors.navy);
      case BiddingOrderMitra.statusNego:
        return ('NEGO', AppColors.goldDark);
      case BiddingOrderMitra.statusSepakat:
        return ('SEPAKAT', AppColors.success);
      case BiddingOrderMitra.statusBerjalan:
        return ('BERJALAN', AppColors.success);
      case BiddingOrderMitra.statusSelesai:
        return ('SELESAI', AppColors.slate600);
      case BiddingOrderMitra.statusBatal:
        return ('BATAL', AppColors.danger);
      case BiddingOrderMitra.statusExpired:
        return ('EXPIRED', AppColors.slate400);
      default:
        return (status.toUpperCase(), AppColors.slate600);
    }
  }
}

/// Fetch status final via my-offer-status (untuk order yang sudah 404 di board).
/// Tampil loading → lalu render pesan DITOLAK / KADALUARSA sesuai status.
class _FinalStatusLoader extends ConsumerWidget {
  final String uuid;
  final PreferredSizeWidget appBar;
  const _FinalStatusLoader({required this.uuid, required this.appBar});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final futureProvider = FutureProvider.autoDispose<({String label, String sub})>(
      (ref) async {
        final repo = ref.read(biddingMitraRepositoryProvider);
        final result = await repo.getMyOfferStatus(uuid);
        final isRejected = result.offerStatus == 'rejected';
        final isExpired = result.orderStatus == 'expired' ||
            result.orderStatus == 'kadaluarsa';
        if (isRejected) {
          return (label: 'Tawaran Ditolak', sub: 'Pelanggan memilih mitra lain.');
        } else if (isExpired) {
          return (label: 'Order Kadaluarsa', sub: 'Waktu tunggu order telah habis.');
        }
        return (
          label: 'Order Tidak Aktif',
          sub: 'Order ini sudah tidak tersedia.',
        );
      },
    );

    final async = ref.watch(futureProvider);
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: appBar,
      body: async.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppColors.slate800),
        ),
        error: (err, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 48, color: AppColors.slate600),
                const SizedBox(height: 16),
                const Text(
                  'Order tidak ditemukan',
                  style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.slate800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Order ini mungkin sudah expired atau tidak tersedia.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.slate600),
                ),
              ],
            ),
          ),
        ),
        data: (info) => Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    color: AppColors.slate200,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: const Icon(
                    Icons.do_not_disturb_alt_rounded,
                    size: 40,
                    color: AppColors.slate600,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  info.label,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  info.sub,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.slate600,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _DetailError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(24),
              ),
              child: const Icon(
                Icons.cloud_off_rounded,
                size: 40,
                color: AppColors.danger,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Gagal memuat order',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.navy,
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Sheet "Lihat Rincian Harga" — audit jarak x tarif untuk order kategori
/// 2-titik (ojek/jastip/kurir). Read-only, tidak menyentuh komisi/wallet.
/// Backend 422 = kategori order bukan salah satu dari tiga tipe itu →
/// ditampilkan sebagai state netral, bukan error merah.
class _AuditHargaSheet extends ConsumerStatefulWidget {
  final String orderUuid;

  const _AuditHargaSheet({required this.orderUuid});

  static void show(BuildContext context, BiddingOrderMitra order) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _AuditHargaSheet(orderUuid: order.uuid),
    );
  }

  @override
  ConsumerState<_AuditHargaSheet> createState() => _AuditHargaSheetState();
}

class _AuditHargaSheetState extends ConsumerState<_AuditHargaSheet> {
  bool _loading = true;
  bool _unavailable = false; // 422 — kategori bukan ojek/jastip/kurir
  String? _error;
  AuditHargaResult? _result;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final repo = ref.read(biddingMitraRepositoryProvider);
      final res = await repo.getAuditHarga(widget.orderUuid);
      if (!mounted) return;
      setState(() {
        _result = res;
        _loading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final isUnprocessable = e.statusCode == 422;
      setState(() {
        _loading = false;
        _unavailable = isUnprocessable;
        _error = isUnprocessable ? null : e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = 'Gagal memuat rincian harga.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 20),
                  decoration: BoxDecoration(
                    color: AppColors.slate200,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const Text(
                'Rincian Harga',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Jarak × tarif per km, dibulatkan jadi harga ajuan.',
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.slate600,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 18),
              _buildBody(),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_unavailable) {
      return _neutralState(
        icon: Icons.info_outline_rounded,
        text: 'Rincian harga tidak tersedia untuk kategori order ini.',
      );
    }
    if (_error != null) {
      return _neutralState(
        icon: Icons.cloud_off_rounded,
        text: _error!,
        color: AppColors.danger,
      );
    }

    final r = _result!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _kv(Icons.trip_origin, 'Jemput', r.jemputAlamat ?? '—'),
        _kv(Icons.location_on_outlined, 'Titik kedua', r.titikKeduaAlamat ?? '—'),
        const SizedBox(height: 8),
        const Divider(height: 1, color: AppColors.slate200),
        const SizedBox(height: 12),
        _row('Jarak', r.jarakKm != null ? '${r.jarakKm!.toStringAsFixed(2)} km' : '—'),
        const SizedBox(height: 6),
        _row('Tarif per km', r.tarifPerKm != null ? Formatters.rupiah(r.tarifPerKm!) : '—'),
        const Divider(height: 24, color: AppColors.slate200),
        _row('Harga ajuan', Formatters.rupiah(r.hargaAjuan.toDouble()), bold: true),
        if (r.hargaSepakat != null && r.hargaSepakat != r.hargaAjuan) ...[
          const SizedBox(height: 6),
          _row(
            'Harga sepakat (hasil nego)',
            Formatters.rupiah(r.hargaSepakat!.toDouble()),
            color: AppColors.success,
            bold: true,
          ),
        ],
        if (r.catatan != null && r.catatan!.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            r.catatan!,
            style: const TextStyle(
              fontSize: 11,
              color: AppColors.slate400,
              height: 1.5,
            ),
          ),
        ],
      ],
    );
  }

  Widget _neutralState({
    required IconData icon,
    required String text,
    Color color = AppColors.slate400,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 13, color: color, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  Widget _kv(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: AppColors.slate400),
            const SizedBox(width: 8),
            SizedBox(
              width: 80,
              child: Text(
                label,
                style: const TextStyle(fontSize: 12, color: AppColors.slate600),
              ),
            ),
            Expanded(
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate800,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _row(String l, String v,
          {Color color = AppColors.slate800, bool bold = false}) =>
      Row(
        children: [
          Expanded(
            child: Text(
              l,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                fontWeight: bold ? FontWeight.w700 : FontWeight.normal,
              ),
            ),
          ),
          Text(
            v,
            style: TextStyle(
              fontSize: 14,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: color,
            ),
          ),
        ],
      );
}

class _Card extends StatelessWidget {
  final Widget child;
  const _Card({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.slate200),
      ),
      child: child,
    );
  }
}
