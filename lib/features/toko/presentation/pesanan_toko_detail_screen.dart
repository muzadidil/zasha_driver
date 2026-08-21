import 'package:zasha_core/zasha_core.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';

import '../../../core/config/polling_config.dart';
import '../../../core/location/location_tracking_controller.dart';
import '../../order/presentation/widgets/order_action_sheets.dart';
import '../data/jastip_repository.dart';
import '../data/toko_settings_repository.dart';
import '../domain/jastip_order.dart';
import 'jastip_detail_provider.dart';
import 'pesanan_toko_screen.dart' show jastipStatusLook;
import 'widgets/jastip_nota_pdf.dart';
import 'widgets/jastip_pin_confirm_sheet.dart';

/// Detail pesanan toko (jastip) — state-based UI.
///
/// Status flow yang ditangani:
///  mencari  → tombol "Kirim Ongkir" (tawaran belum dikirim / ditolak)
///  nego     → indikator "Menunggu konfirmasi pelanggan…" (polling 15s + Pusher)
///  sepakat  → tombol "Proses Belanja" (transisi ke berjalan)
///  berjalan → SlideToConfirm → showJastipPinConfirmSheet (endpoint jastip
///             SENDIRI — beda dari showPinConfirmSheet bidding biasa)
///  selesai  → tombol "Beri Nilai Pelanggan" (REUSE RatingPelangganSheet)
///  batal / expired → tidak ada aksi (terminal)
///
/// Data live datang dari [jastipDetailProvider]. [order] dari `extra` dipakai
/// sebagai data awal selagi provider masih loading.
class PesananTokoDetailScreen extends ConsumerStatefulWidget {
  final String uuid;
  final JastipOrder? order;

  const PesananTokoDetailScreen({
    super.key,
    required this.uuid,
    required this.order,
  });

  // ── Status helpers (dipakai juga oleh State, tetap static) ───────────────

  static bool _isTerminal(String status) {
    final s = status.toLowerCase();
    return s.contains('batal') ||
        s.contains('expired') ||
        s.contains('tolak') ||
        s.contains('gagal');
  }

  static bool _canTawarOngkir(JastipOrder o) =>
      o.hargaSepakat == null &&
      (o.status.toLowerCase().contains('mencari') ||
          // Fallback: status kosong / tidak dikenal → tampilkan tombol.
          (!o.status.toLowerCase().contains('nego') &&
              !o.status.toLowerCase().contains('sepakat') &&
              !o.status.toLowerCase().contains('selesai') &&
              !o.status.toLowerCase().contains('berjalan') &&
              !_isTerminal(o.status)));

  @override
  ConsumerState<PesananTokoDetailScreen> createState() =>
      _PesananTokoDetailScreenState();
}

