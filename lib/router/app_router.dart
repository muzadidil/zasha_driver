import 'package:zasha_core/zasha_core.dart';
import '../shared/data/changelog_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../core/realtime/pusher_controller.dart';
import '../features/aktif/presentation/aktif_screen.dart';
import '../features/chat/chat_screen.dart';
import '../features/akun/presentation/info_screen.dart';
import '../features/akun/presentation/kategori_screen.dart';
import '../features/akun/presentation/laporan_bug_screen.dart';
import '../features/akun/presentation/referral_screen.dart';
import '../features/akun/presentation/lokasi_screen.dart';
import '../features/akun/presentation/profil_screen.dart';
import '../features/akun/presentation/rating_screen.dart';
import '../features/akun/presentation/statistik_screen.dart';
import '../features/auth/presentation/login_screen.dart';
import '../features/auth/presentation/register_screen.dart';
import '../features/auth/presentation/splash_screen.dart';
import '../features/order/presentation/order_detail_screen.dart';
import '../features/order/presentation/tracking_screen.dart';
import '../features/papan/presentation/papan_screen.dart';
import '../features/toko/domain/jastip_order.dart';
import '../features/toko/presentation/kurir_board_screen.dart';
import '../features/toko/presentation/pengaturan_toko_screen.dart';
import '../features/toko/presentation/pesanan_toko_detail_screen.dart';
import '../features/toko/presentation/pesanan_toko_screen.dart';
import '../features/wallet/presentation/mutasi_screen.dart';
import '../features/wallet/presentation/topup_screen.dart';
import '../features/wallet/presentation/wallet_screen.dart';
import '../shared/widgets/bottom_nav.dart';

/// Root navigator key — dipakai untuk navigasi dari luar widget tree
/// (mis. [FcmService] saat notif di-tap). Lihat core/notif/fcm_service.dart.
final rootNavigatorKey = GlobalKey<NavigatorState>(debugLabel: 'root');

final routerProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/',
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
      // ── Shell Driver — SATU-SATUNYA shell nav app ini. zasha_driver
      // HANYA menangani kategori 2-titik (Jastip/Ojek/Charter) — Shell
      // Mitra UMUM (kategori 1-titik: kuli, bersih rumah, dst) yang ada
      // di zasha_mitra SENGAJA TIDAK dibawa ke sini (lihat case-4
      // arsitektur 4 aplikasi). Route `/papan`, `/aktif`, `/saldo`,
      // `/akun` versi Umum & `/toko/*` (push dari Papan Umum) dihapus
      // bersamaan — driver cuma punya "dunia" Jastip.
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) =>
            _MitraShell(shell: shell, items: kMitraNavItemsJastip),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/jastip/papan',
                builder: (_, _) => const PapanScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/jastip/toko',
                builder: (_, _) =>
                    const PesananTokoScreen(showBackButton: false),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/jastip/riwayat',
                builder: (_, _) => const AktifScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/jastip/saldo',
                builder: (_, _) => const WalletScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/order/:id',
        builder: (_, s) =>
            OrderDetailScreen(orderId: s.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        path: '/tracking/:id',
        builder: (_, s) =>
            TrackingScreen(orderId: s.pathParameters['id'] ?? ''),
      ),
      GoRoute(
        // Chat per-order. id = integer PK order. pelangganNama opsional via
        // state.extra (Map) — display di AppBar (lawan bicara mitra).
        path: '/chat/:id',
        builder: (_, s) {
          final id = int.tryParse(s.pathParameters['id'] ?? '') ?? 0;
          final extra = s.extra;
          String? pelangganNama;
          if (extra is Map && extra['pelangganNama'] is String) {
            pelangganNama = extra['pelangganNama'] as String;
          }
          return ChatScreen(orderId: id, pelangganNama: pelangganNama);
        },
      ),
      GoRoute(path: '/topup', builder: (_, _) => const TopupScreen()),
      GoRoute(
        path: '/wallet/mutasi',
        builder: (_, _) => const MutasiScreen(),
      ),
      GoRoute(
        path: '/akun/rating',
        builder: (_, _) => const RatingScreen(),
      ),
      GoRoute(
        path: '/akun/info',
        builder: (_, s) =>
            InfoScreen(initialTab: s.uri.queryParameters['tab'] ?? 'carakerja'),
      ),
      GoRoute(
        path: '/akun/profil',
        builder: (_, _) => const ProfilScreen(),
      ),
      GoRoute(
        path: '/akun/statistik',
        builder: (_, _) => const StatistikScreen(),
      ),
      GoRoute(
        path: '/akun/lokasi',
        builder: (_, _) => const LokasiScreen(),
      ),
      // Halaman legal — fetch GET /v1/legal/{slug} (backend, dikelola admin
      // via Filament — lihat DOKUMENTASI_ZASHA.md § 9 20 Juli 2026).
      // '/akun/syarat' sebelumnya SyaratScreen (hardcode Dart, ringkasan TOS+
      // Privacy digabung) — digantikan LegalPageScreen, konten TOS asli.
      GoRoute(
        path: '/akun/syarat',
        builder: (_, _) => const LegalPageScreen(
          slug: 'tos-mitra',
          title: 'Syarat & Ketentuan',
        ),
      ),
      GoRoute(
        path: '/akun/privasi',
        builder: (_, _) => const LegalPageScreen(
          slug: 'privacy-mitra',
          title: 'Kebijakan Privasi',
        ),
      ),
      GoRoute(
        path: '/akun/tentang',
        builder: (_, _) => const LegalPageScreen(
          slug: 'tentang',
          title: 'Tentang Zasha',
        ),
      ),
      GoRoute(
        path: '/akun/riwayat-perubahan',
        builder: (_, _) => const ChangelogScreen(entries: kChangelogMitra),
      ),
      GoRoute(
        path: '/akun/kategori',
        builder: (_, _) => const KategoriScreen(),
      ),
      GoRoute(
        path: '/akun/laporan',
        builder: (_, _) => const LaporanBugScreen(),
      ),
      GoRoute(
        path: '/akun/referral',
        builder: (_, _) => const ReferralScreen(),
      ),
      // ── Pesanan Toko (jastip) — READ-ONLY Tahap 1 ───────────────────────
      GoRoute(
        path: '/toko/pesanan',
        builder: (_, _) => const PesananTokoScreen(),
      ),
      GoRoute(
        // Detail order jastip. Objek JastipOrder diteruskan via state.extra
        // dari daftar (data list sudah lengkap). uuid dari path untuk display
        // / fallback kalau extra hilang.
        path: '/toko/pesanan/:uuid',
        builder: (_, s) {
          final extra = s.extra;
          return PesananTokoDetailScreen(
            uuid: s.pathParameters['uuid'] ?? '',
            order: extra is JastipOrder ? extra : null,
          );
        },
      ),
      // ── Order Kurir — antar pesanan toko mitra lain yang sedang sibuk ────
      GoRoute(
        path: '/toko/kurir',
        builder: (_, _) => const KurirBoardScreen(),
      ),
      // ── Pengaturan Toko (foto profil & cover, 20 Juli 2026) ──────────────
      GoRoute(
        path: '/toko/pengaturan',
        builder: (_, _) => const PengaturanTokoScreen(),
      ),
    ],
  );
});

class _MitraShell extends ConsumerWidget {
  final StatefulNavigationShell shell;
  final List<MitraNavItem> items;
  const _MitraShell({required this.shell, required this.items});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Mount Pusher lifecycle controller. Connect pas profile loaded,
    // disconnect pas shell unmount (user logout / kembali ke /login).
    // Polling existing tetap jalan sebagai fallback kalau WS gagal.
    ref.watch(pusherControllerProvider);

    return Scaffold(
      body: shell,
      bottomNavigationBar: MitraBottomNav(
        currentIndex: shell.currentIndex,
        items: items,
        onTap: (i) =>
            shell.goBranch(i, initialLocation: i == shell.currentIndex),
      ),
    );
  }
}
