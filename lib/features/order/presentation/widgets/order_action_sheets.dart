import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../aktif/presentation/my_orders_provider.dart';
import '../../../bidding/data/bidding_mitra_repository.dart';
import '../../../bidding/domain/bidding_order_mitra.dart';
import '../../../wallet/presentation/wallet_provider.dart';
import '../board_detail_provider.dart';

// ════════════════════════════════════════════════════════════════════════
// Shared action sheets / helpers untuk order detail & tracking.
//
// SATU sumber kebenaran biar logika confirmPin (pemotongan komisi) tidak
// dobel. Dipakai di:
//  - tracking_screen.dart (tab Aktif → tracking)
//  - order_detail_screen.dart (papan → detail order, pemenang sepakat)
// ════════════════════════════════════════════════════════════════════════

/// Tracker UUID order yang sudah di-rate mitra di session ini.
///
/// In-memory only (tidak persist) — tujuan: setelah submit rating sukses,
/// UI langsung switch ke state "Sudah dinilai" tanpa nunggu API field
/// baru. Restart app → kosong lagi, tapi attempt rate ulang akan dapat
/// 422 dari backend (proteksi server-side tetap utama).
final ratedOrdersProvider = StateProvider<Set<String>>((_) => <String>{});

/// Open modal bottom sheet untuk konfirmasi PIN pelanggan.
///
/// Block dismiss/drag — user wajib press tombol Batal/Konfirmasi.
///
/// AUTO-OPEN rating sheet setelah PIN sukses — backend sekarang langsung
/// set status=SELESAI sehabis confirmPin, jadi tidak perlu nunggu user
/// tap tombol terpisah. Sheet rating muncul otomatis chained dari sheet
/// PIN ini (Navigator.pop kirim sentinel `_kPinSuccessSentinel`).
const String _kPinSuccessSentinel = 'pin_success';

void showPinConfirmSheet(BuildContext context, String uuid) {
  showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    isDismissible: false,
    enableDrag: false,
    builder: (sheetCtx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
      ),
      child: PinConfirmSheet(uuid: uuid),
    ),
  ).then((result) {
    if (result == _kPinSuccessSentinel && context.mounted) {
      showRatingPelangganSheet(context, uuid);
    }
  });
}

/// Open modal bottom sheet untuk rating pelanggan (sehabis order selesai).
///
/// Dipanggil otomatis dari showPinConfirmSheet, atau manual dari tombol
/// "Beri Nilai" di bottom panel (tracking + order_detail) kalau user
/// tutup sheet auto tanpa kasih rating.
void showRatingPelangganSheet(BuildContext context, String uuid) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetCtx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(sheetCtx).viewInsets.bottom,
      ),
      child: RatingPelangganSheet(uuid: uuid),
    ),
  );
}

// NOTE: helper `confirmSelesaiOrder` dihapus seiring alur baru — backend
// confirmPin sekarang langsung set status SELESAI (tidak via berjalan),
// jadi tombol "Tandai Selesai" terpisah tidak diperlukan. Endpoint
// /selesai backend masih ada (untuk legacy data berjalan), tapi tidak
// dipanggil dari UI baru.

// ════════════════════════════════════════════════════════════════════════
// PinConfirmSheet
// ════════════════════════════════════════════════════════════════════════

/// Sheet konfirmasi PIN pelanggan. SATU SUMBER KEBENARAN untuk
/// pemotongan komisi.
///
/// Keselamatan komisi:
///  - Tombol "Konfirmasi" DISABLE saat _submitting (no double-submit).
///  - PopScope(canPop: !_submitting) BLOK back Android di tengah submit
///    biar sheet tidak accidental close saat komisi diproses.
///  - confirmPin = satu-satunya pemotong komisi. Sukses (200) → state
///    backend pindah ke berjalan + komisi kepotong. Gagal (422) → state
///    & saldo backend TIDAK berubah; sheet tampilkan error message.
///  - Sukses → invalidate boardDetail + myOrders(null) + wallet biar
///    UI lain (tracking, tab Aktif, saldo) sinkron.
class PinConfirmSheet extends ConsumerStatefulWidget {
  final String uuid;
  const PinConfirmSheet({super.key, required this.uuid});

  @override
  ConsumerState<PinConfirmSheet> createState() => _PinConfirmSheetState();
}

