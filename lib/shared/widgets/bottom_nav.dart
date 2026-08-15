import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';

typedef MitraNavItem = ({IconData icon, String label});

/// Item bottom-nav golongan Umum — Papan Order kategori 1-titik (Tukang
/// Bangunan, Bersih Rumah, dst), Aktif, Saldo, Akun. Default [MitraBottomNav].
const kMitraNavItemsUmum = <MitraNavItem>[
  (icon: Icons.space_dashboard_rounded, label: 'Papan'),
  (icon: Icons.task_alt_rounded, label: 'Aktif'),
  (icon: Icons.account_balance_wallet_rounded, label: 'Saldo'),
  (icon: Icons.person_rounded, label: 'Akun'),
];

/// Item bottom-nav golongan Jastip — Papan Order kategori 2-titik
/// (Ojek/Travel/Charter), Toko, Produk, Saldo. TANPA Akun (dipindah jadi
/// ikon gerigi di header Papan, lihat papan_screen.dart _Header.showGerigi)
/// — keputusan Muzadidil 4 Agustus 2026, supaya jastip toko dapat "rumah"
/// setara di nav alih-alih jadi entry-point di dalam Papan Umum ("anak tiri").
const kMitraNavItemsJastip = <MitraNavItem>[
  (icon: Icons.space_dashboard_rounded, label: 'Papan'),
  (icon: Icons.storefront_rounded, label: 'Toko'),
  (icon: Icons.history_rounded, label: 'Riwayat'),
  (icon: Icons.account_balance_wallet_rounded, label: 'Saldo'),
];

/// Bottom nav modern — floating rounded bar dengan pill indicator animasi.
/// [items] default ke golongan Umum (backward-compat, semua caller lama
/// tidak perlu berubah) — golongan Jastip pasang [kMitraNavItemsJastip].
class MitraBottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<MitraNavItem> items;

  const MitraBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.items = kMitraNavItemsUmum,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [
          BoxShadow(
            color: AppColors.shadowTint.withValues(alpha: 0.10),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: _NavButton(
                    icon: items[i].icon,
                    label: items[i].label,
                    active: currentIndex == i,
                    onTap: () => onTap(i),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _NavButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.navy : AppColors.slate400;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Pill indicator di belakang icon — animasi lebar & warna.
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.symmetric(
                horizontal: active ? 18 : 10,
                vertical: 5,
              ),
              decoration: BoxDecoration(
                color: active ? AppColors.navySoft : Colors.transparent,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Icon(icon, color: color, size: 23),
            ),
            const SizedBox(height: 3),
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 200),
              style: TextStyle(
                color: color,
                fontSize: 11,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                letterSpacing: active ? 0.1 : 0,
              ),
              child: Text(label),
            ),
          ],
        ),
      ),
    );
  }
}
