import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/providers/mitra_state.dart';
import '../../bidding/domain/bidding_order_mitra.dart';
import 'my_orders_provider.dart';

class AktifScreen extends ConsumerStatefulWidget {
  const AktifScreen({super.key});

  @override
  ConsumerState<AktifScreen> createState() => _AktifScreenState();
}

class _AktifScreenState extends ConsumerState<AktifScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tab;

  // Branch ini terlihat di bottom-nav? Dipakai untuk refresh-on-visible
  // (lihat build()), bukan polling lagi.
  bool _branchVisible = true;

  @override
  void initState() {
    super.initState();
    _tab = TabController(length: 3, vsync: this);
    _tab.addListener(_onTabChanged);
    WidgetsBinding.instance.addObserver(this);
    // Refresh SEKALI saat layar dibuka. Update selanjutnya andalkan event
    // Reverb (OrderSepakat/TawaranDitolak/OrderKadaluarsa/OrderDibatalkan
    // via PusherController) — TIDAK ada loop polling lagi.
    WidgetsBinding.instance.addPostFrameCallback((_) => _pollOnce());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tab.removeListener(_onTabChanged);
    _tab.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refresh SEKALI saat app kembali ke foreground — bukan loop.
    if (state == AppLifecycleState.resumed &&
        _tab.index == 0 &&
        ref.read(mitraSessionProvider).online) {
      _pollOnce();
    }
  }

  /// Listener tab change — pindah ke Aktif (index 0) → refresh SEKALI
  /// (refetch-on-focus, kasih loading flash sebagai feedback "data sedang
  /// diperbarui"). `indexIsChanging` guard supaya fire SEKALI per navigasi.
  void _onTabChanged() {
    if (!_tab.indexIsChanging) return;
    if (_tab.index == 0) {
      ref.invalidate(myOrdersProvider(null));
    }
  }

  Future<void> _pollOnce() async {
    if (!mounted) return;
    try {
      await ref.read(myOrdersProvider(null).notifier).silentRefresh();
    } catch (_) {
      // SILENT: backend hiccup → biarkan data lama tetap tampil.
      // Sama pola papan_screen.
    }
  }

  @override
  Widget build(BuildContext context) {
    final aktifAsync = ref.watch(myOrdersProvider(null));
    final aktifCount = aktifAsync.valueOrNull?.length;

    // Deteksi visibilitas branch (lihat _branchVisible). Balik ke tab ini
    // → refresh SEKALI biar data langsung segar (bukan loop).
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _branchVisible) {
      _branchVisible = visible;
      if (visible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (ref.read(mitraSessionProvider).online) _pollOnce();
        });
      }
    }

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      body: Column(
        children: [
          const ScreenHeader(
            title: 'Order Saya',
            subtitle: 'Pantau semua order yang kamu kerjakan',
          ),
          // Tab pill segmented modern — mengapung di atas bgWash.
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(100),
              boxShadow: [
                BoxShadow(
                  color: AppColors.shadowTint.withValues(alpha: 0.06),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: TabBar(
              controller: _tab,
              indicator: BoxDecoration(
                color: AppColors.navy,
                borderRadius: BorderRadius.circular(100),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              labelColor: Colors.white,
              unselectedLabelColor: AppColors.slate600,
              labelStyle: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
              ),
              unselectedLabelStyle: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 12.5,
              ),
              splashBorderRadius: BorderRadius.circular(100),
              tabs: [
                Tab(
                  height: 40,
                  text: aktifCount == null ? 'Aktif' : 'Aktif ($aktifCount)',
                ),
                const Tab(height: 40, text: 'Selesai'),
                const Tab(height: 40, text: 'Hangus'),
              ],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tab,
              children: const [
                _OrdersTab(
                  status: null,
                  emptyTitle: 'Belum ada order aktif',
                  emptySubtitle:
                      'Kirim tawaran di Papan biar pelanggan bisa pilih kamu.',
                  emptyIcon: Icons.dashboard_outlined,
                  withTrackingButton: true,
                ),
                _OrdersTab(
                  status: BiddingOrderMitra.statusSelesai,
                  emptyTitle: 'Belum ada order selesai',
                  emptySubtitle:
                      'Order yang sudah tuntas akan tercatat di sini.',
                  emptyIcon: Icons.check_circle_outline_rounded,
                  withTrackingButton: false,
                ),
                _OrdersTab(
                  status: BiddingOrderMitra.statusBatal,
                  emptyTitle: 'Belum ada order hangus',
                  emptySubtitle:
                      'Order yang dibatalkan akan tampil di sini. Komisinya tidak balik ya.',
                  emptyIcon: Icons.local_fire_department_outlined,
                  withTrackingButton: false,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OrdersTab extends ConsumerWidget {
  final String? status;
  final String emptyTitle;
  final String emptySubtitle;
  final IconData emptyIcon;
  final bool withTrackingButton;

  const _OrdersTab({
    required this.status,
    required this.emptyTitle,
    required this.emptySubtitle,
    required this.emptyIcon,
    required this.withTrackingButton,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(myOrdersProvider(status));
    return async.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: AppColors.slate800),
      ),
      error: (err, _) => _TabError(
        message: err is ApiException ? err.message : 'Gagal memuat order.',
        onRetry: () => ref.invalidate(myOrdersProvider(status)),
      ),
      data: (orders) {
        if (orders.isEmpty) {
          return EmptyState(
            icon: emptyIcon,
            title: emptyTitle,
            subtitle: emptySubtitle,
          );
        }
        return RefreshIndicator(
          color: AppColors.slate800,
          onRefresh: () async {
            ref.invalidate(myOrdersProvider(status));
            await ref.read(myOrdersProvider(status).future);
          },
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            itemCount: orders.length,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (_, i) => _OrderItem(
              order: orders[i],
              withTrackingButton: withTrackingButton,
            ),
          ),
        );
      },
    );
  }
}

class _OrderItem extends StatelessWidget {
  final BiddingOrderMitra order;
  final bool withTrackingButton;

  const _OrderItem({
    required this.order,
    required this.withTrackingButton,
  });

  @override
  Widget build(BuildContext context) {
    final harga = order.hargaSepakat ?? order.hargaAjuan;
    final desc = (order.title?.isNotEmpty ?? false)
        ? order.title!
        : (order.deskripsi ?? '—');

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.06),
            blurRadius: 16,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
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
                        color: AppColors.navySoft,
                        borderRadius: BorderRadius.circular(100),
                      ),
                      child: Text(
                        order.kategori.nama,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppColors.slate800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    const Spacer(),
                    _StatusBadge(status: order.status),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  desc,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(
                      Icons.person_rounded,
                      size: 14,
                      color: AppColors.slate400,
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        order.pelanggan.nama,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.slate600,
                        ),
                      ),
                    ),
                    if (order.alamatArea != null ||
                        order.alamat != null) ...[
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.location_on_outlined,
                        size: 14,
                        color: AppColors.slate400,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          order.alamatArea ?? order.alamat ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.slate600,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Text(
                      Formatters.rupiah(harga),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: order.isSelesai
                            ? AppColors.success
                            : AppColors.slate800,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (withTrackingButton) ...[
            const Divider(height: 1, color: AppColors.slate200),
            InkWell(
              // Jastip: tracking_screen tidak boleh tampil sama sekali
              // (Case 22) — arahkan ke detail order, bukan tracking.
              // Kategori lain tidak berubah.
              onTap: () => context.push(
                order.kategori.tipeLokasi == 'jastip'
                    ? '/order/${order.uuid}'
                    : '/tracking/${order.uuid}',
              ),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(20),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.navigation_rounded,
                      size: 16,
                      color: AppColors.slate800,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      order.kategori.tipeLokasi == 'jastip'
                          ? 'Buka Detail'
                          : 'Buka Tracking',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.slate800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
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
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  (String, Color) _look() {
    switch (status) {
      case BiddingOrderMitra.statusSepakat:
        return ('Menunggu PIN', AppColors.warning);
      case BiddingOrderMitra.statusBerjalan:
        return ('Berjalan', AppColors.success);
      case BiddingOrderMitra.statusSelesai:
        return ('Selesai', AppColors.success);
      case BiddingOrderMitra.statusBatal:
        return ('Batal', AppColors.danger);
      case BiddingOrderMitra.statusExpired:
        return ('Expired', AppColors.slate400);
      default:
        return (status, AppColors.slate600);
    }
  }
}

class _TabError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _TabError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: AppColors.danger.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(20),
              ),
              child: const Icon(
                Icons.cloud_off_rounded,
                size: 32,
                color: AppColors.danger,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 16),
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
