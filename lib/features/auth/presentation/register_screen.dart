import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import '../../../core/api/endpoints.dart';
import '../../../shared/providers/auth_provider.dart';

/// Registrasi mitra (MVP). Mirror gaya [LoginScreen].
///
/// Field: nama, hp, NIK 16 digit, password + konfirmasi, alamat, dan lokasi
/// (koordinat di-ambil dari GPS device via geolocator — Google Maps API key
/// belum dikonfigurasi, jadi map interaktif di-skip untuk MVP). Backend:
/// POST /v1/auth/zasha/register (lihat ZashaAuthController::register).
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _namaCtrl = TextEditingController();
  final _hpCtrl = TextEditingController();
  final _nikCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  final _pwConfirmCtrl = TextEditingController();
  final _referralCtrl = TextEditingController();

  bool _showPw = false;
  bool _showPwConfirm = false;

  // Golongan mitra (lihat Zasha::GOLONGAN_OPTIONS backend) — menentukan
  // "dunia" nav app mitra: umum (bidding kategori 1-titik) atau jastip
  // (Ojek/Jastip/Travel/Charter/Toko). Default umum.
  String _golongan = 'umum';

  // Lokasi dari GPS device. Null = belum dipilih.
  double? _lat;
  double? _lng;
  double? _accuracy;
  String? _alamat; // hasil reverse geocode dari backend Places proxy
  bool _locLoading = false;
  String? _locError;

  @override
  void dispose() {
    _namaCtrl.dispose();
    _hpCtrl.dispose();
    _nikCtrl.dispose();
    _pwCtrl.dispose();
    _pwConfirmCtrl.dispose();
    _referralCtrl.dispose();
    super.dispose();
  }

  // ── Validators (client-side, backend tetap source of truth) ──────────────

  String? _validNama(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Nama wajib diisi';
    if (s.length < 3) return 'Nama minimal 3 karakter';
    if (s.length > 100) return 'Nama maksimal 100 karakter';
    return null;
  }

  // Match backend: regex ^08[0-9]{8,13}$ (mulai 08, total 10–15 digit).
  String? _validHp(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Nomor HP wajib diisi';
    if (!RegExp(r'^08[0-9]{8,13}$').hasMatch(s)) {
      return 'Format HP tidak valid (contoh: 081234567890)';
    }
    return null;
  }

  String? _validNik(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'NIK KTP wajib diisi';
    if (!RegExp(r'^[0-9]{16}$').hasMatch(s)) return 'NIK harus 16 digit angka';
    return null;
  }

  String? _validPw(String? v) {
    if (v == null || v.isEmpty) return 'Password wajib diisi';
    // Mirror backend (ZashaAuthController register: min:8).
    if (v.length < 8) return 'Password minimal 8 karakter';
    return null;
  }

  String? _validPwConfirm(String? v) {
    if (v == null || v.isEmpty) return 'Konfirmasi password wajib diisi';
    if (v != _pwCtrl.text) return 'Password tidak sama';
    return null;
  }

  String? _validReferral(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return 'Kode referral wajib diisi';
    return null;
  }

  // ── Ambil lokasi GPS + reverse geocode via backend Places proxy ───────────

  Future<void> _pickLocation() async {
    setState(() {
      _locLoading = true;
      _locError = null;
    });
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw 'Aktifkan GPS / layanan lokasi di perangkat dulu.';
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied) {
        throw 'Izin lokasi ditolak. Aktifkan untuk lanjut daftar.';
      }
      if (perm == LocationPermission.deniedForever) {
        throw 'Izin lokasi diblokir permanen. Buka pengaturan aplikasi.';
      }
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: const Duration(seconds: 15),
      );
      if (!mounted) return;
      setState(() {
        _lat = pos.latitude;
        _lng = pos.longitude;
        _accuracy = pos.accuracy;
      });

      // Reverse geocode — opsional, gagal = silent, fallback koordinat.
      final address = await _reverseGeocode(pos.latitude, pos.longitude);
      if (!mounted) return;
      setState(() => _alamat = address);
    } catch (e) {
      if (!mounted) return;
      setState(() => _locError = e is String ? e : 'Gagal ambil lokasi. Coba lagi.');
    } finally {
      if (mounted) setState(() => _locLoading = false);
    }
  }

  Future<String?> _reverseGeocode(double lat, double lng) async {
    try {
      final dio = ApiClient.createDio();
      final res = await dio.get(
        Endpoints.placesReverse,
        queryParameters: {'lat': lat, 'lng': lng},
      );
      final data = res.data;
      String? addr;
      if (data is Map) {
        final inner = data['data'];
        addr = inner is Map
            ? (inner['address'] ?? inner['alamat']) as String?
            : (data['address'] ?? data['alamat']) as String?;
      }
      return addr?.isNotEmpty == true ? addr : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_lat == null || _lng == null) {
      setState(() => _locError = 'Ambil lokasi kamu dulu.');
      _snack('Ambil lokasi kamu dulu sebelum daftar.');
      return;
    }

    final ok = await ref.read(authProvider.notifier).registerWith(
          nama: _namaCtrl.text.trim(),
          hp: _hpCtrl.text.trim(),
          password: _pwCtrl.text,
          ktpNik: _nikCtrl.text.trim(),
          alamat: _alamat ?? '${_lat!.toStringAsFixed(6)}, ${_lng!.toStringAsFixed(6)}',
          lat: _lat!,
          lng: _lng!,
          referralCode: _referralCtrl.text.trim().toUpperCase(),
          golongan: _golongan,
        );
    if (!mounted) return;
    if (ok) {
      context.go('/papan');
    } else {
      _snack(ref.read(authProvider).error ?? 'Registrasi gagal. Coba lagi.');
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: AppColors.danger,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        backgroundColor: AppColors.bgWash,
        elevation: 0,
        foregroundColor: AppColors.slate800,
        title: const Text(
          'Daftar Mitra',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
      ),
      body: SafeArea(
        top: false,
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 32),
            children: [
              const Text(
                'Buat akun mitra',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Daftar gratis + bonus saldo Rp 25.000 untuk komisi order.',
                style: TextStyle(fontSize: 14, color: AppColors.slate600),
              ),
              const SizedBox(height: 24),
              _GolonganPicker(
                value: _golongan,
                onChanged: (v) => setState(() => _golongan = v),
              ),
              const SizedBox(height: 18),
              InputField(
                label: 'Nama lengkap',
                hint: 'Sesuai KTP',
                controller: _namaCtrl,
                keyboardType: TextInputType.name,
                prefixIcon: Icons.person_rounded,
                validator: _validNama,
              ),
              const SizedBox(height: 18),
              InputField(
                label: 'Nomor HP',
                hint: '0812xxxxxxxx',
                controller: _hpCtrl,
                keyboardType: TextInputType.phone,
                prefixIcon: Icons.phone_rounded,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(15),
                ],
                validator: _validHp,
              ),
              const SizedBox(height: 18),
              InputField(
                label: 'NIK KTP',
                hint: '16 digit nomor KTP',
                controller: _nikCtrl,
                keyboardType: TextInputType.number,
                prefixIcon: Icons.badge_rounded,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(16),
                ],
                validator: _validNik,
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
                validator: _validPw,
              ),
              const SizedBox(height: 18),
              InputField(
                label: 'Konfirmasi password',
                hint: 'Ulangi password',
                controller: _pwConfirmCtrl,
                obscureText: !_showPwConfirm,
                prefixIcon: Icons.lock_outline_rounded,
                suffix: IconButton(
                  icon: Icon(
                    _showPwConfirm
                        ? Icons.visibility_off_rounded
                        : Icons.visibility_rounded,
                    color: AppColors.slate400,
                  ),
                  onPressed: () =>
                      setState(() => _showPwConfirm = !_showPwConfirm),
                ),
                validator: _validPwConfirm,
              ),
              const SizedBox(height: 18),
              _LocationPicker(
                lat: _lat,
                lng: _lng,
                accuracy: _accuracy,
                alamat: _alamat,
                loading: _locLoading,
                error: _locError,
                onPick: _locLoading ? null : _pickLocation,
              ),
              const SizedBox(height: 18),
              InputField(
                label: 'Kode Referral',
                hint: 'Masukkan kode dari pengajak',
                controller: _referralCtrl,
                keyboardType: TextInputType.text,
                textCapitalization: TextCapitalization.characters,
                prefixIcon: Icons.card_giftcard_rounded,
                // Auto-uppercase: kode di backend disimpan uppercase.
                inputFormatters: [
                  TextInputFormatter.withFunction(
                    (oldValue, newValue) => newValue.copyWith(
                      text: newValue.text.toUpperCase(),
                    ),
                  ),
                  LengthLimitingTextInputFormatter(50),
                ],
                validator: _validReferral,
              ),
              const SizedBox(height: 24),
              PrimaryButton(
                label: 'Daftar',
                loading: auth.isLoading,
                onPressed: _submit,
              ),
              const SizedBox(height: 16),
              Center(
                child: TextButton(
                  onPressed: () => context.pop(),
                  child: const Text(
                    'Sudah punya akun? Masuk',
                    style: TextStyle(
                      color: AppColors.slate800,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              const _TosConsentText(),
            ],
          ),
        ),
      ),
    );
  }
}