class _PesananTokoDetailScreenState
    extends ConsumerState<PesananTokoDetailScreen>
    with WidgetsBindingObserver {
  bool _appInForeground = true;

  static bool _isActiveTracking(String status) {
    final s = status.toLowerCase();
    return s == 'sepakat' || s == 'berjalan';
  }

  // Polling fallback — websocket (Reverb) bisa mati di shared hosting;
  // tanpa ini "Menunggu konfirmasi pelanggan" / status flip tidak pernah
  // update sampai user pull-to-refresh.
  Timer? _fallbackPoll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Refresh saat layar dibuka. Update instan via event Reverb
    // (OngkirSepakat/OngkirDitolak/OrderDibatalkan via PusherController),
    // PLUS polling fallback (interval dari PollingConfig — admin atur via
    // Filament) selama status belum terminal.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pollOnce();
      _syncLocationTracking();
    });
    _fallbackPoll = Timer.periodic(PollingConfig.interval, (_) {
      if (!mounted || !PollingConfig.pesananTokoEnabled || !_appInForeground) {
        return;
      }
      final order = ref.read(jastipDetailProvider(widget.uuid)).valueOrNull;
      if (order != null &&
          (PesananTokoDetailScreen._isTerminal(order.status) ||
              order.status.toLowerCase().contains('selesai'))) {
        return;
      }
      _pollOnce();
    });
  }

  @override
  void dispose() {
    _fallbackPoll?.cancel();
    // Stop GPS sampling pas leave screen — guard biar gak kill sampling
    // yang masih dibutuhkan screen lain untuk uuid sama (pola sama dgn
    // order_detail_screen.dart / tracking_screen.dart bidding).
    final order = ref.read(jastipDetailProvider(widget.uuid)).valueOrNull;
    if (order == null || !_isActiveTracking(order.status)) {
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
  /// kalau: app foreground + status sepakat/berjalan (mitra sedang aktif
  /// menuju toko lalu ke pelanggan). Sebelum ini, jastip TIDAK PERNAH
  /// sampling GPS sama sekali — marker "posisi kamu" di peta selalu kosong.
  void _syncLocationTracking() {
    if (!mounted) return;
    final order = ref.read(jastipDetailProvider(widget.uuid)).valueOrNull;
    final shouldTrack =
        _appInForeground && order != null && _isActiveTracking(order.status);
    final notifier = ref.read(locationTrackingControllerProvider.notifier);
    if (shouldTrack) {
      notifier.start(widget.uuid);
    } else {
      notifier.stop();
    }
  }

  void _pollOnce() {
    if (!mounted) return;
    // invalidate() (BUKAN silentRefresh()) — pola sama dgn
    // tracking_screen.dart bidding: silentRefresh() terbukti gagal update UI
    // di lapangan untuk provider family serupa, invalidate() maksa build()
    // ulang via jalur yang kebukti jalan. valueOrNull pattern di build()
    // tetap pertahankan no-flicker.
    ref.invalidate(jastipDetailProvider(widget.uuid));
  }

  Future<void> _exportPdf(JastipOrder order) async {
    final messenger = ScaffoldMessenger.of(context);
    String tokoNama = '';
    try {
      final profil = await ref.read(tokoSettingsRepositoryProvider).getTokoProfil();
      tokoNama = profil.namaToko;
    } catch (_) {
      // Nama toko opsional di nota — gagal ambil profil tidak boleh
      // menggagalkan export PDF-nya.
    }
    try {
      await exportJastipNotaPdf(order: order, tokoNama: tokoNama);
    } catch (_) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('Gagal membuat PDF nota. Coba lagi.')),
      );
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    // Provider live — pakai data awal dari extra selagi loading.
    final detailAsync = ref.watch(jastipDetailProvider(widget.uuid));
    final order = detailAsync.valueOrNull ?? widget.order;

    // Re-sync GPS sampling saat status order berubah (mis. sepakat → berjalan
    // via "Proses Belanja", atau berjalan → selesai via konfirmasi selesai).
    ref.listen<AsyncValue<JastipOrder>>(
      jastipDetailProvider(widget.uuid),
      (prev, next) {
        if (prev?.valueOrNull?.status != next.valueOrNull?.status) {
          _syncLocationTracking();
        }
      },
    );

    if (order == null) {
      final appBar = AppBar(
        title: const Text('Detail Pesanan'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      );
      // Masih loading & tidak ada data awal (cold deep-link).
      if (detailAsync.isLoading) {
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
        body: EmptyState(
          icon: Icons.receipt_long_outlined,
          title: 'Detail tidak tersedia',
          subtitle: 'Buka pesanan ini lewat daftar Pesanan Toko.',
          action: ElevatedButton.icon(
            onPressed: () => context.go('/toko/pesanan'),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.navy),
            icon: const Icon(Icons.storefront_rounded, size: 18),
            label: const Text('Buka Pesanan Toko'),
          ),
        ),
      );
    }

    // Semua status pakai gaya Gojek: peta full-screen + sheet geser (dulu
    // cuma dipakai status sepakat/berjalan lewat _buildListScaffold terpisah
    // untuk status lain — sekarang disatukan, _buildFullMap & _bottomBar
    // sudah generic/null-safe untuk semua status).
    return _buildTrackingScaffold(context, order);
  }

  // ── Tampilan gaya Gojek (map full-screen + sheet) ─────────────────────────

  Widget _buildTrackingScaffold(BuildContext context, JastipOrder order) {
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      body: Stack(
        children: [
          Positioned.fill(child: _buildFullMap(order)),
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            child: Material(
              color: Colors.white,
              shape: const CircleBorder(),
              elevation: 4,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () {
                  final r = GoRouter.of(context);
                  if (r.canPop()) {
                    r.pop();
                  } else {
                    r.go('/toko/pesanan');
                  }
                },
                child: const Padding(
                  padding: EdgeInsets.all(10),
                  child: Icon(
                    Icons.arrow_back_rounded,
                    color: AppColors.slate800,
                    size: 22,
                  ),
                ),
              ),
            ),
          ),
          _buildTrackingSheet(order),
        ],
      ),
      bottomNavigationBar: _bottomBar(context, ref, order),
    );
  }

  Widget _buildFullMap(JastipOrder order) {
    final mapBottomPad = MediaQuery.of(context).size.height * 0.40;

    // Case-28 — N titik jemput (1 toko bisa punya banyak warung). Kalau
    // backend belum mengirim `titik_jemput` (build lama), jatuh balik ke
    // anchor tunggal tokoLat/tokoLng seperti perilaku sebelumnya.
    final titik = order.titikJemput;
    if (titik.isNotEmpty && order.lat != null && order.lng != null) {
      return RouteTrackingMap(
        waypoints: [
          for (final t in titik) ll.LatLng(t.lat, t.lng),
          ll.LatLng(order.lat!, order.lng!),
        ],
        // Tiap titik jemput = bendera kotak-kotak, tujuan akhir = papan
        // FINISH (keputusan pemilik produk 22 Agustus 2026, case-28 §6b).
        gayaTitikJemput: GayaTitikJemput.bendera,
        labels: [
          for (final t in titik) t.label,
          'Pelanggan',
        ],
        padding: EdgeInsets.only(bottom: mapBottomPad),
      );
    }

    if (order.tokoLat == null ||
        order.tokoLng == null ||
        order.lat == null ||
        order.lng == null) {
      return Container(
        color: AppColors.slate200,
        alignment: Alignment.center,
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 24),
          child: Text(
            'Data lokasi toko/pelanggan tidak lengkap',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.slate800,
            ),
          ),
        ),
      );
    }
    return RouteTrackingMap(
      waypoints: [
        ll.LatLng(order.tokoLat!, order.tokoLng!),
        ll.LatLng(order.lat!, order.lng!),
      ],
      labels: const ['Toko', 'Pelanggan'],
      padding: EdgeInsets.only(bottom: mapBottomPad),
    );
  }

  Widget _buildTrackingSheet(JastipOrder order) {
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
        child: ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 24),
          children: [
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
            ..._infoCards(order),
          ],
        ),
      ),
    );
  }

  // ── Kartu info — dipakai baik di scroll biasa maupun di sheet tracking ────

  List<Widget> _infoCards(JastipOrder order) {
    return [
      // ── Peringatan lunak multi-order ────────────────────────────────
      // Kurir boleh membawa beberapa pesanan dari toko yang SAMA sekaligus
      // (tanpa batas — dia yang paling tahu kapasitas motornya). Banner ini
      // INFORMASI, bukan blokir: mengingatkan kurir berapa yang sedang
      // dipegang supaya tidak over-commit tanpa sadar.
      if (order.pesananDibawa > 1) ...[
        _MultiPesananBanner(jumlah: order.pesananDibawa),
        const SizedBox(height: 12),
      ],

      // ── Kartu info pesanan ──────────────────────────────────────────
      _Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _StatusBadge(status: order.status),
                const Spacer(),
                if (order.createdAt != null)
                  Text(
                    Formatters.agoFrom(order.createdAt!),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.slate400,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            _kv(Icons.person_outline_rounded, 'Pelanggan',
                order.pelanggan.nama.isEmpty ? '—' : order.pelanggan.nama),
            _kv(
              Icons.location_on_outlined,
              'Alamat antar',
              (order.alamatAntar ?? '').trim().isEmpty
                  ? '—'
                  : order.alamatAntar!,
            ),
            _kv(
              Icons.payments_outlined,
              'Metode bayar',
              (order.metodeBayar ?? '').trim().isEmpty
                  ? 'Cash'
                  : order.metodeBayar!,
            ),
            if (order.timeoutAt != null)
              _kv(Icons.timer_outlined, 'Batas waktu',
                  Formatters.tanggalWaktu(order.timeoutAt!)),
            if ((order.catatan ?? '').trim().isNotEmpty) ...[
              const SizedBox(height: 6),
              const Text(
                'Catatan pelanggan',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate400,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.bgWash,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  order.catatan!,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.slate800,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),

      // ── Kartu daftar item — accordion nota (klik utk buka/tutup) ─────
      _ItemPesananCard(order: order, onExportPdf: () => _exportPdf(order)),
      const SizedBox(height: 12),

      // ── Kartu ringkasan harga ───────────────────────────────────────
      _Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Ringkasan',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 12),
            _row('Estimasi ongkir pelanggan',
                Formatters.rupiah(order.hargaAjuan)),
            if (order.hargaSepakat != null) ...[
              const Divider(height: 24, color: AppColors.slate200),
              _row(
                'Harga sepakat',
                Formatters.rupiah(order.hargaSepakat!),
                color: AppColors.success,
                bold: true,
              ),
            ],
          ],
        ),
      ),
    ];
  }

  // ── Bottom bar state-based ────────────────────────────────────────────────

  Widget? _bottomBar(BuildContext context, WidgetRef ref, JastipOrder order) {
    final s = order.status.toLowerCase();

    // ── BERJALAN: geser + konfirmasi selesai (mitra sudah belanja, antar
    // ke pelanggan). TANPA PIN — cukup tap konfirmasi manual (Gojek-style).
    if (s == 'berjalan') {
      // Case 26: ada ajuan harga yang masih pending (belum direspons
      // pelanggan) → JANGAN tampilkan slider selesai dulu. Guard UI ini
      // cuma UX — jaminan sesungguhnya ada di server (confirmPin() 422).
      final jumlahPending =
          order.items.where((it) => it.ajuanMasihPending).length;

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _KontakPelangganButtons(order: order),
              const SizedBox(height: 12),
              if (jumlahPending > 0)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                      vertical: 14, horizontal: 16),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: AppColors.warning.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    'Menunggu $jumlahPending item dikonfirmasi pelanggan '
                    'sebelum bisa diselesaikan.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.slate800,
                    ),
                  ),
                )
              else
                SlideToConfirm(
                  label: 'Saya sudah berada di titik lokasi',
                  // JANGAN pakai showPinConfirmSheet (bidding) — endpoint
                  // beda, guard backend bidding wajib status 'sepakat' dan
                  // akan SELALU menolak order jastip yang sudah 'berjalan'.
                  onConfirmed: () =>
                      showJastipPinConfirmSheet(context, widget.uuid),
                ),
            ],
          ),
        ),
      );
    }

    // ── SELESAI: beri nilai (REUSE RatingPelangganSheet) ─────────────────────
    if (s.contains('selesai')) {
      final rated = ref.watch(ratedOrdersProvider).contains(widget.uuid);
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: rated
              ? Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.check_circle_outline_rounded,
                          color: AppColors.success, size: 18),
                      SizedBox(width: 8),
                      Text(
                        'Sudah kamu nilai',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.success,
                        ),
                      ),
                    ],
                  ),
                )
              : ElevatedButton.icon(
                  icon: const Icon(Icons.star_rounded, size: 20),
                  label: const Text(
                    'Beri Nilai Pelanggan',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.gold,
                    foregroundColor: Colors.white,
                    minimumSize: const Size.fromHeight(48),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: () =>
                      showRatingPelangganSheet(context, widget.uuid),
                ),
        ),
      );
    }

    // ── NEGO: indikator menunggu ───────────────────────────────────────────
    // Dua kondisi BEDA yang sebelumnya dobel-pakai 1 pesan sama (bug-2
    // rekomendasi #4, 18 Agustus 2026) — MENYESATKAN karena pesan lama
    // ("menunggu konfirmasi PELANGGAN") tetap tampil padahal pelanggan
    // SUDAH konfirmasi ongkir; yang sebenarnya ditunggu adalah KURIR
    // relay (order dilempar karena toko sedang sibuk). Status ini juga
    // TIDAK akan pernah lanjut ke "Diambil" — order relay loncat
    // langsung ke `sepakat` begitu ada kurir yang tap "Ambil", bukan
    // via status `diambil` (legacy FCFS, tidak dipakai alur produk ini).
    if (s.contains('nego')) {
      final menungguKurir = order.menungguKurir;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.navy.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: AppColors.navy.withValues(alpha: 0.15)),
            ),
            child: Row(
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppColors.slate800,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    menungguKurir
                        ? 'Menunggu kurir mengambil pesanan…'
                        : 'Menunggu konfirmasi pelanggan…',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.slate800,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    // ── TERMINAL: batal / expired ─────────────────────────────────────────
    if (PesananTokoDetailScreen._isTerminal(order.status)) return null;

    // ── SEPAKAT + pemilik toko + diantar kurir lain: Serahkan Barang ───────
    // Barang masih di toko. Kurir tidak bisa jalan sampai tombol ini ditekan
    // (backend memblokir proses-belanja-nya), jadi ini gate serah-terima
    // sekaligus pengakuan bahwa talangan sudah diterima.
    if (s.contains('sepakat') && order.perluSerahkanBarang && !order.sayaKurir) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: _SerahkanBarangButton(order: order, uuid: widget.uuid),
        ),
      );
    }

    // ── SEPAKAT: Proses Belanja (mitra pergi ke toko, belanja item) ────────
    if (s.contains('sepakat')) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _KontakPelangganButtons(order: order),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                icon: const Icon(Icons.shopping_cart_rounded, size: 20),
                label: Text(
                  // Kurir tidak belanja — barangnya sudah jadi di toko, dia
                  // menjemput. Label disamakan dengan yang dia lakukan.
                  order.sayaKurir ? 'Mulai Antar' : 'Proses Belanja',
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w700),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.success,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(48),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () async {
                  final container =
                      ProviderScope.containerOf(context, listen: false);
                  final messenger = ScaffoldMessenger.of(context);
                  // Optimistic: langsung ke berjalan, revert kalau gagal.
                  container
                      .read(jastipDetailProvider(widget.uuid).notifier)
                      .applyStatus('berjalan');
                  try {
                    await container
                        .read(jastipRepositoryProvider)
                        .prosesBelanja(widget.uuid);
                  } catch (_) {
                    container
                        .read(jastipDetailProvider(widget.uuid).notifier)
                        .applyStatus('sepakat');
                    messenger.showSnackBar(
                      const SnackBar(
                        content: Text('Gagal memulai proses belanja. Coba lagi.'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
              ),
            ],
          ),
        ),
      );
    }

    // ── MENCARI (default): Kirim Ongkir ───────────────────────────────────
    if (PesananTokoDetailScreen._canTawarOngkir(order)) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: ElevatedButton.icon(
            icon: const Icon(Icons.local_shipping_outlined, size: 20),
            label: const Text(
              'Kirim Ongkir',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.navy,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              backgroundColor: AppColors.surface,
              shape: const RoundedRectangleBorder(
                borderRadius:
                    BorderRadius.vertical(top: Radius.circular(24)),
              ),
              builder: (_) => _KirimOngkirSheet(
                uuid: order.uuid,
                hargaAjuan: order.hargaAjuan,
                totalProduk: order.totalProduk,
                pelangganLat: order.lat,
                pelangganLng: order.lng,
              ),
            ),
          ),
        ),
      );
    }

    return null;
  }

  // ── Layout helpers ────────────────────────────────────────────────────────

  static Widget _kv(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: AppColors.slate400),
            const SizedBox(width: 8),
            SizedBox(
              width: 92,
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.slate600)),
            ),
            Expanded(
              child: Text(value,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.slate800)),
            ),
          ],
        ),
      );

  static Widget _row(String l, String v,
          {Color color = AppColors.slate800, bool bold = false}) =>
      Row(
        children: [
          Expanded(
            child: Text(l,
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.slate600,
                    fontWeight:
                        bold ? FontWeight.w700 : FontWeight.normal)),
          ),
          Text(v,
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
                  color: color)),
        ],
      );
}

