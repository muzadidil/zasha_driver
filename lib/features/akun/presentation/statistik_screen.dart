import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../data/dashboard_repository.dart';
import '../domain/dashboard_data.dart';

class StatistikScreen extends ConsumerWidget {
  const StatistikScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(dashboardProvider);

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Statistik Order'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: async.when(
        loading: () =>
            const Center(child: CircularProgressIndicator(color: AppColors.slate800)),
        error: (e, _) => _ErrorView(
          message: e.toString(),
          onRetry: () => ref.invalidate(dashboardProvider),
        ),
        data: (d) => RefreshIndicator(
          color: AppColors.slate800,
          onRefresh: () async => ref.invalidate(dashboardProvider),
          child: _Body(data: d),
        ),
      ),
    );
  }
}

class _Body extends StatelessWidget {
  final DashboardData data;
  const _Body({required this.data});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _statsGrid(data.stats),
        const SizedBox(height: 16),
        _sectionTitle('Breakdown Status Order'),
        const SizedBox(height: 8),
        _OrderCountsCard(counts: data.orderCounts),
        if (data.recentOrders.isNotEmpty) ...[
          const SizedBox(height: 16),
          _sectionTitle('Order Terakhir'),
          const SizedBox(height: 8),
          _RecentOrdersList(orders: data.recentOrders),
        ],
        if (data.recentRatings.isNotEmpty) ...[
          const SizedBox(height: 16),
          _sectionTitle('Rating Terakhir'),
          const SizedBox(height: 8),
          _RecentRatingsList(ratings: data.recentRatings),
        ],
      ],
    );
  }

  Widget _sectionTitle(String text) => Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: AppColors.slate600,
          letterSpacing: 0.3,
        ),
      );

  Widget _statsGrid(DashboardStats s) {
    final fmt = NumberFormat.currency(
        locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
    return GridView.count(
      crossAxisCount: 2,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      childAspectRatio: 1.45,
      children: [
        _StatCard(
          icon: Icons.task_alt_rounded,
          color: AppColors.success,
          label: 'Total Selesai',
          value: s.totalOrder.toString(),
        ),
        _StatCard(
          icon: Icons.star_rounded,
          color: AppColors.gold,
          label: 'Rating',
          value: s.ratingAvg.toStringAsFixed(1),
        ),
        _StatCard(
          icon: Icons.account_balance_wallet_rounded,
          color: AppColors.slate800,
          label: 'Saldo Utama',
          value: fmt.format(s.saldoUtama),
          smallValue: true,
        ),
        _StatCard(
          icon: Icons.receipt_long_rounded,
          color: AppColors.warning,
          label: 'Total Komisi',
          value: fmt.format(s.totalKomisiDibayar),
          smallValue: true,
        ),
      ],
    );
  }
}

class _OrderCountsCard extends StatelessWidget {
  final OrderCounts counts;
  const _OrderCountsCard({required this.counts});

  @override
  Widget build(BuildContext context) {
    final rows = <(String, int, Color)>[
      ('Selesai', counts.selesai, AppColors.success),
      ('Berjalan', counts.berjalan, AppColors.navy),
      ('Sepakat', counts.sepakat, AppColors.navy),
      ('Mencari', counts.mencari, AppColors.warning),
      ('Dibatalkan', counts.batal, AppColors.danger),
    ];

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        children: List.generate(rows.length, (i) {
          final (label, count, color) = rows[i];
          return Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.slate800,
                        ),
                      ),
                    ),
                    Text(
                      count.toString(),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: count > 0 ? color : AppColors.slate400,
                      ),
                    ),
                  ],
                ),
              ),
              if (i < rows.length - 1)
                const Divider(height: 1, indent: 34, color: AppColors.slate200),
            ],
          );
        }),
      ),
    );
  }
}

class _RecentOrdersList extends StatelessWidget {
  final List<DashboardRecentOrder> orders;
  const _RecentOrdersList({required this.orders});

  static final _statusColor = {
    'selesai': AppColors.success,
    'berjalan': AppColors.navy,
    'sepakat': AppColors.navy,
    'mencari': AppColors.warning,
    'batal': AppColors.danger,
    'dibatalkan': AppColors.danger,
    'expired': AppColors.slate400,
  };

  @override
  Widget build(BuildContext context) {
    final fmt = NumberFormat.currency(
        locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        children: List.generate(orders.length, (i) {
          final o = orders[i];
          final color =
              _statusColor[o.status.toLowerCase()] ?? AppColors.slate400;
          return Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            o.deskripsi,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.slate800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            fmt.format(o.budget),
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.slate600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        o.status,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: color,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (i < orders.length - 1)
                const Divider(height: 1, indent: 16, color: AppColors.slate200),
            ],
          );
        }),
      ),
    );
  }
}

class _RecentRatingsList extends StatelessWidget {
  final List<DashboardRecentRating> ratings;
  const _RecentRatingsList({required this.ratings});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        children: List.generate(ratings.length, (i) {
          final r = ratings[i];
          return Column(
            children: [
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            r.fromNama,
                            style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppColors.slate800,
                            ),
                          ),
                          if (r.komentar != null && r.komentar!.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              r.komentar!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.slate600,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded,
                            size: 16, color: AppColors.gold),
                        const SizedBox(width: 2),
                        Text(
                          r.bintang.toString(),
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.slate800,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (i < ratings.length - 1)
                const Divider(height: 1, indent: 16, color: AppColors.slate200),
            ],
          );
        }),
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final bool smallValue;

  const _StatCard({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    this.smallValue = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                value,
                style: TextStyle(
                  fontSize: smallValue ? 15 : 24,
                  fontWeight: FontWeight.w900,
                  color: AppColors.slate800,
                ),
              ),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.slate600,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded,
                size: 48, color: AppColors.slate400),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 13, color: AppColors.slate600),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Coba lagi'),
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.slate800,
                side: const BorderSide(color: AppColors.slate800),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
