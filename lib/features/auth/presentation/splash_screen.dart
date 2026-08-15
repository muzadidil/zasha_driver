import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/providers/auth_provider.dart';
import '../../../shared/providers/mitra_state.dart';
import '../../akun/presentation/profile_provider.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..forward();
    // Splash 1800ms → cek auth → kalau ada token, fetch profile SEKALI buat
    // tahu golongan mitra (umum → /papan, jastip → /jastip/papan — dua
    // "dunia" nav terpisah, keputusan Muzadidil 4 Agustus 2026) → kalau
    // belum login langsung ke /login. Onboarding sudah dihapus.
    Future.delayed(const Duration(milliseconds: 1800), () async {
      if (!mounted) return;
      final hasToken = await ref.read(authProvider.notifier).checkAuth();
      if (!mounted) return;
      if (!hasToken) {
        context.go('/login');
        return;
      }
      // Gagal fetch profile (mis. offline) → fallback aman ke /papan
      // (golongan umum) daripada macet di splash — mitra tetap bisa masuk
      // app, profileProvider akan di-retry natural saat screen lain baca.
      ZashaProfile? profile;
      try {
        final fetched = await ref.read(profileProvider.future);
        profile = fetched;
        // Sinkronkan switch online/istirahat ke nilai server yang
        // sebenarnya — tanpa ini MitraSession selalu mulai dari default
        // lokal `true`, walau server masih menyimpan `false` dari sesi
        // sebelumnya (mitra ngira online padahal tidak dapat FCM order
        // baru). Lihat docblock ZashaProfile.isOnline.
        ref.read(mitraSessionProvider.notifier).syncFromServer(fetched.isOnline);
      } catch (_) {
        profile = null;
      }
      if (!mounted) return;
      context.go(profile?.isGolonganJastip == true ? '/jastip/papan' : '/papan');
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.navy,
              AppColors.navyDark,
              AppColors.navyDeepest,
            ],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              Center(
                child: FadeTransition(
                  opacity: _ctrl,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.85, end: 1.0).animate(
                      CurvedAnimation(
                        parent: _ctrl,
                        curve: Curves.easeOutBack,
                      ),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 90,
                          height: 90,
                          decoration: BoxDecoration(
                            color: AppColors.gold,
                            borderRadius: BorderRadius.circular(22),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.gold.withValues(alpha: 0.4),
                                blurRadius: 30,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                          child: Center(
                            child: Image.asset(
                              'assets/images/logo.png',
                              width: 64,
                              height: 64,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.bolt_rounded,
                                size: 48,
                                color: AppColors.slate800,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Zasha',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 48,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            border: Border.all(
                              color: AppColors.gold,
                              width: 1.5,
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Text(
                            'MITRA',
                            style: TextStyle(
                              color: AppColors.gold,
                              fontSize: 13,
                              letterSpacing: 6,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: 32,
                left: 0,
                right: 0,
                child: FadeTransition(
                  opacity: _ctrl,
                  child: const Column(
                    children: [
                      SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          valueColor:
                              AlwaysStoppedAnimation(AppColors.gold),
                        ),
                      ),
                      SizedBox(height: 12),
                      Text(
                        'Jasa kapan saja, di mana saja',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
