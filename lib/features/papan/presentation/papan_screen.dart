import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/providers/mitra_state.dart';
import '../../wallet/presentation/wallet_provider.dart';
import 'board_provider.dart';

/// Papan order zasha_driver — HANYA golongan Jastip (app ini tidak punya
/// golongan Umum sama sekali, lihat case-4 arsitektur 4 aplikasi). Card
/// "Pesanan Toko" & "Order Kurir" TIDAK ditampilkan di sini (Toko sudah
/// jadi tab tersendiri di nav Jastip, bukan entry-point di dalam Papan
/// lagi — lihat app_router.dart shell Jastip); header selalu dapat ikon
/// gerigi (Akun dikeluarkan dari bottom-nav Jastip).
class PapanScreen extends ConsumerStatefulWidget {
  const PapanScreen({super.key});

  @override
  ConsumerState<PapanScreen> createState() => _PapanScreenState();
}

class _PapanScreenState extends ConsumerState<PapanScreen>
    with WidgetsBindingObserver {
  String _kategori = 'Semua';
  String _sort = 'Terdekat';

  // Branch terlihat di bottom-nav? IndexedStack menjaga branch tetap mounted
  // — dipakai untuk refresh-on-visible + gating polling fallback (build()).
  bool _branchVisible = true;

  // Polling FALLBACK (case-27). Jalur utama update board tetap event Reverb
  // (OrderBaru/OrderDibatalkan/OrderDiambil/HargaDinaikkan via
  // PusherController) — instan. Timer ini cuma pelapis di belakangnya untuk
  // skenario Pusher gagal diam-diam (fetch kategori gagal → subscribe
  // di-skip, connect awal gagal, event broadcast tidak nyampai). Tanpa ini
  // board bisa beku total sampai mitra force-close app.
  Timer? _fallbackTimer;
  static const Duration _kFallbackInterval = Duration(seconds: 30);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // Refresh SEKALI saat layar dibuka, lalu nyalakan polling fallback.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pollOnce();
      _startFallbackPolling();
    });
  }

  @override
  void dispose() {
    _stopFallbackPolling();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh SEKALI saat app kembali ke foreground. Event Reverb yang
    // mungkin terlewat saat app di-background tertutup di sini.
    if (state == AppLifecycleState.resumed) {
      if (ref.read(mitraSessionProvider).online) _pollOnce();
      _startFallbackPolling();
    } else {
      // Background/inactive → matikan timer, jangan buang baterai & kuota.
      _stopFallbackPolling();
    }
  }

  /// Nyalakan polling fallback — HANYA saat layar Papan benar-benar visible
  /// (branch aktif di bottom-nav) & app di foreground. Idempotent.
  void _startFallbackPolling() {
    if (!mounted || !_branchVisible) return;
    if (_fallbackTimer?.isActive == true) return;
    _fallbackTimer = Timer.periodic(_kFallbackInterval, (_) {
      if (!mounted) return;
      if (!ref.read(mitraSessionProvider).online) return;
      _pollOnce();
    });
  }

  void _stopFallbackPolling() {
    _fallbackTimer?.cancel();
    _fallbackTimer = null;
  }

  Future<void> _pollOnce() async {
    if (!mounted) return;
    try {
      await ref.read(boardProvider.notifier).silentRefresh();
    } catch (_) {
      // SILENT: backend hiccup → biarkan data lama tetap tampil.
      // User akan dapat error proper kalau mereka pull-to-refresh manual.
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(mitraSessionProvider);
    final walletAsync = ref.watch(walletProvider);
    // Low saldo gating: pakai total ASLI dari API. Saat loading/error
    // anggap tidak low (jangan munculkan banner palsu).
    final totalSaldo = walletAsync.valueOrNull?.total;
    final lowSaldo = totalSaldo != null && totalSaldo < 25000;
    final boardAsync = ref.watch(boardProvider);

    // Deteksi visibilitas branch (lihat _branchVisible). Balik ke tab ini
    // → refresh sekali + nyalakan lagi polling fallback.
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _branchVisible) {
      _branchVisible = visible;
      if (visible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (ref.read(mitraSessionProvider).online) _pollOnce();
          _startFallbackPolling();
        });
      } else {
        _stopFallbackPolling();
      }
    }

    // Mitra toggle online → refresh sekali.
    ref.listen<MitraSession>(mitraSessionProvider, (prev, next) {
      if (prev?.online != next.online && next.online) {
        _pollOnce();
      }
    });
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _Header(
              session: s,
              lowSaldo: lowSaldo,
              totalSaldo: totalSaldo,
              // Akun dikeluarkan dari bottom-nav shell Jastip — gerigi di
              // header jadi satu-satunya jalan masuk ke sana.
              onGerigiTap: () => context.push('/akun'),
            ),
            _FilterBar(
              kategori: _kategori,
              sort: _sort,
              onKategori: (v) {
                setState(() => _kategori = v);
                // TODO: map label → kategori_id setelah endpoint kategori
                // mitra siap. Untuk sekarang semua chip set null (cuma
                // visual aktif). Set ulang state biar provider tetap
                // konsisten kalau nanti mapping ditambah.
                ref.read(boardKategoriFilterProvider.notifier).state = null;
              },
              onSort: (v) => setState(() => _sort = v),
            ),
            // "Pesanan Toko" & "Order Kurir" TIDAK ditampilkan di sini —
            // keduanya sudah jadi tab sendiri di bottom-nav Jastip (Toko),
            // bukan entry-point di dalam Papan.
            if (lowSaldo) const _LowSaldoBanner(),
            if (boardAsync.valueOrNull?.hasOrderAktif == true)
              const _OrderAktifBanner(),
            Expanded(
              child: boardAsync.when(
                loading: () => const Center(
                  child: CircularProgressIndicator(color: AppColors.slate800),
                ),
                error: (err, _) => _BoardError(
                  message: err is ApiException
                      ? err.message
                      : 'Gagal memuat papan order.',
                  onRetry: () => ref.invalidate(boardProvider),
                ),
                data: (board) {
                  if (board.orders.isEmpty) {
                    // LayoutBuilder + ConstrainedBox(minHeight) biar
                    // EmptyState tetap center kalau ada ruang, dan
                    // scrollable kalau banner (low-saldo + order-aktif)
                    // numpuk sampai bikin overflow.
                    return LayoutBuilder(
                      builder: (context, constraints) => SingleChildScrollView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        child: ConstrainedBox(
                          constraints:
                              BoxConstraints(minHeight: constraints.maxHeight),
                          child: const EmptyState(
                            icon: Icons.dashboard_outlined,
                            title: 'Belum ada order tersedia',
                            subtitle:
                                'Order baru akan muncul otomatis di sini begitu pelanggan posting.',
                          ),
                        ),
                      ),
                    );
                  }
                  return Stack(
                    children: [
                      RefreshIndicator(
                        color: AppColors.slate800,
                        onRefresh: () async {
                          // Silent refresh — data lama tetap tampil,
                          // ListView TIDAK kedip ke loading. Indicator
                          // RefreshIndicator sendiri yang kasih feedback.
                          try {
                            await ref
                                .read(boardProvider.notifier)
                                .silentRefresh();
                          } on ApiException catch (e) {
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(e.message),
                                backgroundColor: AppColors.danger,
                              ),
                            );
                          }
                        },
                        child: ListView.separated(
                          padding:
                              const EdgeInsets.fromLTRB(16, 12, 16, 24),
                          itemCount: board.orders.length,
                          physics: s.online
                              ? const AlwaysScrollableScrollPhysics()
                              : const NeverScrollableScrollPhysics(),
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 12),
                          itemBuilder: (_, i) {
                            final order = board.orders[i];
                            final card = toOrderCardData(order);
                            final taken = !order.isBiddable;
                            return IgnorePointer(
                              ignoring: !s.online && !taken,
                              child: OrderCard(
                                order: card,
                                takenByOther: taken,
                                onTap: () =>
                                    context.push('/order/${order.uuid}'),
                              ),
                            );
                          },
                        ),
                      ),
                      if (!s.online)
                        _IstirahatOverlay(
                          onAktifkan: () => ref
                              .read(mitraSessionProvider.notifier)
                              .toggleOnline(),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends ConsumerWidget {
  final MitraSession session;
  final bool lowSaldo;
  final double? totalSaldo; // null = loading / error
  // Gerigi Akun — satu-satunya jalan masuk Akun (dikeluarkan dari
  // bottom-nav Jastip), jadi selalu tampil.
  final VoidCallback onGerigiTap;
  const _Header({
    required this.session,
    required this.lowSaldo,
    required this.totalSaldo,
    required this.onGerigiTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.gradientStart, AppColors.gradientEnd],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 14, 16, 18),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.18),
              ),
            ),
            child: Center(
              child: Image.asset(
                'assets/images/logo.png',
                width: 28,
                height: 28,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => const Icon(
                  Icons.bolt_rounded,
                  color: AppColors.gold,
                  size: 22,
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Papan Order',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(100),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.account_balance_wallet_rounded,
                        size: 12,
                        color: lowSaldo
                            ? const Color(0xFFFFB4B4)
                            : AppColors.gold,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        totalSaldo == null
                            ? '...'
                            : Formatters.rupiah(totalSaldo!),
                        style: TextStyle(
                          fontSize: 11.5,
                          color: lowSaldo
                              ? const Color(0xFFFFB4B4)
                              : Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!session.online) ...[
                  const SizedBox(height: 4),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFB4B4).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.notifications_off_rounded,
                          size: 11,
                          color: Color(0xFFFFB4B4),
                        ),
                        SizedBox(width: 4),
                        Text(
                          'Notif order baru mati',
                          style: TextStyle(
                            fontSize: 10.5,
                            color: Color(0xFFFFB4B4),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          _OnlineToggle(
            online: session.online,
            onTap: () =>
                ref.read(mitraSessionProvider.notifier).toggleOnline(),
          ),
          const SizedBox(width: 4),
          IconButton(
            onPressed: onGerigiTap,
            tooltip: 'Akun',
            icon: const Icon(Icons.settings_rounded, color: Colors.white),
          ),
        ],
      ),
    );
  }
}

