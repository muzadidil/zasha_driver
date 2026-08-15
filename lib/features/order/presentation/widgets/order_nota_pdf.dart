import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../toko/presentation/widgets/jastip_nota_pdf_builder.dart';
import '../../../bidding/domain/bidding_order_mitra.dart';

/// Generate & bagikan nota PDF untuk order jasa umum (non-jastip katalog).
///
/// Rincian item diambil dari tabel `rincian` yang pelanggan isi saat posting
/// order ([{keterangan, nominal}]). Kalau rincian kosong, nota tetap dibuat
/// dengan 1 baris deskripsi order. Biaya jasa = harga_sepakat (fallback
/// harga_ajuan sebelum deal).
Future<void> exportOrderNotaPdf({
  required BiddingOrderMitra order,
  String mitraNama = '',
}) async {
  pw.MemoryImage? logo;
  try {
    final bytes = await rootBundle.load('assets/images/zs-mark.png');
    logo = pw.MemoryImage(bytes.buffer.asUint8List());
  } catch (_) {
    logo = null;
  }

  final doc = buildNotaDocument(
    data: buildOrderNotaData(order, mitraNama: mitraNama),
    logo: logo,
  );

  final bytes = await doc.save();
  final kode = (order.id ?? 0) > 0 ? '${order.id}' : order.uuid;
  await Printing.sharePdf(bytes: bytes, filename: 'nota_zasha_$kode.pdf');
}

/// Map order jasa → [NotaData] generik. Dipisah dari export supaya bisa
/// di-preview/unit-test tanpa Flutter engine.
NotaData buildOrderNotaData(BiddingOrderMitra order, {String mitraNama = ''}) {
  final items = <NotaItemRow>[];
  var totalRincian = 0;

  // Tabel rincian dari pelanggan: [{keterangan, nominal}] — parsing defensif,
  // shape sama dgn _rincianContent di order_detail_screen.
  final rincian = order.rincian;
  if (rincian is List) {
    for (final item in rincian) {
      if (item is! Map) continue;
      final ket = (item['keterangan'] ?? '').toString().trim();
      final nominal = _asInt(item['nominal']);
      if (ket.isEmpty && nominal == 0) continue;
      totalRincian += nominal;
      items.add(NotaItemRow(
        nama: ket.isEmpty ? '—' : ket,
        subtotal: nominal,
      ));
    }
  }

  // Tanpa rincian → 1 baris ringkasan pekerjaan supaya nota tidak kosong.
  if (items.isEmpty) {
    final desc = (order.title ?? order.deskripsi ?? order.kategori.nama).trim();
    items.add(NotaItemRow(
      nama: desc.isEmpty ? order.kategori.nama : desc,
      subtotal: 0,
    ));
  }

  final biayaJasa = order.hargaSepakat ?? order.hargaAjuan;
  final biayaLabel =
      order.hargaSepakat != null ? 'Biaya Jasa' : 'Harga Ajuan';

  return NotaData(
    judul: 'NOTA PESANAN',
    orderKode: (order.id ?? 0) > 0 ? '${order.id}' : order.uuid,
    tanggal: order.createdAt,
    items: items,
    totals: [
      if (totalRincian > 0) NotaTotalRow('Total Rincian', totalRincian),
      NotaTotalRow(biayaLabel, biayaJasa),
      NotaTotalRow('Grand Total', totalRincian + biayaJasa, bold: true),
    ],
    pelanggan: order.pelanggan.nama,
    alamat: order.alamat ?? order.alamatArea ?? '',
    tokoMitra: mitraNama,
    // Pisah tanggal-jam pakai koma, BUKAN Formatters.tanggalWaktu — format
    // itu mengandung '·' yang tidak punya glyph di font bawaan PDF.
    jadwal: order.jadwalMulai != null
        ? '${Formatters.tanggal(order.jadwalMulai!)}, '
            '${Formatters.waktu(order.jadwalMulai!)}'
        : '',
  );
}

int _asInt(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toInt();
  return int.tryParse(v.toString()) ?? 0;
}
