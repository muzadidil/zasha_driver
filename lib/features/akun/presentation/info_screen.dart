import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Info statis mitra: "Cara Kerja" + "FAQ". Tidak ada backend — konten
/// hardcoded, aman di-update kapan saja. [initialTab]: `carakerja` | `faq`.
class InfoScreen extends StatelessWidget {
  final String initialTab;
  const InfoScreen({super.key, this.initialTab = 'carakerja'});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab == 'faq' ? 1 : 0,
      child: Scaffold(
        backgroundColor: AppColors.bgWash,
        appBar: AppBar(
          title: const Text('Bantuan'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => context.pop(),
          ),
          bottom: const TabBar(
            labelColor: AppColors.slate800,
            unselectedLabelColor: AppColors.slate400,
            indicatorColor: AppColors.gold,
            indicatorWeight: 3,
            labelStyle: TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            tabs: [
              Tab(text: 'Cara Kerja'),
              Tab(text: 'FAQ'),
            ],
          ),
        ),
        body: const TabBarView(
          children: [_CaraKerjaTab(), _FaqTab()],
        ),
      ),
    );
  }
}

class _CaraKerjaTab extends StatelessWidget {
  const _CaraKerjaTab();

  static const _steps = [
    (
      icon: Icons.dashboard_rounded,
      title: 'Lihat order di Papan',
      body: 'Buka tab Papan untuk melihat order yang dibuka pelanggan. '
          'Saring sesuai kategori yang kamu kuasai.',
    ),
    (
      icon: Icons.local_offer_rounded,
      title: 'Ajukan tawaran',
      body: 'Tekan order yang sanggup kamu kerjakan, lalu ajukan harga '
          'tawaranmu. Pelanggan akan memilih mitra yang cocok.',
    ),
    (
      icon: Icons.handshake_rounded,
      title: 'Sepakat & nyalakan lokasi',
      body: 'Saat pelanggan setuju, status berubah jadi Sepakat. Lokasi '
          'GPS-mu dibagikan ke pelanggan supaya mudah dipantau.',
    ),
    (
      icon: Icons.pin_rounded,
      title: 'Konfirmasi PIN',
      body: 'Temui pelanggan dan masukkan PIN dari mereka untuk memulai '
          'pekerjaan. Komisi 5% dipotong dari saldo saat PIN benar.',
    ),
    (
      icon: Icons.check_circle_rounded,
      title: 'Selesaikan & saling rating',
      body: 'Setelah pekerjaan beres, tandai order selesai dan beri rating '
          'ke pelanggan. Pembayaran dilakukan langsung ke kamu.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      itemCount: _steps.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final s = _steps[i];
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.slate200),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.navy.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${i + 1}',
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: AppColors.slate800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(s.icon, size: 16, color: AppColors.slate800),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            s.title,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.slate800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.body,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.slate600,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _FaqTab extends StatelessWidget {
  const _FaqTab();

  static const _faqs = [
    (
      q: 'Bagaimana komisi dihitung?',
      a: 'Komisi sebesar 5% dari nilai order dipotong dari saldomu saat kamu '
          'mengonfirmasi PIN pelanggan. Komisi tidak dikembalikan jika order '
          'dibatalkan setelah sepakat.',
    ),
    (
      q: 'Kenapa saldo perlu diisi?',
      a: 'Saldo dipakai sebagai amunisi komisi. Tanpa saldo cukup, kamu tidak '
          'bisa mengonfirmasi PIN untuk memulai order. Isi saldo lewat menu '
          'Saldo (QRIS Tokopay).',
    ),
    (
      q: 'Apakah saldo bisa ditarik?',
      a: 'Tidak. Saldo hanya untuk membayar komisi dan tidak bisa dicairkan. '
          'Pembayaran order dari pelanggan diterima langsung olehmu di luar '
          'aplikasi.',
    ),
    (
      q: 'Bagaimana saya menerima pembayaran order?',
      a: 'Pembayaran dilakukan langsung antara kamu dan pelanggan (tunai / '
          'transfer / e-money) sesuai metode yang dipilih pelanggan. Zasha '
          'tidak menahan uang pelanggan.',
    ),
    (
      q: 'Kenapa nomor & alamat pelanggan tersembunyi?',
      a: 'Detail kontak baru muncul setelah kalian sepakat, demi privasi '
          'pelanggan. Sebelum sepakat, kamu hanya melihat area dan deskripsi '
          'order.',
    ),
    (
      q: 'Apa yang terjadi kalau saya batalkan order?',
      a: 'Order bisa dibatalkan dengan alasan (mis. pelanggan tidak datang), '
          'namun komisi yang sudah terpotong tidak dikembalikan. Sering '
          'membatalkan dapat menurunkan kepercayaan pelanggan.',
    ),
    (
      q: 'Kenapa saya wajib memberi rating?',
      a: 'Rating dua arah menjaga kualitas ekosistem. Kamu perlu menyelesaikan '
          'rating order sebelumnya sebelum bisa mengambil order baru.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      itemCount: _faqs.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final f = _faqs[i];
        return Container(
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: AppColors.slate200),
          ),
          child: Theme(
            // Hilangkan garis divider bawaan ExpansionTile.
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              tilePadding: const EdgeInsets.symmetric(horizontal: 14),
              childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              iconColor: AppColors.navy,
              collapsedIconColor: AppColors.slate400,
              title: Text(
                f.q,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    f.a,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.slate600,
                      height: 1.6,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
