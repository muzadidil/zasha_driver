import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import '../../../bidding/domain/bidding_order_mitra.dart';

// ════════════════════════════════════════════════════════════════════════
// RincianPesananAccordion — kartu "detail (klik buka/tutup) + total" gaya
// pembukuan resmi (Case 21), dipakai di sheet konfirmasi PIN (verbal &
// handover) sebelum mitra selesaikan order. Pola SAMA PERSIS dengan
// _ItemPesananCard/_NotaList (toko jastip, pesanan_toko_detail_screen.dart)
// — sengaja TIDAK ada breakdown ongkir per lokasi (dikonfirmasi user: cukup
// 1 baris Ongkir gabungan, bukan per titik — beda dari "Rincian Belanja"
// per lokasi yang memang sudah ada datanya dari Case 03).
//
// Order dengan `pickups` terisi (Jastip form biasa, 1 atau >1 titik) →
// tampil itemized per lokasi + Total Produk. Order tanpa pickups (Ojek,
// Kurir, kategori Umum) → cuma baris Ongkir + Grand Total, tidak ada
// rincian barang (memang tidak ada data belanja untuk kategori ini).
// ════════════════════════════════════════════════════════════════════════

class RincianPesananAccordion extends StatefulWidget {
  final BiddingOrderMitra order;
  const RincianPesananAccordion({super.key, required this.order});

  @override
  State<RincianPesananAccordion> createState() =>
      _RincianPesananAccordionState();
}

class _RincianPesananAccordionState extends State<RincianPesananAccordion> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final totalProduk =
        o.pickups.fold<int>(0, (sum, p) => sum + p.totalItems);
    final ongkir = o.hargaSepakat ?? o.hargaAjuan;
    final grandTotal = totalProduk + ongkir;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.bgWash,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(10),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Rincian Pesanan',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppColors.slate800,
                    ),
                  ),
                ),
                Text(
                  Formatters.rupiah(grandTotal),
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.slate800,
                  ),
                ),
                const SizedBox(width: 4),
                AnimatedRotation(
                  turns: _expanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: AppColors.slate400,
                  ),
                ),
              ],
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 10),
              child: _detail(o, totalProduk, ongkir, grandTotal),
            ),
            crossFadeState:
                _expanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 200),
            sizeCurve: Curves.easeInOut,
          ),
        ],
      ),
    );
  }

  Widget _detail(
    BiddingOrderMitra o,
    int totalProduk,
    int ongkir,
    int grandTotal,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (o.pickups.isNotEmpty) ...[
          for (int i = 0; i < o.pickups.length; i++) ...[
            if (i > 0) const SizedBox(height: 10),
            _pickupBlock(i + 1, o.pickups[i]),
          ],
          const Divider(height: 20, color: AppColors.slate200),
          _totalRow('Total Produk', Formatters.rupiah(totalProduk)),
          const SizedBox(height: 6),
        ],
        _totalRow('Ongkir', Formatters.rupiah(ongkir)),
        const SizedBox(height: 8),
        const Divider(height: 1, color: AppColors.slate200),
        const SizedBox(height: 8),
        _totalRow('Grand Total', Formatters.rupiah(grandTotal),
            bold: true, color: AppColors.slate800),
        const SizedBox(height: 6),
        _totalRow('Potongan komisi mitra (5%)',
            '- ${Formatters.rupiah(o.komisi.round())}',
            color: AppColors.danger),
      ],
    );
  }

  Widget _pickupBlock(int no, OrderPickupRef pickup) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '$no. ${pickup.alamat}',
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: AppColors.slate800,
          ),
        ),
        if (pickup.items.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 3, left: 12),
            child: Text(
              'Tidak ada rincian item.',
              style: TextStyle(fontSize: 11.5, color: AppColors.slate400),
            ),
          )
        else
          Padding(
            padding: const EdgeInsets.only(top: 3, left: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: pickup.items
                  .map((item) => Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                '${item.namaItem} ×${item.qty}',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.slate600,
                                ),
                              ),
                            ),
                            Text(
                              Formatters.rupiah(item.subtotal),
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: AppColors.slate600,
                              ),
                            ),
                          ],
                        ),
                      ))
                  .toList(),
            ),
          ),
      ],
    );
  }

  Widget _totalRow(String label, String value,
      {bool bold = false, Color color = AppColors.slate600}) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: bold ? FontWeight.w800 : FontWeight.w600,
              color: bold ? color : AppColors.slate600,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: bold ? 14 : 12.5,
            fontWeight: bold ? FontWeight.w800 : FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}