class _OnlineToggle extends StatelessWidget {
  final bool online;
  final VoidCallback onTap;
  const _OnlineToggle({required this.online, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedDefaultTextStyle(
          duration: const Duration(milliseconds: 200),
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: online
                ? const Color(0xFF6EE7B7)
                : Colors.white.withValues(alpha: 0.75),
          ),
          child: Text(online ? 'Online' : 'Istirahat'),
        ),
        const SizedBox(width: 8),
        Switch.adaptive(
          value: online,
          onChanged: (_) => onTap(),
          activeThumbColor: Colors.white,
          activeTrackColor: AppColors.success,
          inactiveThumbColor: Colors.white,
          inactiveTrackColor: AppColors.slate400,
          trackOutlineColor:
              WidgetStatePropertyAll(online ? AppColors.success : AppColors.slate400),
        ),
      ],
    );
  }
}

class _FilterBar extends StatelessWidget {
  final String kategori;
  final String sort;
  final ValueChanged<String> onKategori;
  final ValueChanged<String> onSort;
  const _FilterBar({
    required this.kategori,
    required this.sort,
    required this.onKategori,
    required this.onSort,
  });

  // Endpoint kategori mitra belum ada → sementara cuma chip 'Semua' (board
  // tampilkan semua order tanpa filter). Daftar kategori asli diisi dari API
  // saat endpoint siap (lihat catatan mapping di onKategori).
  static const _kategoris = ['Semua'];
  static const _sorts = ['Terdekat', 'Terbaru', 'Termahal'];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        children: [
          SizedBox(
            height: 36,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              scrollDirection: Axis.horizontal,
              itemCount: _kategoris.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final k = _kategoris[i];
                final active = kategori == k;
                return GestureDetector(
                  onTap: () => onKategori(k),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: active ? AppColors.navy : AppColors.surface,
                      borderRadius: BorderRadius.circular(100),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.shadowTint.withValues(
                            alpha: active ? 0.18 : 0.05,
                          ),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Text(
                      k,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: active ? Colors.white : AppColors.slate600,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                const Icon(
                  Icons.swap_vert_rounded,
                  size: 16,
                  color: AppColors.slate400,
                ),
                const SizedBox(width: 8),
                ..._sorts.map((s) {
                  final active = sort == s;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: GestureDetector(
                      onTap: () => onSort(s),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: active
                              ? AppColors.navySoft
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Text(
                          s,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                active ? FontWeight.w800 : FontWeight.w600,
                            color: active
                                ? AppColors.slate800
                                : AppColors.slate400,
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LowSaldoBanner extends StatelessWidget {
  const _LowSaldoBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.gold, AppColors.goldDark],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.flash_on_rounded,
              color: Colors.white,
              size: 20,
            ),
          ),
          const SizedBox(width: 12),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Saldo di bawah Rp 25.000',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 13,
                  ),
                ),
                Text(
                  'Topup sekarang untuk akses penuh papan.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          Builder(
            builder: (context) => GestureDetector(
              onTap: () => context.push('/topup'),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'Topup',
                  style: TextStyle(
                    color: AppColors.goldDark,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderAktifBanner extends StatelessWidget {
  const _OrderAktifBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.navy.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.navy.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: AppColors.navy,
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.task_alt_rounded,
              color: Colors.white,
              size: 18,
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Kamu masih punya order aktif. Selesaikan dulu sebelum ambil order baru.',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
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

class _BoardError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _BoardError({required this.message, required this.onRetry});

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
              'Gagal memuat papan',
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

class _IstirahatOverlay extends StatelessWidget {
  final VoidCallback onAktifkan;
  const _IstirahatOverlay({required this.onAktifkan});

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 6, sigmaY: 6),
          child: Container(
            color: AppColors.bgWash.withValues(alpha: 0.55),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.navy.withValues(alpha: 0.15),
                    blurRadius: 30,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Icon(
                      Icons.coffee_rounded,
                      size: 32,
                      color: AppColors.warning,
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'Kamu sedang istirahat',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Selama mode istirahat, kamu TIDAK akan dapat notifikasi order baru. Order tetap tampil di papan, tapi HP kamu tidak akan bunyi/getar. Geser sakelar di atas untuk aktifkan lagi notifnya.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.slate600,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 18),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: onAktifkan,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.success,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: const Text(
                        'Mulai Kerja Lagi',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
