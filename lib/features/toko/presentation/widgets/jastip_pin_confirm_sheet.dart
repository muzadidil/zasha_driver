import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../order/presentation/widgets/order_action_sheets.dart'
    show showRatingPelangganSheet;
import '../../../wallet/presentation/wallet_provider.dart';
import '../../data/jastip_repository.dart';
import '../jastip_detail_provider.dart';

// ════════════════════════════════════════════════════════════════════════
// Sheet konfirmasi selesai khusus JASTIP — endpoint TERPISAH dari bidding
// biasa (POST /v1/zasha/jastip/orders/{uuid}/confirm-pin, guard status
// 'berjalan'). TANPA PIN (dihapus 4 Agustus 2026, keputusan Muzadidil —
// disamakan Gojek: cukup tap konfirmasi manual, tidak ada kode).
//
// JANGAN reuse PinConfirmSheet (order_action_sheets.dart) — itu khusus
// bidding biasa (guard status 'sepakat'), order jastip yang sudah di
// 'berjalan' akan SELALU ditolak backend kalau pakai sheet itu.
// ════════════════════════════════════════════════════════════════════════

const String _kJastipSelesaiSuccessSentinel = 'jastip_selesai_success';

/// Open modal bottom sheet konfirmasi "pesanan selesai" untuk order JASTIP.
///
/// Block dismiss/drag — mitra wajib tekan tombol Batal/Konfirmasi.
/// Sukses → backend set status 'selesai' + potong komisi → auto-chain ke
/// RatingPelangganSheet (sama pola dengan showPinConfirmSheet bidding).
void showJastipPinConfirmSheet(BuildContext context, String uuid) {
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
      child: JastipPinConfirmSheet(uuid: uuid),
    ),
  ).then((result) {
    if (result == _kJastipSelesaiSuccessSentinel && context.mounted) {
      showRatingPelangganSheet(context, uuid);
    }
  });
}

class JastipPinConfirmSheet extends ConsumerStatefulWidget {
  final String uuid;
  const JastipPinConfirmSheet({super.key, required this.uuid});

  @override
  ConsumerState<JastipPinConfirmSheet> createState() =>
      _JastipPinConfirmSheetState();
}

class _JastipPinConfirmSheetState
    extends ConsumerState<JastipPinConfirmSheet> {
  bool _submitting = false;
  String? _error;
  bool _success = false;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });

    // Container global (tidak ikut dispose dengan sheet) untuk refresh
    // saldo + detail order — WAJIB jalan walau sheet ketutup saat request,
    // karena komisi sudah kepotong di backend begitu response 200 diterima.
    final container = ProviderScope.containerOf(context, listen: false);

    try {
      await ref.read(jastipRepositoryProvider).confirmPin(widget.uuid);
      container.invalidate(walletProvider);
      // Optimistic local update (sama pola dgn tombol "Proses Belanja") —
      // BUKAN ref.invalidate(jastipDetailProvider) yang akan refetch dari
      // API dan berisiko AsyncError kalau order belum ke-index ulang
      // (race) di endpoint list. applyStatus null-safe & instan.
      container
          .read(jastipDetailProvider(widget.uuid).notifier)
          .applyStatus('selesai');
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _success = true;
      });
    } on ApiException catch (e) {
      // Guard anti-dobel-potong backend: kalau order TERNYATA sudah
      // 'selesai' (mis. dobel-tap, atau sheet kebuka ulang setelah order
      // sudah dikonfirmasi lewat request sebelumnya), jangan tampilkan
      // pesan error teknis mentah — order-nya memang sudah beres, komisi
      // sudah kepotong sekali dengan benar. Tampilkan sebagai sukses saja.
      final sudahSelesai = e.message.contains("Status saat ini: 'selesai'");
      if (mounted) {
        if (sudahSelesai) {
          container.invalidate(walletProvider);
          container
              .read(jastipDetailProvider(widget.uuid).notifier)
              .applyStatus('selesai');
          setState(() {
            _submitting = false;
            _success = true;
          });
        } else {
          // 422 lain (status belum berjalan / saldo kurang, dll) — saldo &
          // status TIDAK berubah. Tampilkan pesan backend apa adanya.
          setState(() {
            _submitting = false;
            _error = e.message;
          });
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _submitting = false;
          _error = 'Gagal konfirmasi. Coba lagi.';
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
        child: _success ? _successView() : _formView(),
      ),
    );
  }

  Widget _formView() {
    return Column(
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
        Center(
          child: Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppColors.gold.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(
              Icons.shopping_bag_outlined,
              size: 32,
              color: AppColors.gold,
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Konfirmasi Pesanan Selesai',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.slate800,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Tekan konfirmasi setelah barang diserahkan ke pelanggan. Komisi 5% dari ongkir akan dipotong dari saldomu.',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.slate600,
            height: 1.4,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(
            _error!,
            style: const TextStyle(fontSize: 12, color: AppColors.danger),
          ),
        ],
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed:
                    _submitting ? null : () => Navigator.pop(context),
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
    );
  }

  Widget _successView() {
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
        const Text(
          'Pesanan selesai. Komisi sudah dipotong.',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w800,
            color: AppColors.slate800,
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            // Pop dengan sentinel — caller (showJastipPinConfirmSheet) chain
            // .then() ke auto-open RatingPelangganSheet.
            onPressed: () =>
                Navigator.pop(context, _kJastipSelesaiSuccessSentinel),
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
}