class _PinConfirmSheetState extends ConsumerState<PinConfirmSheet> {
  final _ctrl = TextEditingController();
  bool _submitting = false;
  String? _error;
  String? _success;
  ConfirmPinResult? _result;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final pin = _ctrl.text.trim();
    if (pin.length != 6 || int.tryParse(pin) == null) {
      setState(() => _error = 'PIN harus 6 digit angka.');
      return;
    }

    setState(() {
      _submitting = true;
      _error = null;
    });

    // Container global (tidak ikut dispose dengan sheet) untuk refresh saldo
    // yang WAJIB jalan walau sheet ketutup saat request — komisi sudah
    // kepotong di backend, saldo harus tetap sinkron.
    final container = ProviderScope.containerOf(context, listen: false);

    try {
      final res = await ref
          .read(biddingMitraRepositoryProvider)
          .confirmPin(widget.uuid, pin); // STRING — sesuai backend
      // Saldo kritis: refresh via container — aman walau sheet sudah tutup.
      container.invalidate(walletProvider);
      // Sisanya (refresh detail + tab aktif + setState) menyentuh UI sheet —
      // skip aman kalau sheet sudah ketutup; polling 3 detik akan menyusul.
      if (!mounted) return;
      ref.invalidate(boardDetailProvider(widget.uuid));
      ref.invalidate(myOrdersProvider(null));
      setState(() {
        _submitting = false;
        _result = res;
        _success = 'PIN diterima. Komisi sudah dipotong.';
      });
    } on ApiException catch (e) {
      // 422 (PIN salah / saldo kurang) — saldo TIDAK kepotong, status TIDAK
      // berubah. Tampilkan pesan backend apa adanya.
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Gagal konfirmasi PIN. Coba lagi.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_submitting,
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        child: _result != null
            ? _successView()
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 20),
                      decoration: BoxDecoration(
                        color: AppColors.slate200,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const Text(
                    'Konfirmasi PIN Pelanggan',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Minta PIN 6 digit dari pelanggan, lalu input di sini. Komisi 5% akan dipotong dari saldomu.',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.slate600,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _ctrl,
                    enabled: !_submitting,
                    keyboardType: TextInputType.number,
                    textAlign: TextAlign.center,
                    maxLength: 6,
                    autofocus: true,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                      LengthLimitingTextInputFormatter(6),
                    ],
                    style: const TextStyle(
                      fontSize: 32,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w800,
                      letterSpacing: 8,
                      color: AppColors.slate800,
                    ),
                    onChanged: (_) {
                      if (_error != null) setState(() => _error = null);
                    },
                    decoration: InputDecoration(
                      hintText: '••••••',
                      hintStyle: const TextStyle(
                        letterSpacing: 8,
                        color: AppColors.slate400,
                      ),
                      counterText: '',
                      errorText: _error,
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _submitting
                              ? null
                              : () => Navigator.pop(context),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            side: const BorderSide(color: AppColors.slate200),
                            foregroundColor: AppColors.slate600,
                          ),
                          child: const Text('Batal'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _submitting ? null : _submit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.success,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: _submitting
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Text(
                                  'Konfirmasi',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _successView() {
    final res = _result!;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Center(
          child: Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.only(bottom: 20),
            decoration: BoxDecoration(
              color: AppColors.slate200,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            color: AppColors.success.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: const Icon(
            Icons.check_circle_rounded,
            size: 36,
            color: AppColors.success,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          _success ?? 'PIN diterima.',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppColors.slate800,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.bgWash,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              _row(
                'Komisi dipotong',
                Formatters.rupiah(res.komisiDipotong),
                color: AppColors.danger,
              ),
              const SizedBox(height: 6),
              _row(
                'Saldo sekarang',
                Formatters.rupiah(res.saldo),
                color: AppColors.slate800,
                bold: true,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            // Pop dengan sentinel — caller (showPinConfirmSheet) chain
            // .then() ke auto-open RatingPelangganSheet. Jadi flow PIN
            // sukses → langsung bintang & review, no manual tap.
            onPressed: () => Navigator.pop(context, _kPinSuccessSentinel),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.navy,
              padding: const EdgeInsets.symmetric(vertical: 14),
            ),
            child: const Text(
              'Tutup',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ],
    );
  }

  Widget _row(
    String label,
    String value, {
    Color color = AppColors.slate800,
    bool bold = false,
  }) => Row(
    children: [
      Expanded(
        child: Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.slate600),
        ),
      ),
      Text(
        value,
        style: TextStyle(
          fontSize: 14,
          fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
          color: color,
        ),
      ),
    ],
  );
}

// ════════════════════════════════════════════════════════════════════════
// BatalSheet
// ════════════════════════════════════════════════════════════════════════

/// Sheet untuk membatalkan order sebelum PIN dikonfirmasi.
/// Refresh: boardDetail + myOrders(null) + myOrders(batal).
class BatalSheet extends ConsumerStatefulWidget {
  final String uuid;
  const BatalSheet({super.key, required this.uuid});

  @override
  ConsumerState<BatalSheet> createState() => _BatalSheetState();
}

class _BatalSheetState extends ConsumerState<BatalSheet> {
  final _ctrl = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final reason = _ctrl.text.trim();
    if (reason.isEmpty) {
      setState(() => _error = 'Alasan wajib diisi.');
      return;
    }
    if (reason.length > 500) {
      setState(() => _error = 'Alasan maksimal 500 karakter.');
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ref.read(biddingMitraRepositoryProvider).batal(widget.uuid, reason);
      // Sheet bisa ketutup selama request → guard sebelum sentuh ref/UI.
      // Tidak ada efek kritis di sini (board/myOrders di-cover polling).
      if (!mounted) return;
      ref.invalidate(boardDetailProvider(widget.uuid));
      ref.invalidate(myOrdersProvider(null));
      ref.invalidate(myOrdersProvider(BiddingOrderMitra.statusBatal));
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Order dibatalkan.'),
          backgroundColor: AppColors.warning,
        ),
      );
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Gagal membatalkan order. Coba lagi.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: AppColors.slate200,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const Text(
            'Batalkan Order',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.danger,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Hanya bisa batal sebelum PIN dikonfirmasi. Tulis alasan singkat (mis. pelanggan tidak datang).',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.slate600,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _ctrl,
            enabled: !_submitting,
            maxLines: 3,
            maxLength: 500,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText:
                  'Contoh: Pelanggan tidak datang di lokasi sesuai janji.',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _submitting ? null : () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    side: const BorderSide(color: AppColors.slate200),
                    foregroundColor: AppColors.slate600,
                  ),
                  child: const Text('Tutup'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: _submitting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Batalkan',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ════════════════════════════════════════════════════════════════════════
// RatingPelangganSheet
// ════════════════════════════════════════════════════════════════════════

/// Sheet rating mitra → pelanggan. Endpoint POST
/// /v1/bidding/orders/{uuid}/rate-pelanggan. Backend validate order
/// status=selesai + pemenang + belum pernah rate.
///
/// Sukses → tandai uuid di [ratedOrdersProvider] (in-memory) + invalidate
/// boardDetail & myOrders(selesai). Bottom panel auto switch ke
/// "Sudah dinilai".
///
/// Error 422 (sudah dinilai / belum selesai / dll) → tampilkan pesan
/// backend apa adanya. JANGAN crash. Defensive: kalau message
/// mengandung kata "sudah" / "already", anggap rated → tandai juga.
class RatingPelangganSheet extends ConsumerStatefulWidget {
  final String uuid;
  const RatingPelangganSheet({super.key, required this.uuid});

  @override
  ConsumerState<RatingPelangganSheet> createState() =>
      _RatingPelangganSheetState();
}

class _RatingPelangganSheetState extends ConsumerState<RatingPelangganSheet> {
  final _komentarCtrl = TextEditingController();
  int _bintang = 5;
  bool _submitting = false;
  String? _error;

  /// Ulasan cepat yang sedang dipilih (mode radio, lihat QuickReplyChips).
  /// Isinya ikut ditulis ke _komentarCtrl supaya TIDAK perlu kolom baru di
  /// backend — tetap satu string `komentar` seperti sebelumnya.
  String? _ulasanCepat;

  /// Tap chip: isi/kosongkan kolom komentar. Kalau user sudah mengetik
  /// manual sesuatu yang BUKAN hasil chip, jangan ditimpa diam-diam —
  /// chip hanya menambah di baris baru.
  void _pilihUlasanCepat(String? teks) {
    final manual = _komentarCtrl.text.trim() == (_ulasanCepat ?? '')
        ? ''
        : _komentarCtrl.text.trim();

    setState(() {
      _ulasanCepat = teks;
      _error = null;
      _komentarCtrl.text = [?teks, if (manual.isNotEmpty) manual].join('\n');
      _komentarCtrl.selection = TextSelection.fromPosition(
        TextPosition(offset: _komentarCtrl.text.length),
      );
    });
  }

  @override
  void dispose() {
    _komentarCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final komentar = _komentarCtrl.text.trim();
    if (komentar.length > 500) {
      setState(() => _error = 'Komentar maksimal 500 karakter.');
      return;
    }

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    // Container global (tak ikut dispose dgn sheet) supaya penanda "sudah
    // dinilai" tetap tersimpan walau sheet ketutup saat request.
    final container = ProviderScope.containerOf(context, listen: false);

    setState(() {
      _submitting = true;
      _error = null;
    });

    try {
      await ref
          .read(biddingMitraRepositoryProvider)
          .ratePelanggan(
            widget.uuid,
            _bintang,
            komentar.isEmpty ? null : komentar,
          );
      // Tandai rated via container — WAJIB persist walau sheet ketutup,
      // supaya UI tidak menyuruh user menilai ulang.
      _markRatedWith(container);
      // Refresh detail + tab selesai menyentuh UI sheet — skip aman kalau
      // sheet sudah ketutup; data statis, tidak ada yang ditunggu lagi.
      if (!mounted) return;
      ref.invalidate(boardDetailProvider(widget.uuid));
      ref.invalidate(myOrdersProvider(BiddingOrderMitra.statusSelesai));
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Terima kasih, nilai terkirim.'),
          backgroundColor: AppColors.success,
        ),
      );
    } on ApiException catch (e) {
      // Defensive: kalau backend bilang "sudah dinilai" / similar,
      // tandai rated lokal biar UI gak nyuruh user rate ulang.
      final lower = e.message.toLowerCase();
      if (lower.contains('sudah') || lower.contains('already')) {
        _markRatedWith(container);
      }
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = e.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Gagal kirim rating. Coba lagi.';
        });
      }
    }
  }

  /// Tandai order ini sudah dinilai. Pakai [container] (bukan widget `ref`)
  /// supaya aman dipanggil setelah await walau sheet sudah ke-dispose.
  void _markRatedWith(ProviderContainer container) {
    final notifier = container.read(ratedOrdersProvider.notifier);
    notifier.state = {...notifier.state, widget.uuid};
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 20),
              decoration: BoxDecoration(
                color: AppColors.slate200,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const Center(
            child: Text(
              'Nilai Pelanggan',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
          ),
          const SizedBox(height: 4),
          const Center(
            child: Text(
              'Order tuntas! Bantu mitra lain dengan kasih nilai jujur.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.slate600,
                height: 1.4,
              ),
            ),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(5, (i) {
              final filled = i < _bintang;
              return GestureDetector(
                // Ganti bintang → daftar ulasan cepat ikut berubah, jadi
                // pilihan lama dibatalkan (bisa jadi sudah tidak ada di
                // daftar baru).
                onTap: _submitting
                    ? null
                    : () {
                        setState(() => _bintang = i + 1);
                        _pilihUlasanCepat(null);
                      },
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Icon(
                    filled ? Icons.star_rounded : Icons.star_outline_rounded,
                    size: 42,
                    color: AppColors.gold,
                  ),
                ),
              );
            }),
          ),
          const SizedBox(height: 14),
          QuickReplyChips(
            options: QuickReview.untukPelanggan(_bintang),
            selected: _ulasanCepat,
            enabled: !_submitting,
            onSelected: _pilihUlasanCepat,
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _komentarCtrl,
            enabled: !_submitting,
            maxLines: 3,
            maxLength: 500,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              hintText: 'Tulis review singkat (opsional)...',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _submitting ? null : () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    side: const BorderSide(color: AppColors.slate200),
                    foregroundColor: AppColors.slate600,
                  ),
                  child: const Text('Nanti'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _submitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.navy,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: _submitting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text(
                          'Kirim',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