// Tombol Chat & Telepon ke PELANGGAN — pola SAMA dengan _KontakMitraButtons
// di sisi pelanggan (zasha_mobile/jastip_order_screen.dart), supaya
// konsisten. Data (order.pelanggan.hp, order.id) sudah tersedia di response
// API jastip mitra. Route chat MITRA beda dari pelanggan: '/chat/{id}'
// (bukan '/orders/{id}/chat') — JANGAN tertukar.
/// Tombol pemilik toko menyerahkan barang ke kurir + mengakui talangan.
///
/// Uang talangan berpindah CASH di luar app — tombol ini cuma pencatatan,
/// jadi konfirmasinya menyebut nominal secara eksplisit supaya pemilik toko
/// tidak menekan sebelum uangnya benar-benar diterima.
class _SerahkanBarangButton extends ConsumerStatefulWidget {
  const _SerahkanBarangButton({required this.order, required this.uuid});
  final JastipOrder order;
  final String uuid;

  @override
  ConsumerState<_SerahkanBarangButton> createState() =>
      _SerahkanBarangButtonState();
}

class _SerahkanBarangButtonState extends ConsumerState<_SerahkanBarangButton> {
  bool _loading = false;

  Future<void> _serahkan() async {
    final o = widget.order;
    final talangan = o.talanganKurir ?? 0;

    final setuju = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Serahkan barang ke kurir?'),
        content: Text(
          'Pastikan kamu sudah menerima uang tunai '
          '${Formatters.rupiah(talangan)} dari ${o.kurir?.nama ?? 'kurir'} '
          'sebelum menyerahkan barang.\n\n'
          'Setelah ini kurir baru bisa mulai mengantar.',
        ),
        actions: [
          TextButton(
            onPressed: () => ctx.pop(false),
            child: const Text('Belum'),
          ),
          FilledButton(
            onPressed: () => ctx.pop(true),
            child: const Text('Sudah, serahkan'),
          ),
        ],
      ),
    );
    // showDialog di atas adalah async gap — context bisa sudah mati.
    if (setuju != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _loading = true);
    try {
      await ref.read(jastipRepositoryProvider).serahkanBarang(widget.uuid);
      if (!mounted) return;
      ref.invalidate(jastipOrdersProvider(null));
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Barang diserahkan. Kurir sudah bisa mengantar.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text(e.message), behavior: SnackBarBehavior.floating),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final talangan = widget.order.talanganKurir ?? 0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.warningSoft,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              const Icon(Icons.payments_outlined,
                  size: 20, color: AppColors.warning),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Terima talangan ${Formatters.rupiah(talangan)} dari '
                  '${widget.order.kurir?.nama ?? 'kurir'} sebelum barang '
                  'diserahkan.',
                  style: const TextStyle(
                      fontSize: 12, color: AppColors.slate800),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        ElevatedButton.icon(
          icon: const Icon(Icons.handshake_outlined, size: 20),
          label: Text(
            _loading ? 'Memproses…' : 'Serahkan Barang ke Kurir',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.navy,
            foregroundColor: Colors.white,
            minimumSize: const Size.fromHeight(48),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          onPressed: _loading ? null : _serahkan,
        ),
      ],
    );
  }
}

