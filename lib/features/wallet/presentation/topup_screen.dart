import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import '../domain/topup_request.dart';
import 'wallet_provider.dart';

class TopupScreen extends ConsumerStatefulWidget {
  const TopupScreen({super.key});

  @override
  ConsumerState<TopupScreen> createState() => _TopupScreenState();
}

class _TopupScreenState extends ConsumerState<TopupScreen> {
  final _ctrl = TextEditingController();
  int? _selectedPreset;

  /// Null = step 1 (pilih nominal). Non-null = step 2 (QRIS) — hasil
  /// requestTopup REAL dari backend (punya qr_link + id + expired_at).
  TopupRequest? _topup;
  bool _creating = false;

  static const _presets = [25000, 50000, 100000, 250000, 500000, 1000000];

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  int? get _amount {
    final n = int.tryParse(_ctrl.text.replaceAll(RegExp(r'[^0-9]'), ''));
    return n;
  }

  void _setPreset(int v) {
    setState(() {
      _selectedPreset = v;
      _ctrl.text = Formatters.rupiah(v).replaceAll('Rp ', '');
    });
  }

  String? get _error => Validators.nominal(_ctrl.text);

  /// Step 1 → step 2: bikin topup REAL ke backend.
  Future<void> _createTopup() async {
    final amt = _amount;
    if (amt == null || _error != null || _creating) return;
    setState(() => _creating = true);
    try {
      // Invalidate dulu supaya retry nominal sama tetap POST baru
      // (autoDispose family bisa cache hasil sebelumnya).
      ref.invalidate(topupRequestProvider(amt));
      final topup = await ref.read(topupRequestProvider(amt).future);
      if (!mounted) return;
      setState(() {
        _topup = topup;
        _creating = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _creating = false);
      _snack(e.message);
    } catch (_) {
      if (!mounted) return;
      setState(() => _creating = false);
      _snack('Gagal membuat topup. Coba lagi.');
    }
  }

  void _onReset() {
    if (!mounted) return;
    setState(() => _topup = null);
  }

  /// Dipanggil QRIS step saat polling deteksi status=paid (webhook Tokopay
  /// sudah deposit saldo). Refresh saldo + mutasi, balik ke /saldo.
  void _onPaid(int amount) {
    final messenger = ScaffoldMessenger.of(context);
    final router = GoRouter.of(context);
    ref.invalidate(walletProvider);
    ref.invalidate(walletTransactionsProvider);
    router.go('/saldo');
    messenger.showSnackBar(
      SnackBar(
        content: Text('Topup berhasil! Saldo bertambah ${Formatters.rupiah(amount)}'),
        backgroundColor: AppColors.success,
      ),
    );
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
    final walletAsync = ref.watch(walletProvider);
    final totalSaldo = walletAsync.valueOrNull?.total;
    final topup = _topup;
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Topup Saldo'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            // Di step QRIS, back kembali ke pilih nominal dulu.
            if (_topup != null) {
              _onReset();
            } else {
              context.pop();
            }
          },
        ),
      ),
      body: topup != null
          ? _QrisStep(topup: topup, onReset: _onReset, onPaid: _onPaid)
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              children: [
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.navy, AppColors.navyDark],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_rounded,
                          color: AppColors.gold,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Saldo saat ini',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: 11,
                              ),
                            ),
                            Text(
                              totalSaldo == null
                                  ? '...'
                                  : Formatters.rupiah(totalSaldo),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Pilih nominal cepat',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
                const SizedBox(height: 10),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 10,
                    crossAxisSpacing: 10,
                    childAspectRatio: 2.2,
                  ),
                  itemCount: _presets.length,
                  itemBuilder: (_, i) {
                    final v = _presets[i];
                    final active = _selectedPreset == v;
                    return GestureDetector(
                      onTap: () => _setPreset(v),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 150),
                        decoration: BoxDecoration(
                          color: active ? AppColors.navy : AppColors.surface,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: active ? AppColors.navy : AppColors.slate200,
                          ),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          Formatters.shortRupiah(v),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 13,
                            color: active ? Colors.white : AppColors.slate800,
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 20),
                const Text(
                  'Atau ketik manual',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _ctrl,
                  keyboardType: TextInputType.number,
                  inputFormatters: [
                    FilteringTextInputFormatter.digitsOnly,
                    _RupiahFormatter(),
                  ],
                  onChanged: (_) => setState(() => _selectedPreset = null),
                  style: const TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                  decoration: InputDecoration(
                    prefixText: 'Rp ',
                    prefixStyle: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate400,
                    ),
                    hintText: '0',
                    errorText: _ctrl.text.isEmpty ? null : _error,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.slate200),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.success.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.qr_code_2_rounded,
                          color: AppColors.success,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'QRIS — Tokopay',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.slate800,
                              ),
                            ),
                            Text(
                              'Bayar via OVO, GoPay, DANA, ShopeePay, m-Banking',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppColors.slate600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.success,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                PrimaryButton(
                  label: _amount == null || _error != null
                      ? 'Pilih Nominal Topup'
                      : 'Lanjut ke QRIS — ${Formatters.rupiah(_amount!)}',
                  loading: _creating,
                  onPressed:
                      _amount == null || _error != null ? null : _createTopup,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Minimum Rp 10.000 · Maksimum Rp 1.000.000',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.slate400,
                  ),
                ),
              ],
            ),
    );
  }
}