/// Teks konsen TOS + Privacy Policy di bawah tombol Daftar. Link buka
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
          const TextSpan(text: 'Dengan mendaftar, kamu menyetujui '),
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

/// Pemilih golongan mitra — menentukan "dunia" nav app mitra setelah login
/// (lihat Zasha::GOLONGAN_OPTIONS backend). Admin tetap bisa override manual
/// di Filament kalau mitra salah pilih.
class _GolonganPicker extends StatelessWidget {
  final String value;
  final ValueChanged<String> onChanged;

  const _GolonganPicker({required this.value, required this.onChanged});

  static const _options = [
    (
      value: 'umum',
      title: 'Kategori Umum',
      desc: 'Tukang bangunan, bersih rumah, jasa coding, servis, dll.',
      icon: Icons.handyman_rounded,
    ),
    (
      value: 'jastip',
      title: 'Kategori Jastip',
      desc: 'Ojek, Jastip/Titip Beli, Travel, Charter Mobil, Toko.',
      icon: Icons.delivery_dining_rounded,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Jenis Layanan',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.slate800,
          ),
        ),
        const SizedBox(height: 6),
        for (final opt in _options) ...[
          _GolonganOptionCard(
            title: opt.title,
            desc: opt.desc,
            icon: opt.icon,
            selected: value == opt.value,
            onTap: () => onChanged(opt.value),
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _GolonganOptionCard extends StatelessWidget {
  final String title;
  final String desc;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _GolonganOptionCard({
    required this.title,
    required this.desc,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? AppColors.slate800 : AppColors.slate200,
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 22,
              color: selected ? AppColors.slate800 : AppColors.slate400,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: selected ? AppColors.slate800 : AppColors.slate600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    desc,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.slate400,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_off_rounded,
              size: 20,
              color: selected ? AppColors.slate800 : AppColors.slate200,
            ),
          ],
        ),
      ),
    );
  }
}