class _KontakPelangganButtons extends StatelessWidget {
  final JastipOrder order;
  const _KontakPelangganButtons({required this.order});

  Future<void> _telepon(BuildContext context) async {
    final hp = order.pelanggan.hp;
    if (hp == null || hp.trim().isEmpty) {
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
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            // Chat in-app mitra: route '/chat/{id}' (int PK order). order.id
            // wajib > 0; kalau 0 (backend lama belum kirim) tombol disable.
            onPressed: order.id > 0
                ? () => context.push(
                      '/chat/${order.id}',
                      extra: {
                        'pelangganNama': order.pelanggan.nama,
                      },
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
            onPressed: () => _telepon(context),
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
    );
  }
}

// ── Bottom-sheet tawaran ongkir ─────────────────────────────────────────────

class _KirimOngkirSheet extends ConsumerStatefulWidget {
  final String uuid;
  final int hargaAjuan;
  final int totalProduk;
  final double? pelangganLat;
  final double? pelangganLng;

  const _KirimOngkirSheet({
    required this.uuid,
    required this.hargaAjuan,
    required this.totalProduk,
    this.pelangganLat,
    this.pelangganLng,
  });

  @override
  ConsumerState<_KirimOngkirSheet> createState() => _KirimOngkirSheetState();
}

class _KirimOngkirSheetState extends ConsumerState<_KirimOngkirSheet> {
  static const int _minOngkir = 1000;
  static const int _step = 1000;