class _RupiahFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (newValue.text.isEmpty) return newValue;
    final n = int.tryParse(newValue.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (n == null) return oldValue;
    final formatted = Formatters.rupiah(n).replaceAll('Rp ', '');
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
  }
}

/// Step "QRIS" REAL. Render QR image dari Tokopay (qr_link = URL PNG),
/// countdown dari expired_at, polling status tiap 3 detik. Saat user bayar
/// via QRIS, webhook backend deposit saldo → polling deteksi status=paid →
/// [onPaid]. Expired/failed → snackbar + [onReset] balik ke step 1.
class _QrisStep extends ConsumerStatefulWidget {
  final TopupRequest topup;
  final VoidCallback onReset;
  final void Function(int amount) onPaid;

  const _QrisStep({
    required this.topup,
    required this.onReset,
    required this.onPaid,
  });

  @override
  ConsumerState<_QrisStep> createState() => _QrisStepState();
}

class _QrisStepState extends ConsumerState<_QrisStep> {
  Timer? _pollTimer;
  Timer? _tickTimer;
  int _secondsLeft = 0;
  bool _handled = false;

  /// QR PNG gagal di-load (mis. CORS di web). Sekali true → tampilkan
  /// _paymentUrlCard penuh (tanpa terkurung box 220x220 → cegah overflow).
  bool _qrFailed = false;

  int get _id => widget.topup.id;

