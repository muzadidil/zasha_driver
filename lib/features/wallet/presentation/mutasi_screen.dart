import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../domain/wallet_transaction.dart';
import 'wallet_provider.dart';

const _kWalletKomisi = 'komisi';
const _kWalletUtama = 'utama';

/// Riwayat Mutasi — 2 tab terpisah (Bonus = saldo komisi, Saldo Topup =
/// saldo utama). Tiap tab list SUDAH scoped ke satu wallet backend
/// (GET /v1/zasha/wallet/transactions?wallet=komisi|utama) — jadi tiap
/// baris cuma perlu tampilkan 2 hal: nominal masuk/keluar + sisa saldo,
/// TANPA badge sumber (redundan, tab sudah menunjukkan itu).
class MutasiScreen extends StatefulWidget {
  const MutasiScreen({super.key});

  @override
  State<MutasiScreen> createState() => _MutasiScreenState();
}

class _MutasiScreenState extends State<MutasiScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Riwayat Mutasi'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
        bottom: TabBar(
          controller: _tabCtrl,
          labelColor: AppColors.slate800,
          unselectedLabelColor: AppColors.slate400,
          indicatorColor: AppColors.slate800,
          tabs: const [
            Tab(text: 'Bonus'),
            Tab(text: 'Saldo Topup'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabCtrl,
        children: const [
          _MutasiTabView(wallet: _kWalletKomisi),
          _MutasiTabView(wallet: _kWalletUtama),
        ],
      ),
    );
  }
}

class _MutasiTabView extends ConsumerStatefulWidget {
  final String wallet;
  const _MutasiTabView({required this.wallet});

  @override
  ConsumerState<_MutasiTabView> createState() => _MutasiTabViewState();
}

class _MutasiTabViewState extends ConsumerState<_MutasiTabView>
    with AutomaticKeepAliveClientMixin {
  final _scrollCtrl = ScrollController();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
  }

  void _onScroll() {
    if (!mounted) return; // inertial scroll bisa fire setelah unmount
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 240) {
      ref.read(walletTransactionsProvider(widget.wallet).notifier).loadMore();
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final async = ref.watch(walletTransactionsProvider(widget.wallet));
    return async.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: AppColors.slate800),
      ),
      error: (err, _) => _MutasiError(
        message: err is ApiException ? err.message : 'Gagal memuat riwayat mutasi.',
        onRetry: () => ref.invalidate(walletTransactionsProvider(widget.wallet)),
      ),
      data: (items) {
        if (items.isEmpty) return const _MutasiEmpty();
        final hasMore =
            ref.read(walletTransactionsProvider(widget.wallet).notifier).hasMore;
        return RefreshIndicator(
          color: AppColors.slate800,
          onRefresh: () async {
            ref.invalidate(walletTransactionsProvider(widget.wallet));
            await ref.read(walletTransactionsProvider(widget.wallet).future);
          },
          child: ListView.separated(
            controller: _scrollCtrl,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            physics: const AlwaysScrollableScrollPhysics(),
            itemCount: items.length + (hasMore ? 1 : 0),
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, i) {
              if (i >= items.length) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: AppColors.slate800,
                      ),
                    ),
                  ),
                );
              }
              final tx = items[i];
              return _MutasiTile(
                tx: tx,
                onTap: () => _showDetail(context, tx),
              );
            },
          ),
        );
      },
    );
  }

  void _showDetail(BuildContext context, WalletTransaction tx) {
    // Konvensi backend (asset-account): is_debit=true → saldo MASUK.
    final masuk = tx.isDebit;
    final color = masuk ? AppColors.success : AppColors.danger;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tx.keterangan,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${masuk ? '+' : '−'} ${Formatters.rupiah(tx.amount)}',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
            const SizedBox(height: 4),
            _detailRow('Sisa saldo', Formatters.rupiah(tx.saldoSetelah)),
            const SizedBox(height: 8),
            _detailRow('Jenis', tx.typeCode ?? (masuk ? 'Masuk' : 'Keluar')),
            if (tx.createdAt != null)
              _detailRow('Waktu', Formatters.tanggalWaktu(tx.createdAt!)),
            _detailRow('Keterangan', tx.keterangan),
            if (tx.metaSafe['order_uuid'] != null)
              _detailRow(
                'Order',
                // Tampilkan 8 karakter pertama UUID agar tidak memenuhi dialog
                '${tx.metaSafe['order_uuid'].toString().substring(0, 8)}…',
              ),
            if (tx.metaSafe['reference_id'] != null)
              _detailRow('Ref', tx.metaSafe['reference_id'].toString()),
            _detailRow('ID', tx.id.toString()),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Tutup'),
          ),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 80,
              child: Text(
                label,
                style: const TextStyle(fontSize: 12, color: AppColors.slate400),
              ),
            ),
            Expanded(
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.slate800,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      );
}

class _MutasiTile extends StatelessWidget {
  final WalletTransaction tx;
  final VoidCallback onTap;
  const _MutasiTile({required this.tx, required this.onTap});

  /// Icon + warna per baris. Konvensi backend (asset-account): is_debit=true
  /// → saldo MASUK (hijau, panah naik) — JANGAN dibaca gaya bahasa
  /// sehari-hari ("debit = keluar").
  ({IconData icon, Color color}) get _visual {
    final masuk = tx.isDebit;
    final color = masuk ? AppColors.success : AppColors.danger;
    final icon = switch (tx.typeCode) {
      'referral_payout' => Icons.stars_rounded,
      'welcome_bonus' => Icons.card_giftcard_rounded,
      'welcome_bonus_expired' => Icons.hourglass_disabled_rounded,
      'topup' => Icons.arrow_upward_rounded,
      'topup_reversed' => Icons.undo_rounded,
      'komisi_order' => Icons.arrow_downward_rounded,
      _ => masuk ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
    };
    return (icon: icon, color: color);
  }

  @override
  Widget build(BuildContext context) {
    final v = _visual;
    final masuk = tx.isDebit;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppColors.slate200),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: v.color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(v.icon, color: v.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tx.keterangan,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  if (tx.createdAt != null)
                    Text(
                      Formatters.agoFrom(tx.createdAt!),
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.slate400,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // 2 catatan penting: nominal masuk/keluar + sisa saldo.
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  '${masuk ? '+' : '−'} ${Formatters.rupiah(tx.amount)}',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: v.color,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Sisa ${Formatters.rupiah(tx.saldoSetelah)}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.slate400,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _MutasiEmpty extends StatelessWidget {
  const _MutasiEmpty();

  @override
  Widget build(BuildContext context) {
    return ListView(
      // ListView (bukan Center) supaya pull-to-refresh tetap jalan kalau
      // di-wrap RefreshIndicator nanti; di sini standalone tetap OK.
      padding: const EdgeInsets.fromLTRB(24, 80, 24, 24),
      children: const [
        Icon(
          Icons.receipt_long_outlined,
          size: 56,
          color: AppColors.slate400,
        ),
        SizedBox(height: 12),
        Text(
          'Belum ada mutasi',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w800,
            color: AppColors.slate800,
          ),
        ),
        SizedBox(height: 4),
        Text(
          'Riwayat transaksi akan muncul di sini.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            color: AppColors.slate600,
            height: 1.5,
          ),
        ),
      ],
    );
  }
}

class _MutasiError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _MutasiError({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.cloud_off_rounded,
              size: 48,
              color: AppColors.slate400,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: AppColors.slate600),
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