  late int _ongkir;
  bool _submitting = false;
  bool _gpsLoading = false;
  double? _lat;
  double? _lng;
  String? _error;

  @override
  void initState() {
    super.initState();
    _ongkir = widget.hargaAjuan > 0 ? widget.hargaAjuan : _minOngkir;
    // Auto-fetch GPS begitu sheet dibuka — mitra tidak perlu tap tombol
    // manual dulu supaya origin ongkir & preview peta langsung terisi.
    _ambilGps();
  }

  Future<void> _ambilGps() async {
    setState(() {
      _gpsLoading = true;
      _error = null;
    });
    try {
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.deniedForever ||
          perm == LocationPermission.denied) {
        if (!mounted) return;
        setState(() {
          _gpsLoading = false;
          _error = 'Izin lokasi ditolak.';
        });
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (!mounted) return;
      setState(() {
        _lat = pos.latitude;
        _lng = pos.longitude;
        _gpsLoading = false;
      });

    } catch (_) {
      if (!mounted) return;
      setState(() {
        _gpsLoading = false;
        _error = 'Gagal mengambil lokasi GPS.';
      });
    }
  }

  Future<void> _submit() async {
    final raw = _ongkir;
    if (raw < _minOngkir) {
      setState(() => _error = 'Ongkir minimal Rp 1.000.');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });

    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    try {
      await ref.read(jastipRepositoryProvider).submitOngkir(
            widget.uuid,
            raw,
            lat: _lat,
            lng: _lng,
          );

      // Refresh list + update status detail ke 'nego' tanpa API call ulang.
      container.invalidate(jastipOrdersProvider(null));
      try {
        container
            .read(jastipDetailProvider(widget.uuid).notifier)
            .applyStatus('nego');
      } catch (_) {}

      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Tawaran ongkir terkirim. Menunggu konfirmasi pelanggan.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = e.message;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = 'Terjadi kesalahan, coba lagi.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: AppColors.slate200,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text(
            'Kirim Tawaran Ongkir',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 16),

          // Ringkasan read-only
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: AppColors.bgWash,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Column(
              children: [
                _refRow('Total produk', Formatters.rupiah(widget.totalProduk)),
                const SizedBox(height: 6),
                _refRow('Estimasi pelanggan',
                    Formatters.rupiah(widget.hargaAjuan)),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Stepper +/− ganti TextField manual
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: AppColors.slate200),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                // Tombol −
                _StepperButton(
                  icon: Icons.remove_rounded,
                  onTap: _ongkir > _minOngkir
                      ? () => setState(
                            () => _ongkir = (_ongkir - _step).clamp(_minOngkir, 999999999),
                          )
                      : null,
                ),
                // Nominal (read-only)
                Expanded(
                  child: Text(
                    Formatters.rupiah(_ongkir),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                ),
                // Tombol +
                _StepperButton(
                  icon: Icons.add_rounded,
                  onTap: () => setState(() => _ongkir += _step),
                ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Min Rp ${Formatters.rupiah(_minOngkir).replaceFirst("Rp ", "")}  · ketuk +/− per Rp ${Formatters.rupiah(_step).replaceFirst("Rp ", "")}',
            style: const TextStyle(fontSize: 11, color: AppColors.slate400),
          ),
          const SizedBox(height: 12),

          OutlinedButton.icon(
            onPressed: _gpsLoading ? null : _ambilGps,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.slate800,
              side: const BorderSide(color: AppColors.slate800),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              minimumSize: const Size.fromHeight(44),
            ),
            icon: _gpsLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AppColors.slate800),
                  )
                : Icon(
                    _lat != null
                        ? Icons.gps_fixed_rounded
                        : Icons.gps_not_fixed_rounded,
                    size: 18,
                  ),
            label: Text(
              _lat != null
                  ? 'GPS aktif (${_lat!.toStringAsFixed(4)}, ${_lng!.toStringAsFixed(4)})'
                  : 'Pakai Lokasi GPS Sekarang',
            ),
          ),

          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!,
                style:
                    const TextStyle(fontSize: 12, color: Colors.red)),
          ],

          const SizedBox(height: 16),

          ElevatedButton(
            onPressed: _submitting ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.navy,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
            child: _submitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white),
                  )
                : const Text(
                    'Kirim Ongkir',
                    style: TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w700),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _refRow(String label, String value) => Row(
        children: [
          Expanded(
            child: Text(label,
                style: const TextStyle(
                    fontSize: 12, color: AppColors.slate600)),
          ),
          Text(value,
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate800)),
        ],
      );
}

// ── Widget helpers ──────────────────────────────────────────────────────────

class _StepperButton extends StatelessWidget {
  final IconData icon;
  final VoidCallback? onTap;
  const _StepperButton({required this.icon, this.onTap});

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          child: Icon(
            icon,
            size: 22,
            color: enabled ? AppColors.navy : AppColors.slate200,
          ),
        ),
      ),
    );
  }
}

