import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Syarat & Kebijakan — halaman statis (bukan external URL). Konten
/// placeholder, aman di-update kapan saja. Gaya konsisten dgn info_screen.
class SyaratScreen extends StatelessWidget {
  const SyaratScreen({super.key});

  static const _sections = [
    (
      title: 'Syarat Penggunaan',
      body: 'Dengan menggunakan Zasha Mitra, kamu setuju untuk memberikan '
          'layanan secara jujur dan profesional. Zasha adalah agregator '
          'yang mempertemukan mitra dengan pelanggan — bukan penyedia '
          'layanan langsung. Setiap transaksi adalah tanggung jawab antara '
          'mitra dan pelanggan.',
    ),
    (
      title: 'Privasi & Data',
      body: 'Data pribadimu (KTP, selfie, nomor HP) hanya dipakai untuk '
          'verifikasi dan tidak dibagikan ke pihak ketiga tanpa izin. '
          'Nomor & alamat pelanggan baru ditampilkan setelah kalian '
          'sepakat, demi menjaga privasi kedua belah pihak.',
    ),
    (
      title: 'Komisi',
      body: 'Komisi sebesar 5% dari nilai order dipotong dari saldomu saat '
          'kamu mengonfirmasi PIN pelanggan. Saldo hanya berfungsi sebagai '
          'amunisi komisi dan tidak dapat dicairkan. Pembayaran order '
          'diterima langsung olehmu di luar aplikasi.',
    ),
    (
      title: 'Pembatalan',
      body: 'Order dapat dibatalkan dengan alasan yang sah (mis. pelanggan '
          'tidak datang), namun komisi yang sudah terpotong tidak '
          'dikembalikan. Pembatalan yang sering dapat menurunkan '
          'kepercayaan pelanggan terhadapmu.',
    ),
    (
      title: 'Hubungi Kami',
      body: 'Jika ada pertanyaan, kendala, atau laporan terkait penggunaan '
          'aplikasi, hubungi admin Zasha melalui menu "Hubungi Admin (WA)" '
          'di halaman Akun.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Syarat & Kebijakan'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        itemCount: _sections.length,
        separatorBuilder: (_, _) => const SizedBox(height: 12),
        itemBuilder: (_, i) {
          final s = _sections[i];
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.slate200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}. ${s.title}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.body,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.slate600,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
