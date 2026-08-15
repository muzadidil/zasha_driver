import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../aktif/presentation/my_orders_provider.dart';
import '../../../bidding/data/bidding_mitra_repository.dart';
import '../../../bidding/domain/bidding_order_mitra.dart';
import '../../../wallet/presentation/wallet_provider.dart';
import '../board_detail_provider.dart';
import 'order_action_sheets.dart' show showRatingPelangganSheet;
import 'rincian_pesanan_accordion.dart';

// ════════════════════════════════════════════════════════════════════════
// PinVerbalConfirmSheet — PIN PERTAMA untuk order Jastip/Ojek (case 14,
// prompts/case-14-pin-pertama-4digit-jastip-ojek.md). BUKAN PIN handover
// (HandoverPinConfirmSheet, case 08) — ini gerbang sepakat→berjalan/selesai
// yang MEMOTONG KOMISI, PIN handover gerbang berjalan→selesai yang TIDAK.
//
// PIN 4-digit di sini TAMPILAN SAJA — mitra minta pelanggan sebutkan,
// cocokkan visual, lalu geser konfirmasi. Endpoint POST /confirm-pin-verbal
// dipanggil TANPA body PIN sama sekali (beda dari PinConfirmSheet/
// confirm-pin yang masih dipakai order Umum & kurir, 6-digit input +
// validasi backend).
// ════════════════════════════════════════════════════════════════════════

const String _kPinVerbalSuccessSentinel = 'pin_verbal_success';

/// Open modal bottom sheet konfirmasi PIN pertama verbal (Jastip/Ojek).
/// [pin] = PIN 4-digit dari `order.pinVerbal` (backend BiddingPresenter,
/// field `pin_verbal`, cuma terisi untuk audience mitra_active + status
/// sepakat + kategori verbal-PIN — lihat §PRIVACY RULES poin 1
/// pengecualian). Beda dari PIN 6-digit kategori Umum yang memang TIDAK
/// PERNAH dikirim ke mitra. Kalau null (mis. order lama sebelum field ini
/// ada, atau race condition fetch), sheet fallback ke placeholder '••••'.
void showPinVerbalConfirmSheet(
  BuildContext context,
  String uuid, {
  String? pin,
  required BiddingOrderMitra order,
}) {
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
      child: PinVerbalConfirmSheet(uuid: uuid, pin: pin, order: order),
    ),
  ).then((result) {
    if (result == _kPinVerbalSuccessSentinel && context.mounted) {
      showRatingPelangganSheet(context, uuid);
    }
  });
}

class PinVerbalConfirmSheet extends ConsumerStatefulWidget {
  final String uuid;
  final String? pin;
  final BiddingOrderMitra order;
  const PinVerbalConfirmSheet({
    super.key,
    required this.uuid,
    this.pin,
    required this.order,
  });

  @override
  ConsumerState<PinVerbalConfirmSheet> createState() =>
      _PinVerbalConfirmSheetState();
}

class _PinVerbalConfirmSheetState
    extends ConsumerState<PinVerbalConfirmSheet> {
  bool _submitting = false;
  String? _error;
  ConfirmPinResult? _result;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });

    // Container global (tidak ikut dispose dengan sheet) — refresh saldo
    // WAJIB jalan walau sheet ketutup saat request, komisi sudah kepotong
    // di backend begitu response sukses diterima.
    final container = ProviderScope.containerOf(context, listen: false);

    try {
      final res = await ref
          .read(biddingMitraRepositoryProvider)
          .confirmPinVerbal(widget.uuid);
      container.invalidate(walletProvider);
      if (!mounted) return;
      ref.invalidate(boardDetailProvider(widget.uuid));
      ref.invalidate(myOrdersProvider(null));
      setState(() {
        _submitting = false;
        _result = res;
      });
    } on ApiException catch (e) {
      // 422 (kategori bukan jastip/ojek / status tidak sesuai / saldo
      // kurang) — saldo & status order TIDAK berubah.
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
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        decoration: const BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        // Rincian Pesanan (Case 21) bisa panjang untuk order banyak
        // item/lokasi — scroll supaya tidak overflow di layar pendek.
        child: SingleChildScrollView(
          child: _result != null ? _successView() : _formView(),
        ),
      ),
    );
  }

  Widget _formView() {
    final hasPin = widget.pin != null && widget.pin!.isNotEmpty;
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
              color: AppColors.success.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Icon(
              Icons.pin_outlined,
              size: 32,
              color: AppColors.success,
            ),
          ),
        ),
        const SizedBox(height: 14),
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
          'Minta pelanggan sebutkan PIN, cocokkan dengan yang tampil di sini, lalu geser. Komisi 5% akan dipotong dari saldomu.',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.slate600,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        // Rincian Pesanan (Case 21) — accordion "detail (klik buka/tutup)
        // + total" gaya pembukuan resmi, sebelum mitra konfirmasi PIN.
        RincianPesananAccordion(order: widget.order),
        const SizedBox(height: 16),
        // PIN — TAMPILAN SAJA, tidak ada form input. Kecocokan dicek
        // MANUSIA (mitra dengar pelanggan sebutkan, bandingkan dengan
        // angka di bawah ini).
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            decoration: BoxDecoration(
              color: AppColors.bgWash,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.slate200),
            ),
            child: Text(
              hasPin ? widget.pin! : '••••',
              style: const TextStyle(
                fontSize: 36,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w800,
                letterSpacing: 10,
                color: AppColors.slate800,
              ),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(
            _error!,
            style: const TextStyle(fontSize: 12, color: AppColors.danger),
          ),
        ],
        const SizedBox(height: 20),
        IgnorePointer(
          ignoring: _submitting,
          child: Opacity(
            opacity: _submitting ? 0.5 : 1,
            child: SlideToConfirm(
              label: 'Geser untuk konfirmasi',
              onConfirmed: _submit,
            ),
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _submitting ? null : () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: AppColors.slate600),
            child: const Text('Batal'),
          ),
        ),
        if (_submitting) ...[
          const SizedBox(height: 10),
          const Center(
            child: SizedBox(
              height: 20,
              width: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        ],
      ],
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
        const Text(
          'PIN diterima. Komisi sudah dipotong.',
          textAlign: TextAlign.center,
          style: TextStyle(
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
              _row('Komisi dipotong', Formatters.rupiah(res.komisiDipotong),
                  color: AppColors.danger),
              const SizedBox(height: 6),
              _row('Saldo sekarang', Formatters.rupiah(res.saldo),
                  color: AppColors.slate800, bold: true),
            ],
          ),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            // Pop dengan sentinel — caller (showPinVerbalConfirmSheet)
            // chain .then() ke auto-open RatingPelangganSheet.
            onPressed: () =>
                Navigator.pop(context, _kPinVerbalSuccessSentinel),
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

  Widget _row(String label, String value,
          {Color color = AppColors.slate800, bool bold = false}) =>
      Row(
        children: [
          Expanded(
            child: Text(
              label,
              style:
                  const TextStyle(fontSize: 12, color: AppColors.slate600),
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