// ── Preview peta kecil di _KirimOngkirSheet: pin mitra (GPS live) + pin
// pelanggan (tujuan antar), plus estimasi jarak. Sederhana — tanpa rute/
// tracking, beda dari RouteTrackingMap yang dipakai saat status berjalan.
// Marker digambar programmatic (pola sama dengan createStoreMarker di
// route_marker_icons.dart, versi ringkas).
// ── Kartu "Item pesanan" gaya nota — accordion, klik header utk buka/tutup.
// Tiap item (termasuk produk sama dengan kombinasi varian/topping beda)
// tetap ditampilkan sebagai baris terpisah — _ItemRow sudah handle itu
// (order.items dari backend memang 1 baris per kombinasi item+varian).
// Total ditampilkan di baris paling bawah saat accordion terbuka.
class _ItemPesananCard extends StatefulWidget {
  final JastipOrder order;
  final VoidCallback? onExportPdf;
  const _ItemPesananCard({required this.order, this.onExportPdf});

  @override
  State<_ItemPesananCard> createState() => _ItemPesananCardState();
}

class _ItemPesananCardState extends State<_ItemPesananCard> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final order = widget.order;
    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  borderRadius: BorderRadius.circular(12),
                  child: Row(
                    children: [
                      const Text(
                        'Rincian Pesanan',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.slate800,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${order.totalQty} item',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: AppColors.slate600,
                        ),
                      ),
                      const SizedBox(width: 4),
                      AnimatedRotation(
                        turns: _expanded ? 0.5 : 0,
                        duration: const Duration(milliseconds: 200),
                        child: const Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: AppColors.slate400,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (widget.onExportPdf != null)
                IconButton(
                  onPressed: widget.onExportPdf,
                  tooltip: 'Export PDF Nota',
                  icon: const Icon(
                    Icons.picture_as_pdf_outlined,
                    color: AppColors.gold,
                    size: 20,
                  ),
                  visualDensity: VisualDensity.compact,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                ),
            ],
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: order.items.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'Tidak ada rincian item.',
                        style: TextStyle(fontSize: 13, color: AppColors.slate600),
                      ),
                    )
                  : _NotaList(order: order),
            ),
            crossFadeState:
                _expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
            sizeCurve: Curves.easeInOut,
          ),
          // Case-19 — koreksi harga saat belanja. Cuma tampil saat order
          // masih bisa dikoreksi (sepakat/berjalan), sama seperti guard
          // backend ajukanHargaItem().
          if (order.status == 'sepakat' || order.status == 'berjalan') ...[
            // Case-28 — daftar titik warung + tandai kunjungan. Ditaruh
            // SEBELUM koreksi harga: kurir butuh tahu "harus ke mana saja"
            // lebih dulu, baru urusan harga per item di tiap titik.
            _TitikJemputSection(order: order),
            _KoreksiHargaSection(order: order),
          ],
        ],
      ),
    );
  }
}

/// Case-28 — daftar titik warung yang harus disinggahi kurir, gaya timeline.
///
/// Mekanika meniru check-in Jastip Custom yang sudah terbukti jalan
/// (berurutan: titik berikutnya baru bisa ditandai setelah yang sebelumnya
/// selesai), TAPI tampilannya sengaja dibikin lebih baik — Jastip Custom
/// memakai kotak polos berjejer tanpa garis penghubung, sulit dibaca
/// sekilas saat kurir sedang di jalan.
class _TitikJemputSection extends ConsumerStatefulWidget {
  final JastipOrder order;
  const _TitikJemputSection({required this.order});

  @override
  ConsumerState<_TitikJemputSection> createState() =>
      _TitikJemputSectionState();
}

class _TitikJemputSectionState extends ConsumerState<_TitikJemputSection> {
  String? _submittingKunci;

  Future<void> _tandaiMampir(JastipTitikJemput titik) async {
    setState(() => _submittingKunci = titik.kunci);
    try {
      await ref
          .read(jastipRepositoryProvider)
          .kunjungiTitik(widget.order.uuid, titik.kunci);
      if (!mounted) return;
      await ref
          .read(jastipDetailProvider(widget.order.uuid).notifier)
          .silentRefresh();
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _submittingKunci = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final titik = widget.order.titikJemput;
    // 1 titik = order warung tunggal, tidak perlu daftar kunjungan sama
    // sekali (sama seperti Jastip Custom yang cuma aktif kalau >1 titik).
    if (titik.length < 2) return const SizedBox.shrink();

    final sudah = titik.where((t) => t.sudahMampir).length;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 24, color: AppColors.slate200),
          Row(
            children: [
              const Icon(Icons.route_rounded, size: 18, color: AppColors.navy),
              const SizedBox(width: 8),
              const Text(
                'Titik Belanja',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: sudah == titik.length
                      ? AppColors.success.withValues(alpha: 0.12)
                      : AppColors.navy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  '$sudah/${titik.length} selesai',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: sudah == titik.length
                        ? AppColors.success
                        : AppColors.navy,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          const Text(
            'Urutan bebas — ini cuma catatan supaya kamu & pelanggan sama-sama tahu sudah sampai mana.',
            style: TextStyle(fontSize: 11, color: AppColors.slate400, height: 1.4),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < titik.length; i++)
            _barisTitik(titik[i], i, i == titik.length - 1),
        ],
      ),
    );
  }