/// Kartu pemilih lokasi via GPS device. Status: belum dipilih / loading /
/// terkunci (tampil koordinat + akurasi) / error.
class _LocationPicker extends StatelessWidget {
  final double? lat;
  final double? lng;
  final double? accuracy;
  final String? alamat;
  final bool loading;
  final String? error;
  final VoidCallback? onPick;

  const _LocationPicker({
    required this.lat,
    required this.lng,
    required this.accuracy,
    this.alamat,
    required this.loading,
    required this.error,
    required this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final locked = lat != null && lng != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Lokasi',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppColors.slate800,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: locked ? AppColors.success : AppColors.slate200,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    locked
                        ? Icons.check_circle_rounded
                        : Icons.location_on_outlined,
                    size: 20,
                    color: locked ? AppColors.success : AppColors.slate400,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      locked
                          ? 'Lokasi terkunci'
                          : 'Lokasi belum diambil',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: locked ? AppColors.success : AppColors.slate600,
                      ),
                    ),
                  ),
                ],
              ),
              if (locked) ...[
                const SizedBox(height: 4),
                if (alamat != null)
                  Text(
                    '📍 $alamat',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.slate800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                const SizedBox(height: 2),
                Text(
                  '${lat!.toStringAsFixed(6)}, ${lng!.toStringAsFixed(6)}'
                  '${accuracy != null ? '  (±${accuracy!.toStringAsFixed(0)} m)' : ''}',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.slate400,
                  ),
                ),
              ],
              if (error != null) ...[
                const SizedBox(height: 4),
                Text(
                  error!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.danger,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: onPick,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.slate800,
                    side: const BorderSide(color: AppColors.slate800),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  icon: loading
                      ? const SizedBox(
                          height: 16,
                          width: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppColors.slate800,
                          ),
                        )
                      : const Icon(Icons.my_location_rounded, size: 18),
                  label: Text(
                    loading
                        ? 'Mengambil lokasi...'
                        : (locked
                            ? 'Ambil ulang lokasi'
                            : 'Gunakan Lokasi Saat Ini'),
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
