import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../aktif/presentation/my_orders_provider.dart';
import '../../../bidding/data/bidding_mitra_repository.dart';
import '../../../bidding/domain/bidding_order_mitra.dart';
import '../board_detail_provider.dart';
import 'order_action_sheets.dart' show showRatingPelangganSheet;
import 'rincian_pesanan_accordion.dart';

// ════════════════════════════════════════════════════════════════════════
// HandoverPinConfirmSheet — serah terima akhir khusus Jastip multi-lokasi
// (§6 master spec, KOREKSI KE-2 — lihat
// prompts/koreksi-2-handover-pin-masih-salah.md). Dipakai SETELAH semua
// titik pickup sudah check-in (status order 'berjalan', backend sudah
// generate PIN handover 4-digit BARU ke kolom `pin_handover` — TERPISAH
// dari `pin` yang dipakai PIN pertama).
//
// PIN handover di sini CUMA DITAMPILKAN — mitra minta pelanggan sebutkan
// PIN, bandingkan visual dengan yang tampil di layarnya sendiri (persis
// cara kerja PIN order biasa yang sudah ada, TAPI TANPA input/validasi
// server). Sheet ini TIDAK punya form input PIN — cukup swipe konfirmasi
// "Pesanan diserahkan". Endpoint POST /confirm-handover-pin dipanggil
// TANPA body PIN sama sekali.
// ════════════════════════════════════════════════════════════════════════

const String _kHandoverPinSuccessSentinel = 'handover_pin_success';

/// Open modal bottom sheet serah terima akhir (Jastip multi-lokasi).
/// [pinHandover] = PIN 4-digit yang sudah di-generate backend (ditampilkan
/// saja, tidak pernah dikirim balik ke server). Block dismiss/drag — mitra
/// wajib tekan Batal/swipe konfirmasi. Sukses → status order 'selesai' →
/// auto-chain ke RatingPelangganSheet (sama pola dengan showPinConfirmSheet
/// bidding biasa).
void showHandoverPinConfirmSheet(
  BuildContext context,
  String uuid, {
  String? pinHandover,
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
      child: HandoverPinConfirmSheet(
        uuid: uuid,
        pinHandover: pinHandover,
        order: order,
      ),
    ),
  ).then((result) {
    if (result == _kHandoverPinSuccessSentinel && context.mounted) {
      showRatingPelangganSheet(context, uuid);
    }
  });
}

class HandoverPinConfirmSheet extends ConsumerStatefulWidget {
  final String uuid;
  final String? pinHandover;
  final BiddingOrderMitra order;
  const HandoverPinConfirmSheet({
    super.key,
    required this.uuid,
    this.pinHandover,
    required this.order,
  });

  @override
  ConsumerState<HandoverPinConfirmSheet> createState() =>
      _HandoverPinConfirmSheetState();
}

class _HandoverPinConfirmSheetState
    extends ConsumerState<HandoverPinConfirmSheet> {
  bool _submitting = false;
  String? _error;
  bool _success = false;

  Future<void> _submit() async {
    setState(() {
      _submitting = true;
      _error = null;
    });

    // Container global (tidak ikut dispose dengan sheet) — refresh tab
    // Aktif WAJIB jalan walau sheet ketutup saat request, order sudah
    // pindah status di backend begitu response sukses diterima.
    final container = ProviderScope.containerOf(context, listen: false);

    try {
      await ref
          .read(biddingMitraRepositoryProvider)
          .confirmHandoverPin(widget.uuid);
      container.invalidate(myOrdersProvider(null));
      if (!mounted) return;
      ref.invalidate(boardDetailProvider(widget.uuid));
      setState(() {
        _submitting = false;
        _success = true;
      });
    } on ApiException catch (e) {
      // 422 (bukan order multi-lokasi / status tidak sesuai) — status
      // order TIDAK berubah. TIDAK ADA lagi kasus "PIN salah" karena
      // endpoint ini tidak menerima/memvalidasi PIN sama sekali.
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
          _error = 'Gagal menyelesaikan serah terima. Coba lagi.';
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
          child: _success ? _successView() : _formView(),
        ),
      ),
    );
  }

  Widget _formView() {
    final hasPin = widget.pinHandover != null && widget.pinHandover!.isNotEmpty;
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
          'Konfirmasi Serah Terima',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w800,
            color: AppColors.slate800,
          ),
        ),
        const SizedBox(height: 4),
        const Text(
          'Minta pelanggan sebutkan PIN, cocokkan dengan yang tampil di sini, lalu geser untuk selesaikan.',
          style: TextStyle(
            fontSize: 12,
            color: AppColors.slate600,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 16),
        // Rincian Pesanan (Case 21) — accordion "detail (klik buka/tutup)
        // + total" gaya pembukuan resmi, sebelum mitra selesaikan serah
        // terima. Order handover selalu multi-lokasi (pickups.length>1),
        // jadi accordion ini selalu tampil itemized per titik.
        RincianPesananAccordion(order: widget.order),
        const SizedBox(height: 16),
        // PIN handover — TAMPILAN SAJA, tidak ada form input. Kecocokan
        // dicek MANUSIA (mitra dengar pelanggan sebutkan, bandingkan
        // dengan angka di bawah ini).
        Center(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
            decoration: BoxDecoration(
              color: AppColors.bgWash,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.slate200),
            ),
            child: Text(
              hasPin ? widget.pinHandover! : '••••',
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
              label: 'Geser untuk selesaikan',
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
          'Pesanan diserahkan. Order selesai.',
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
            // Pop dengan sentinel — caller (showHandoverPinConfirmSheet)
            // chain .then() ke auto-open RatingPelangganSheet.
            onPressed: () =>
                Navigator.pop(context, _kHandoverPinSuccessSentinel),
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