  Widget _barisTitik(JastipTitikJemput t, int index, bool terakhir) {
    final selesai = t.sudahMampir;
    final loading = _submittingKunci == t.kunci;
    final warna = selesai ? AppColors.success : AppColors.navy;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Rel timeline: bulatan bernomor + garis penghubung ke titik
          // berikutnya. Ini yang tidak dipunyai tampilan Jastip Custom.
          Column(
            children: [
              Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: selesai ? AppColors.success : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: warna, width: 2),
                ),
                alignment: Alignment.center,
                child: selesai
                    ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                    : Text(
                        '${index + 1}',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: warna,
                        ),
                      ),
              ),
              if (!terakhir)
                Expanded(
                  child: Container(
                    width: 2,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    color: selesai
                        ? AppColors.success.withValues(alpha: 0.35)
                        : AppColors.slate200,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: terakhir ? 0 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    t.label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selesai ? AppColors.slate400 : AppColors.slate800,
                      decoration: selesai ? TextDecoration.lineThrough : null,
                      decorationColor: AppColors.slate400,
                    ),
                  ),
                  if (t.alamat != null && t.alamat!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        t.alamat!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: AppColors.slate400,
                          height: 1.35,
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  if (selesai)
                    const Text(
                      'Sudah mampir',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.success,
                      ),
                    )
                  else
                    SizedBox(
                      height: 32,
                      child: OutlinedButton.icon(
                        onPressed: loading ? null : () => _tandaiMampir(t),
                        icon: loading
                            ? const SizedBox(
                                width: 13,
                                height: 13,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.check_circle_outline, size: 15),
                        label: const Text('Sudah mampir di sini'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.navy,
                          side: const BorderSide(color: AppColors.navy),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          textStyle: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Case-19 — kurir ajukan koreksi harga PER ITEM saat harga lapangan beda
/// dari snapshot. Dikelompokkan per warung (keputusan user 21 Agustus 2026,
/// lihat case-19) — satu order katalog boleh berisi produk dari beberapa
/// warung berbeda di toko yang sama (Warung Master).
///
/// PORT dari pola case-32 (Jastip Custom, `_editPickupItemHarga` di
/// order_detail_screen.dart) — state machine/status string SAMA PERSIS
/// (`pending`/`dikunci`/`ditolak`), cuma beda endpoint & bentuk item
/// (produk katalog, bukan teks bebas).
class _KoreksiHargaSection extends ConsumerWidget {
  final JastipOrder order;
  const _KoreksiHargaSection({required this.order});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (order.items.isEmpty) return const SizedBox.shrink();

    // Kelompokkan item flat (order.items, PUNYA id) per warungId — beda
    // dari order.groupedItems yang dipakai _NotaList (gabung qty produk
    // identik, ID individual hilang, tidak bisa dipakai untuk koreksi
    // per-item).
    final byWarung = <int?, List<JastipOrderItem>>{};
    for (final item in order.items) {
      byWarung.putIfAbsent(item.warungId, () => []).add(item);
    }

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Divider(height: 24, color: AppColors.slate200),
          const Text(
            'Koreksi Harga Belanja',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 2),
          const Text(
            'Kalau harga di lapangan beda dari sini, ajukan harga baru — pelanggan punya 60 detik untuk konfirmasi (diam = otomatis sepakat).',
            style: TextStyle(fontSize: 11.5, color: AppColors.slate400, height: 1.4),
          ),
          const SizedBox(height: 8),
          // Case-28 §6b: kalau pelanggan menolak, barang yang terlanjur
          // dibeli jadi tanggungan kurir. Paparannya cuma 60 detik (lewat
          // itu otomatis dianggap sepakat), jadi peringatan singkat ini
          // sudah cukup — tidak perlu mekanisme ganti rugi.
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.warningSoft,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
            ),
            child: const Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_rounded, size: 16, color: AppColors.warning),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Tunggu konfirmasi pelanggan dulu sebelum membeli. Kalau kamu terlanjur beli lalu pelanggan menolak, barangnya jadi tanggunganmu.',
                    style: TextStyle(fontSize: 11, color: AppColors.slate800, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          for (final entry in byWarung.entries) ...[
            Text(
              entry.value.first.warungNama ??
                  (entry.key != null ? 'Warung #${entry.key}' : 'Warung'),
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppColors.navy,
              ),
            ),
            const SizedBox(height: 4),
            for (final item in entry.value)
              _KoreksiItemRow(order: order, item: item),
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }
}

class _KoreksiItemRow extends ConsumerStatefulWidget {
  final JastipOrder order;
  final JastipOrderItem item;
  const _KoreksiItemRow({required this.order, required this.item});

  @override
  ConsumerState<_KoreksiItemRow> createState() => _KoreksiItemRowState();
}

class _KoreksiItemRowState extends ConsumerState<_KoreksiItemRow> {
  bool _submitting = false;

  Future<void> _ajukanHarga() async {
    final controller = TextEditingController(text: widget.item.harga.toString());
    final hargaBaru = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Ajukan Harga Baru'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.item.nama,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              'Harga sekarang: ${Formatters.rupiah(widget.item.harga)}',
              style: const TextStyle(fontSize: 12, color: AppColors.slate400),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              keyboardType: TextInputType.number,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Harga baru (Rp)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Batal'),
          ),
          ElevatedButton(
            onPressed: () {
              final v = int.tryParse(controller.text.trim());
              if (v == null || v < 0) return;
              Navigator.pop(ctx, v);
            },
            child: const Text('Ajukan'),
          ),
        ],
      ),
    );

    if (hargaBaru == null || !mounted) return;

    setState(() => _submitting = true);
    try {
      await ref.read(jastipRepositoryProvider).ajukanHargaItem(
            widget.order.uuid,
            widget.item.id!,
            hargaBaru,
          );
      if (!mounted) return;
      await ref
          .read(jastipDetailProvider(widget.order.uuid).notifier)
          .silentRefresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Harga diajukan, menunggu konfirmasi pelanggan.'),
      ));
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final statusEfektif = item.statusAjuanEfektif;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${item.nama} ×${item.qty}',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                Text(
                  Formatters.rupiah(item.harga),
                  style: const TextStyle(fontSize: 11.5, color: AppColors.slate400),
                ),
                if (statusEfektif == 'pending')
                  Text(
                    'Diajukan ${Formatters.rupiah(item.hargaAjuan ?? 0)} — menunggu pelanggan',
                    style: const TextStyle(fontSize: 11, color: AppColors.warning, fontWeight: FontWeight.w600),
                  )
                else if (statusEfektif == 'dikunci')
                  Text(
                    'Disepakati ${Formatters.rupiah(item.hargaAjuan ?? item.harga)}',
                    style: const TextStyle(fontSize: 11, color: AppColors.success, fontWeight: FontWeight.w600),
                  )
                else if (statusEfektif == 'ditolak')
                  const Text(
                    'Ditolak pelanggan — item ini tidak dihitung',
                    style: TextStyle(fontSize: 11, color: AppColors.danger, fontWeight: FontWeight.w600),
                  ),
              ],
            ),
          ),
          if (statusEfektif == null && item.id != null)
            _submitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : IconButton(
                    onPressed: _ajukanHarga,
                    tooltip: 'Ajukan harga baru',
                    icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.navy),
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  ),
        ],
      ),
    );
  }
}

