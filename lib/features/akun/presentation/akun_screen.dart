import 'package:zasha_core/zasha_core.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/build_info.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../aktif/presentation/my_orders_provider.dart';
import 'profile_provider.dart';

class AkunScreen extends ConsumerWidget {
  const AkunScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(profileProvider);
    final aktifCountAsync = ref.watch(myOrdersProvider(null));
    final profile = profileAsync.valueOrNull;
    final aktifCount = aktifCountAsync.valueOrNull?.length;

    return Scaffold(
      backgroundColor: AppColors.bgWash,
      body: RefreshIndicator(
        color: AppColors.slate800,
        onRefresh: () async {
          ref.invalidate(profileProvider);
          ref.invalidate(myOrdersProvider(null));
          await ref.read(profileProvider.future);
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            _Header(profile: profile),
            _MetricsRow(profile: profile, aktifCount: aktifCount),
            _Section(
              title: 'Akun',
              tiles: [
                _Tile(
                  icon: Icons.badge_rounded,
                  title: 'Profil Mitra',
                  subtitle: 'Lihat foto, HP, NIK, alamat',
                  onTap: () => context.push('/akun/profil'),
                ),
                _Tile(
                  icon: Icons.verified_rounded,
                  title: 'Verifikasi KTP',
                  subtitle: _ktpSubtitle(profile?.status),
                  // "Terverifikasi" check hanya saat status active; selain itu
                  // biarkan chevron default (indikasi tappable → buka detail).
                  trailing: (profile?.status ?? 'active') == 'active'
                      ? const Icon(
                          Icons.check_circle_rounded,
                          color: AppColors.success,
                          size: 20,
                        )
                      : null,
                  onTap: () => _showKtpInfo(context, profile),
                ),
                _Tile(
                  icon: Icons.location_on_rounded,
                  title: 'Lokasi Operasional',
                  subtitle: 'Alamat & radius kerja',
                  onTap: () => context.push('/akun/lokasi'),
                ),
                _Tile(
                  icon: Icons.category_rounded,
                  title: 'Kategori Keahlian',
                  subtitle: 'Kategori jasa yang kamu layani',
                  onTap: () => context.push('/akun/kategori'),
                ),
              ],
            ),
            _Section(
              title: 'Performa',
              tiles: [
                _Tile(
                  icon: Icons.people_rounded,
                  iconColor: AppColors.info,
                  title: 'Ajak Teman',
                  subtitle: 'Kode referral & bonus rekrutan',
                  onTap: () => context.push('/akun/referral'),
                ),
                _Tile(
                  icon: Icons.star_rounded,
                  iconColor: AppColors.gold,
                  title: 'Rating & Ulasan',
                  subtitle: profile == null
                      ? 'Memuat...'
                      : '${profile.ratingAvg.toStringAsFixed(1)} dari ${profile.totalOrder} order',
                  onTap: () => context.push('/akun/rating'),
                ),
                _Tile(
                  icon: Icons.history_rounded,
                  title: 'Statistik Order',
                  subtitle: 'Mingguan, bulanan, kategori favorit',
                  onTap: () => context.push('/akun/statistik'),
                ),
              ],
            ),
            _Section(
              title: 'Bantuan',
              tiles: [
                _Tile(
                  icon: Icons.help_outline_rounded,
                  title: 'Cara Kerja Mitra',
                  onTap: () => context.push('/akun/info?tab=carakerja'),
                ),
                _Tile(
                  icon: Icons.quiz_outlined,
                  title: 'FAQ',
                  onTap: () => context.push('/akun/info?tab=faq'),
                ),
                _Tile(
                  icon: Icons.support_agent_rounded,
                  title: 'Hubungi Admin (WA)',
                  // Nomor admin: 082232458226 → 0 diganti prefix 62.
                  onTap: () => _launchUrlOrSnack(
                    context,
                    'https://wa.me/6282232458226',
                    'Tidak bisa membuka WhatsApp. Pastikan aplikasi terpasang.',
                  ),
                ),
                _Tile(
                  icon: Icons.bug_report_outlined,
                  title: 'Laporkan Bug',
                  subtitle: 'Bug aplikasi atau penyalahgunaan',
                  onTap: () => context.push('/akun/laporan'),
                ),
                _Tile(
                  icon: Icons.policy_outlined,
                  title: 'Syarat & Ketentuan',
                  onTap: () => context.push('/akun/syarat'),
                ),
                _Tile(
                  icon: Icons.privacy_tip_outlined,
                  title: 'Kebijakan Privasi',
                  onTap: () => context.push('/akun/privasi'),
                ),
                _Tile(
                  icon: Icons.info_outline_rounded,
                  title: 'Tentang Zasha',
                  onTap: () => context.push('/akun/tentang'),
                ),
              ],
            ),
            // Section "Aplikasi" (toggle Notifikasi/Mode Gelap) dihapus —
            // belum fungsional & tidak penting untuk MVP.
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: OutlinedButton.icon(
                onPressed: () => _logout(context, ref),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.danger,
                  side: const BorderSide(color: AppColors.danger),
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  minimumSize: const Size(double.infinity, 0),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text(
                  'Keluar',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const _VersionFooter(),
          ],
        ),
      ),
    );
  }

