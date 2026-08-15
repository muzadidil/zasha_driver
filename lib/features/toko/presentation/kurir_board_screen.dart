import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/jastip_repository.dart';
import '../domain/kurir_order.dart';

/// Layar "Order Kurir" — tawaran mengantar pesanan toko mitra LAIN yang
/// pemiliknya sedang mengantar order lain.
///
/// Route: `/toko/kurir`.
///
/// Model uangnya beda dari order biasa dan WAJIB jelas di UI: kurir
/// menalangi harga barang ke toko saat jemput, lalu menarik uang barang +
/// ongkir dari pelanggan. Nominal talangan ditonjolkan supaya mitra tidak
/// terlanjur mengambil order yang uangnya tidak dia pegang.
///
/// Backend (`JastipKurirController::board`) sudah menyaring kelayakan
/// (radius toko, tidak sedang punya order aktif) — layar ini menampilkan
/// apa adanya, JANGAN memfilter ulang di klien.
class KurirBoardScreen extends ConsumerWidget {
  const KurirBoardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(kurirBoardProvider);

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Order Kurir'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: async.when(
        loading: () => const Center(
          child: CircularProgressIndicator(color: AppColors.slate800),
        ),
        error: (err, _) => _ErrorView(
          message: err is ApiException ? err.message : 'Gagal memuat order kurir.',
          onRetry: () => ref.invalidate(kurirBoardProvider),
        ),
        data: (orders) => RefreshIndicator(
          color: AppColors.slate800,
          onRefresh: () async {
            ref.invalidate(kurirBoardProvider);
            await ref.read(kurirBoardProvider.future);
          },
          child: orders.isEmpty
              // ListView (bukan Center) supaya pull-to-refresh tetap jalan
              // walau kosong — pola sama PesananTokoScreen.
              ? ListView(
                  children: const [
                    SizedBox(height: 120),
                    EmptyState(
                      icon: Icons.delivery_dining_outlined,
                      title: 'Belum ada order kurir',
                      subtitle:
                          'Kalau ada toko terdekat yang sedang sibuk mengantar, '
                          'tawaran mengantar pesanannya muncul di sini.',
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  itemCount: orders.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 12),
                  itemBuilder: (_, i) => _KurirCard(order: orders[i]),
                ),
        ),
      ),
    );
  }
}

class _KurirCard extends ConsumerStatefulWidget {
  const _KurirCard({required this.order});
  final KurirOrder order;

  @override
  ConsumerState<_KurirCard> createState() => _KurirCardState();
}

class _KurirCardState extends ConsumerState<_KurirCard> {
  bool _loading = false;

  Future<void> _ambil() async {
    final o = widget.order;

    // Order kurir = mitra harus menalangi uang barang lebih dulu. Konfirmasi
    // eksplisit supaya tidak ada yang mengambil sambil lalu lalu kaget di toko.
    if (!o.milikSendiri) {
      final setuju = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Ambil order ini?'),
          content: Text(
            'Kamu perlu membawa uang tunai ${Formatters.rupiah(o.talangan)} '
            'untuk ditalangi ke ${o.toko.namaToko} saat menjemput barang.\n\n'
            'Uang itu kamu tarik kembali dari pelanggan bersama ongkir '
            '${Formatters.rupiah(o.ongkir)} saat barang diantar.',
          ),
          actions: [
            TextButton(
              onPressed: () => ctx.pop(false),
              child: const Text('Batal'),
            ),
            FilledButton(
              onPressed: () => ctx.pop(true),
              child: const Text('Ambil'),
            ),
          ],
        ),
      );
      if (setuju != true) return;
    }

    setState(() => _loading = true);
    try {
      await ref.read(jastipRepositoryProvider).ambilOrderKurir(o.uuid);
      if (!mounted) return;
      ref.invalidate(kurirBoardProvider);
      // Order sekarang jadi order aktif mitra — daftar pesanan ikut berubah.
      ref.invalidate(jastipOrdersProvider(null));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Order diambil. Jemput barang ke toko.'),
          backgroundColor: AppColors.success,
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      // 422 di sini normal — order bisa keburu diambil kurir lain.
      ref.invalidate(kurirBoardProvider);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.message), backgroundColor: AppColors.danger),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: o.milikSendiri ? AppColors.gold : AppColors.slate200,
        ),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                o.milikSendiri
                    ? Icons.storefront_rounded
                    : Icons.delivery_dining_rounded,
                size: 20,
                color: AppColors.slate800,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  o.toko.namaToko,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppColors.slate800,
                  ),
                ),
              ),
              if (o.jarakKeToko != null)
                Text(
                  '${o.jarakKeToko!.toStringAsFixed(1)} km',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.slate600,
                  ),
                ),
            ],
          ),

          if (o.milikSendiri) ...[
            const SizedBox(height: 8),
            const _Badge(
              text: 'Toko kamu — antar sendiri',
              color: AppColors.gold,
              bg: AppColors.goldSoft,
            ),
          ],

          const SizedBox(height: 12),
          _Baris(
            icon: Icons.location_on_outlined,
            label: 'Antar ke',
            value: o.areaAntar ?? '-',
          ),
          const SizedBox(height: 6),
          _Baris(
            icon: Icons.shopping_bag_outlined,
            label: 'Isi',
            value: '${o.jumlahItem} item',
          ),

          const SizedBox(height: 12),
          const Divider(height: 1, color: AppColors.slate200),
          const SizedBox(height: 12),

          Row(
            children: [
              Expanded(
                child: _Angka(
                  label: 'Ongkir buat kamu',
                  value: Formatters.rupiah(o.ongkir),
                  color: AppColors.success,
                ),
              ),
              // Talangan disembunyikan kalau ini toko sendiri — barangnya
              // sendiri, tidak ada yang ditalangi.
              if (!o.milikSendiri)
                Expanded(
                  child: _Angka(
                    label: 'Kamu talangi dulu',
                    value: Formatters.rupiah(o.talangan),
                    color: AppColors.warning,
                  ),
                ),
            ],
          ),

          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _loading ? null : _ambil,
              style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
              child: _loading
                  ? const SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : Text(o.milikSendiri ? 'Antar Sendiri' : 'Ambil Order'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Baris extends StatelessWidget {
  const _Baris({required this.icon, required this.label, required this.value});
  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 16, color: AppColors.slate400),
        const SizedBox(width: 8),
        Text(
          '$label: ',
          style: const TextStyle(fontSize: 13, color: AppColors.slate600),
        ),
        Expanded(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13, color: AppColors.slate800),
          ),
        ),
      ],
    );
  }
}

class _Angka extends StatelessWidget {
  const _Angka({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.slate600),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.text, required this.color, required this.bg});
  final String text;
  final Color color;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded,
                size: 48, color: AppColors.slate400),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.slate600),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: onRetry,
              style: FilledButton.styleFrom(backgroundColor: AppColors.navy),
              child: const Text('Coba Lagi'),
            ),
          ],
        ),
      ),
    );
  }
}