/// Rincian item gaya nota profesional — tiap item bernomor, varian SATU
/// baris per varian (jangan digabung koma) diikuti subtotal per item, lalu
/// footer Total Produk / Ongkir / Grand Total. Item dengan produk + varian
/// identik sudah digabung qty-nya lewat [JastipOrderGrouping.groupedItems].
/// Banner ringkasan sifat barang (mudah pecah/makhluk hidup) untuk order
/// jastip multi-item — badge peringatan operasional buat driver/kurir,
/// digabung jadi satu ringkasan (bukan per baris item) karena satu order
/// bisa punya banyak produk dengan sifat berbeda. Sub-tugas 3.16.
class _SifatBarangSummary extends StatelessWidget {
  final List<JastipOrderItem> items;
  const _SifatBarangSummary({required this.items});

  static bool hasSifat(List<JastipOrderItem> items) =>
      items.any((i) => i.mudahPecah || i.makhlukHidup);

  @override
  Widget build(BuildContext context) {
    final totalQty = items.fold<int>(0, (sum, i) => sum + i.qty);
    final pecahQty = items
        .where((i) => i.mudahPecah)
        .fold<int>(0, (sum, i) => sum + i.qty);
    final hidupQty = items
        .where((i) => i.makhlukHidup)
        .fold<int>(0, (sum, i) => sum + i.qty);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.gold.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.gold.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (pecahQty > 0)
            Text(
              '⚠️ $pecahQty dari $totalQty barang mudah pecah — hati-hati saat membawa.',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.slate800,
              ),
            ),
          if (hidupQty > 0)
            Padding(
              padding: EdgeInsets.only(top: pecahQty > 0 ? 4 : 0),
              child: Text(
                '🌱 $hidupQty dari $totalQty barang makhluk hidup — jangan ditindih/dibalik.',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate800,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _NotaList extends StatelessWidget {
  final JastipOrder order;
  const _NotaList({required this.order});

  @override
  Widget build(BuildContext context) {
    final grouped = order.groupedItems;
    final ongkir = order.hargaSepakat ?? order.hargaAjuan;
    final grandTotal = order.totalProduk + ongkir;
    final ongkirLabel = order.hargaSepakat != null ? 'Ongkir' : 'Estimasi ongkir';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_SifatBarangSummary.hasSifat(order.items)) ...[
          _SifatBarangSummary(items: order.items),
          const SizedBox(height: 10),
        ],
        for (var i = 0; i < grouped.length; i++) ...[
          _itemBlock(i + 1, grouped[i]),
          if (i != grouped.length - 1)
            const Divider(height: 20, color: AppColors.slate200),
        ],
        const Divider(height: 24, color: AppColors.slate200),
        _totalRow('Total Produk', Formatters.rupiah(order.totalProduk)),
        const SizedBox(height: 6),
        _totalRow(ongkirLabel, Formatters.rupiah(ongkir)),
        const SizedBox(height: 8),
        const Divider(height: 1, color: AppColors.slate200),
        const SizedBox(height: 8),
        _totalRow('Grand Total', Formatters.rupiah(grandTotal),
            bold: true, color: AppColors.slate800),
      ],
    );
  }

  static Widget _itemBlock(int no, JastipGroupedItem item) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  '$no. ${item.nama.isEmpty ? 'Produk' : item.nama}',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                  ),
                ),
              ),
              Text(
                '×${item.qty}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate600,
                ),
              ),
            ],
          ),
          if (item.varians.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 3, left: 12),
              child: Text(
                '—',
                style: TextStyle(fontSize: 11.5, color: AppColors.slate400),
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 3, left: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: item.varians.map((v) {
                  final tambah = v.tambahHarga > 0
                      ? ' (+${Formatters.rupiah(v.tambahHarga)})'
                      : '';
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '${v.namaGroup}: ${v.label}$tambah',
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.slate600,
                        height: 1.3,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 12),
            child: Text(
              'Subtotal: ${Formatters.rupiah(item.subtotal)}',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.slate800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Widget _totalRow(String label, String value,
          {bool bold = false, Color color = AppColors.slate800}) =>
      Row(
        children: [
          Expanded(
            child: Text(label,
                style: TextStyle(
                    fontSize: 13,
                    color: AppColors.slate600,
                    fontWeight: bold ? FontWeight.w700 : FontWeight.normal)),
          ),
          Text(value,
              style: TextStyle(
                  fontSize: bold ? 15 : 13,
                  fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
                  color: color)),
        ],
      );
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = jastipStatusLook(status);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            color: color,
            letterSpacing: 0.3),
      ),
    );
  }
}

/// Peringatan LUNAK "kamu sedang membawa N pesanan" — hanya tampil kalau
/// N > 1 (caller sudah menyaring, guard di sini cuma jaring pengaman).
///
/// Sengaja bukan blokir: kurir boleh membawa berapa pun pesanan dari toko
/// yang sama, karena dia yang paling tahu kapasitas motornya dan kondisi
/// antrean di toko. Yang perlu dicegah cuma over-commit TANPA SADAR — mis.
/// kurir menerima pesanan ke-5 sambil menunggu, lupa bahwa 4 pesanan
/// sebelumnya sudah menunggu diantar.
class _MultiPesananBanner extends StatelessWidget {
  final int jumlah;
  const _MultiPesananBanner({required this.jumlah});

  @override
  Widget build(BuildContext context) {
    if (jumlah <= 1) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          const Icon(Icons.inventory_2_outlined,
              size: 20, color: AppColors.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Kamu sedang membawa $jumlah pesanan. Antar satu per satu, '
              'pastikan tidak ada yang tertinggal.',
              style: const TextStyle(
                fontSize: 12,
                color: AppColors.slate800,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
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