  Future<void> _logout(BuildContext context, WidgetRef ref) async {
    final router = GoRouter.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        title: const Text('Keluar dari Zasha Mitra?'),
        content: const Text(
            'Kamu akan dikembalikan ke halaman login. Order aktif tetap berjalan.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogCtx, false),
            child: const Text('Batal'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(dialogCtx, true),
            child: const Text('Keluar'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(authProvider.notifier).logout();
    router.go('/login');
  }

  /// Subtitle tile Verifikasi KTP, diturunkan dari status akun.
  String _ktpSubtitle(String? status) {
    switch (status ?? 'active') {
      case 'active':
        return 'Status: Terverifikasi';
      case 'pending':
        return 'Status: Menunggu verifikasi';
      case 'suspended':
        return 'Status: Akun disuspend';
      default:
        return 'Status: Tidak diketahui';
    }
  }

  /// Buka URL eksternal (WA / web). Kalau gagal → SnackBar ramah.
  /// Messenger di-capture sebelum await supaya aman tanpa `mounted`.
  Future<void> _launchUrlOrSnack(
    BuildContext context,
    String url,
    String failMsg,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri.tryParse(url);
    var ok = false;
    if (uri != null) {
      try {
        ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
      } catch (_) {
        ok = false;
      }
    }
    if (!ok) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(failMsg),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  /// Modal info verifikasi KTP — read-only, tidak ada form re-upload.
  void _showKtpInfo(BuildContext context, ZashaProfile? profile) {
    final status = profile?.status ?? 'active';
    final (String label, Color color, IconData icon, String pesan) =
        switch (status) {
      'active' => (
          'Terverifikasi',
          AppColors.success,
          Icons.check_circle_rounded,
          'KTP & selfie kamu sudah diverifikasi admin. Akun aktif dan bisa '
              'mengambil order.',
        ),
      'pending' => (
          'Menunggu verifikasi',
          AppColors.warning,
          Icons.hourglass_top_rounded,
          'Dokumen kamu sedang ditinjau admin. Verifikasi biasanya selesai '
              'dalam 1×24 jam.',
        ),
      'suspended' => (
          'Akun disuspend',
          AppColors.danger,
          Icons.block_rounded,
          'Akun kamu sedang disuspend. Hubungi admin untuk informasi lebih '
              'lanjut.',
        ),
      _ => (
          'Tidak diketahui',
          AppColors.slate400,
          Icons.help_outline_rounded,
          'Status verifikasi tidak diketahui. Coba muat ulang halaman akun.',
        ),
    };
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Verifikasi KTP',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, color: color, size: 20),
                const SizedBox(width: 8),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              pesan,
              style: const TextStyle(
                fontSize: 13,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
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
}

class _Header extends StatelessWidget {
  final ZashaProfile? profile;
  const _Header({required this.profile});

  @override
  Widget build(BuildContext context) {
    final nama = profile?.nama ?? '';
    final avatarUrl = profile?.avatarUrl;
    final badge = _statusBadge(profile?.status);
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.navy, AppColors.navyDark, AppColors.navyDeepest],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.vertical(bottom: Radius.circular(28)),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Text(
                  'Akun',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: 'Profil Mitra',
                  icon: const Icon(Icons.settings_rounded, color: Colors.white),
                  onPressed: () => context.push('/akun/profil'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                GestureDetector(
                  onTap: () => context.push('/akun/profil'),
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: AppColors.gold,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    clipBehavior: Clip.antiAlias,
                    alignment: Alignment.center,
                    child: _buildAvatar(nama, avatarUrl),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GestureDetector(
                        onTap: () => context.push('/akun/profil'),
                        child: Text(
                          profile == null ? 'Memuat...' : nama,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: badge.color.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: badge.color.withValues(alpha: 0.6),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(badge.icon, color: badge.color, size: 12),
                            const SizedBox(width: 4),
                            Text(
                              badge.label,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Badge status akun (label + warna + ikon). `null` = profile masih loading.
  ({String label, Color color, IconData icon}) _statusBadge(String? status) {
    switch (status) {
      case 'active':
        return (
          label: 'Mitra Aktif',
          color: AppColors.success,
          icon: Icons.verified_rounded,
        );
      case 'pending':
        return (
          label: 'Menunggu Verifikasi',
          color: AppColors.warning,
          icon: Icons.hourglass_top_rounded,
        );
      case 'suspended':
        return (
          label: 'Akun Disuspend',
          color: AppColors.danger,
          icon: Icons.block_rounded,
        );
      case null:
        return (
          label: 'Memuat...',
          color: AppColors.slate400,
          icon: Icons.hourglass_empty_rounded,
        );
      default:
        return (
          label: 'Status Tidak Diketahui',
          color: AppColors.slate400,
          icon: Icons.help_outline_rounded,
        );
    }
  }

  /// Avatar mitra: pakai foto dari server kalau ada (CachedNetworkImage —
  /// sama pattern dgn akun pelanggan), fallback ke inisial dinamis.
  Widget _buildAvatar(String nama, String? avatarUrl) {
    if (avatarUrl != null && avatarUrl.isNotEmpty) {
      return CachedNetworkImage(
        imageUrl: avatarUrl,
        width: 64,
        height: 64,
        fit: BoxFit.cover,
        placeholder: (_, _) => _avatarFallback(nama),
        errorWidget: (_, _, _) => _avatarFallback(nama),
      );
    }
    return _avatarFallback(nama);
  }

  /// Inisial dari huruf pertama nama. Kalau nama belum termuat (loading)
  /// pakai ikon person — bukan huruf hardcode.
  Widget _avatarFallback(String nama) {
    if (nama.isEmpty) {
      return const Icon(
        Icons.person_rounded,
        size: 32,
        color: AppColors.navyDeepest,
      );
    }
    return Text(
      nama.substring(0, 1).toUpperCase(),
      style: const TextStyle(
        fontSize: 28,
        fontWeight: FontWeight.w900,
        color: AppColors.navyDeepest,
      ),
    );
  }
}

class _MetricsRow extends StatelessWidget {
  final ZashaProfile? profile;
  final int? aktifCount;
  const _MetricsRow({required this.profile, required this.aktifCount});

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: const Offset(0, -16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: AppColors.navy.withValues(alpha: 0.08),
                blurRadius: 20,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              _Metric(
                value: profile == null
                    ? '—'
                    : profile!.ratingAvg.toStringAsFixed(1),
                label: 'Rating',
                icon: Icons.star_rounded,
                color: AppColors.gold,
              ),
              const _Divider(),
              _Metric(
                value: profile == null ? '—' : profile!.totalOrder.toString(),
                label: 'Order',
                icon: Icons.task_alt_rounded,
                color: AppColors.success,
              ),
              const _Divider(),
              _Metric(
                value: aktifCount == null ? '—' : aktifCount!.toString(),
                label: 'Aktif',
                icon: Icons.local_fire_department_rounded,
                color: AppColors.warning,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) =>
      Container(width: 1, height: 32, color: AppColors.slate200);
}

class _Metric extends StatelessWidget {
  final String value;
  final String label;
  final IconData icon;
  final Color color;
  const _Metric({
    required this.value,
    required this.label,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 22),
          const SizedBox(height: 4),
          Text(
            value,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: AppColors.slate800,
            ),
          ),
          Text(
            label,
            style: const TextStyle(
              fontSize: 10,
              color: AppColors.slate600,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  final String title;
  final List<_Tile> tiles;
  const _Section({required this.title, required this.tiles});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Text(
              title,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: AppColors.slate600,
                letterSpacing: 0.5,
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: AppColors.shadowTint.withValues(alpha: 0.05),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              children: List.generate(tiles.length, (i) {
                return Column(
                  children: [
                    tiles[i],
                    if (i < tiles.length - 1)
                      const Divider(
                        height: 1,
                        indent: 56,
                        color: AppColors.slate100,
                      ),
                  ],
                );
              }),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback onTap;
  const _Tile({
    required this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: (iconColor ?? AppColors.slate800).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: iconColor ?? AppColors.slate800),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: AppColors.slate800,
                    ),
                  ),
                  if (subtitle != null)
                    Text(
                      subtitle!,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.slate600,
                      ),
                    ),
                ],
              ),
            ),
            trailing ??
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.slate400,
                ),
          ],
        ),
      ),
    );
  }
}

/// Footer versi app — format "v{versionName},{commitCount}" (20 Juli 2026).
/// Tap → halaman Riwayat Perubahan.
class _VersionFooter extends StatefulWidget {
  const _VersionFooter();

  @override
  State<_VersionFooter> createState() => _VersionFooterState();
}

class _VersionFooterState extends State<_VersionFooter> {
  late Future<PackageInfo> _infoFuture;

  @override
  void initState() {
    super.initState();
    _infoFuture = PackageInfo.fromPlatform();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: Center(
        child: GestureDetector(
          onTap: () => context.push('/akun/riwayat-perubahan'),
          child: FutureBuilder<PackageInfo>(
            future: _infoFuture,
            builder: (context, snapshot) {
              final versi = snapshot.data?.version ?? '1.1.0';
              return Text(
                'Zasha Mitra · v$versi,$kCommitCount',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 11,
                  color: AppColors.slate400,
                  decoration: TextDecoration.underline,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