  @override
  void initState() {
    super.initState();
    _secondsLeft = _computeSecondsLeft();
    // Polling status tiap 3 detik (re-fetch via invalidate).
    _pollTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted) return;
      ref.invalidate(topupStatusProvider(_id));
    });
    // Countdown lokal tiap 1 detik.
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {
        if (_secondsLeft > 0) _secondsLeft--;
      });
    });
  }

  int _computeSecondsLeft() {
    final exp = widget.topup.expiredAt;
    if (exp == null) return 0;
    final s = exp.difference(DateTime.now()).inSeconds;
    return s > 0 ? s : 0;
  }

  void _stopTimers() {
    _pollTimer?.cancel();
    _tickTimer?.cancel();
  }

  @override
  void dispose() {
    _stopTimers();
    super.dispose();
  }

  void _handleStatus(TopupRequest s) {
    // _handled diset PERTAMA sebelum side effect apapun — cegah double-fire
    // kalau ref.listen terpanggil lebih dari sekali sebelum handler selesai.
    if (_handled || !mounted) return;
    if (s.isPaid) {
      _handled = true;
      _stopTimers();
      widget.onPaid(widget.topup.amount);
    } else if (s.isExpired || s.isFailed) {
      _handled = true;
      _stopTimers();
      final reason = s.failedReason ??
          (s.isExpired ? 'Waktu pembayaran habis.' : 'Pembayaran gagal.');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(reason), backgroundColor: AppColors.danger),
      );
      widget.onReset();
    }
  }

  String get _mm => (_secondsLeft ~/ 60).toString().padLeft(2, '0');
  String get _ss => (_secondsLeft % 60).toString().padLeft(2, '0');

  @override
  Widget build(BuildContext context) {
    // Reaksi ke perubahan status hasil polling (side-effect → ref.listen).
    ref.listen<AsyncValue<TopupRequest>>(topupStatusProvider(_id), (prev, next) {
      final s = next.valueOrNull;
      if (s != null) _handleStatus(s);
    });

    final t = widget.topup;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.slate200),
          ),
          child: Column(
            children: [
              Text(
                // Title context-aware: "Scan QRIS" hanya saat QR image benar
                // -benar tampil; selain itu (fake/fallback) → "Pembayaran QRIS".
                (t.hasQrImage && !_qrFailed) ? 'Scan QRIS' : 'Pembayaran QRIS',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: AppColors.slate800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                Formatters.rupiah(t.amount),
                style: const TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  color: AppColors.success,
                ),
              ),
              const SizedBox(height: 16),
              _qrView(t),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.warning.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.timer_outlined,
                      size: 14,
                      color: AppColors.warning,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      _secondsLeft > 0
                          ? 'Berlaku $_mm:$_ss'
                          : 'Menunggu konfirmasi...',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.warning,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Buka aplikasi mobile banking / e-wallet kamu, scan QR di atas, '
                'dan selesaikan pembayaran. Saldo bertambah otomatis setelah '
                'pembayaran terkonfirmasi.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: AppColors.slate600,
                  height: 1.5,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          onPressed: () {
            _stopTimers();
            widget.onReset();
          },
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.slate800,
            side: const BorderSide(color: AppColors.slate800),
            padding: const EdgeInsets.symmetric(vertical: 14),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            minimumSize: const Size(double.infinity, 0),
          ),
          child: const Text(
            'Batalkan',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  /// Step QRIS: isFake (backend signal) → langsung ke payment URL card.
  /// REAL mode + qr_link ada → CachedNetworkImage. QR gagal load → fallback
  /// payment URL card (defense in depth). Polling tetap jalan di background.
  Widget _qrView(TopupRequest t) {
    if (t.isFake || _qrFailed) return _paymentUrlCard(t);
    if (t.hasQrImage) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.slate200, width: 2),
        ),
        child: CachedNetworkImage(
          imageUrl: t.qrLink!,
          width: 220,
          height: 220,
          fit: BoxFit.contain,
          placeholder: (_, _) => const SizedBox(
            width: 220,
            height: 220,
            child: Center(
              child: CircularProgressIndicator(color: AppColors.navy),
            ),
          ),
          // QR gagal load (CORS web / URL invalid): jangan render
          // _paymentUrlCard di dalam box 220x220 (overflow ~45px). Flip
          // _qrFailed → _qrView re-render card penuh tanpa kekang tinggi.
          errorWidget: (_, _, _) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_qrFailed) setState(() => _qrFailed = true);
            });
            return const SizedBox(
              width: 220,
              height: 220,
              child: Center(
                child: Icon(
                  Icons.qr_code_2_rounded,
                  size: 40,
                  color: AppColors.slate400,
                ),
              ),
            );
          },
        ),
      );
    }
    return _paymentUrlCard(t);
  }

  /// Card untuk dua kasus: (1) isFake=true (mode pengujian Tokopay), (2)
  /// REAL mode tapi qr_link gagal di-load (defense in depth). Tombol "Buka
  /// Tokopay" launch payment_url di browser eksternal. Polling tetap jalan.
  Widget _paymentUrlCard(TopupRequest t) {
    final url = t.paymentUrl;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColors.bgWash,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.open_in_browser_rounded,
            size: 48,
            color: AppColors.slate800,
          ),
          const SizedBox(height: 10),
          Text(
            t.isFake ? 'Mode pengujian — Buka halaman pembayaran' : 'Buka halaman pembayaran',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppColors.slate800,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Selesaikan pembayaran di browser, lalu kembali ke app. '
            'Saldo akan bertambah otomatis.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: AppColors.slate600,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: url == null
                  ? null
                  : () async {
                      final uri = Uri.tryParse(url);
                      if (uri == null) return;
                      if (!await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      )) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text(
                                'Tidak bisa membuka browser. '
                                'Coba salin link di bawah.',
                              ),
                            ),
                          );
                        }
                      }
                    },
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: const Text(
                'Buka Tokopay',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
