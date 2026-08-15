import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/providers/auth_provider.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final _hpCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  bool _showPw = false;

  @override
  void dispose() {
    _hpCtrl.dispose();
    _pwCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final ok = await ref.read(authProvider.notifier).loginWith(
      hp: _hpCtrl.text.trim(),
      password: _pwCtrl.text,
    );
    if (!mounted) return;
    if (ok) {
      // golongan sudah ikut di response login (AuthState.user) — tidak
      // perlu fetch profile terpisah untuk pilih root nav yang benar.
      final golongan = ref.read(authProvider).user?['golongan'] as String?;
      context.go(golongan == 'jastip' ? '/jastip/papan' : '/papan');
    } else {
      final err = ref.read(authProvider).error ?? 'Gagal masuk';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          backgroundColor: AppColors.danger,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
            children: [
              // Tombol back dihapus — login adalah entry point sekarang
              // (onboarding sudah dibuang). Tidak ada parent route untuk
              // back. Android back system tetap berlaku (close app).
              const SizedBox(height: 24),
              // Logo tile gradient + wordmark
              Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          AppColors.gradientStart,
                          AppColors.gradientEnd,
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.navy.withValues(alpha: 0.28),
                          blurRadius: 18,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Image.asset(
                        'assets/images/logo.png',
                        width: 38,
                        height: 38,
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.bolt_rounded,
                          color: AppColors.gold,
                          size: 30,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.goldSoft,
                      borderRadius: BorderRadius.circular(100),
                    ),
                    child: const Text(
                      'MITRA',
                      style: TextStyle(
                        color: AppColors.goldDark,
                        fontSize: 11,
                        letterSpacing: 3,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 28),
              const Text(
                'Selamat datang\nkembali 👋',
                style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                  letterSpacing: -0.8,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Masuk untuk mulai ambil order di papan Zasha.',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.slate600,
                ),
              ),
              const SizedBox(height: 28),
              // Kartu form
              Container(
                padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.shadowTint.withValues(alpha: 0.06),
                      blurRadius: 24,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InputField(
                      label: 'Nomor HP',
                      hint: '0812xxxxxxxx',
                      controller: _hpCtrl,
                      keyboardType: TextInputType.phone,
                      prefixIcon: Icons.phone_rounded,
                      validator: Validators.hp,
                    ),
                    const SizedBox(height: 18),
                    InputField(
                      label: 'Password',
                      hint: 'Min. 6 karakter',
                      controller: _pwCtrl,
                      obscureText: !_showPw,
                      prefixIcon: Icons.lock_rounded,
                      suffix: IconButton(
                        icon: Icon(
                          _showPw
                              ? Icons.visibility_off_rounded
                              : Icons.visibility_rounded,
                          color: AppColors.slate400,
                        ),
                        onPressed: () => setState(() => _showPw = !_showPw),
                      ),
                      validator: Validators.password,
                    ),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: () {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Hubungi admin via WhatsApp.'),
                            ),
                          );
                        },
                        child: const Text(
                          'Lupa password?',
                          style: TextStyle(
                            color: AppColors.slate800,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    PrimaryButton(
                      label: 'Masuk',
                      loading: auth.isLoading,
                      onPressed: _submit,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              Center(
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text(
                      'Belum jadi Mitra Zasha? ',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: AppColors.slate600,
                      ),
                    ),
                    GestureDetector(
                      onTap: () => context.push('/register'),
                      child: const Text(
                        'Daftar',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.slate800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      // Konsen TOS dipasang sebagai footer yang menempel di dasar layar
      // (pola app profesional), BUKAN item terakhir di dalam ListView —
      // dulu begitu, jadi teksnya menggantung tepat di bawah baris "Daftar"
      // dengan ruang kosong menganga di bawahnya (konten login lebih pendek
      // dari tinggi layar). bottomNavigationBar = slot footer permanen
      // Scaffold, isinya bebas (tidak harus nav bar). SafeArea(top: false)
      // supaya tidak ketiban gesture bar Android.
      bottomNavigationBar: const SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
          child: _TosConsentText(),
        ),
      ),
    );
  }
}

/// Teks konsen TOS + Privacy Policy di bawah tombol Masuk. Link buka
/// `LegalPageScreen` (fetch dari backend) DI DALAM APP, bukan browser.
class _TosConsentText extends StatelessWidget {
  const _TosConsentText();

  @override
  Widget build(BuildContext context) {
    const baseStyle = TextStyle(fontSize: 11.5, color: AppColors.slate600, height: 1.5);
    const linkStyle = TextStyle(
      fontSize: 11.5,
      color: AppColors.slate800,
      fontWeight: FontWeight.w700,
      decoration: TextDecoration.underline,
    );
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          // \n eksplisit: tanpa ini semua span mengalir jadi satu paragraf
          // dan titik putusnya ikut lebar layar, sehingga nama link kepotong
          // di tengah ("Syarat &" / "Ketentuan"). Dipaksa 2 baris rapi:
          // kalimat di baris 1, kedua link di baris 2.
          const TextSpan(text: 'Dengan masuk, kamu menyetujui\n'),
          TextSpan(
            text: 'Syarat & Ketentuan',
            style: linkStyle,
            recognizer: TapGestureRecognizer()
              ..onTap = () => context.push('/akun/syarat'),
          ),
          const TextSpan(text: ' dan '),
          TextSpan(
            text: 'Kebijakan Privasi',
            style: linkStyle,
            recognizer: TapGestureRecognizer()
              ..onTap = () => context.push('/akun/privasi'),
          ),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
