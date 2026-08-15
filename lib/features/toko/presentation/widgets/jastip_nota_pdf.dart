import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../domain/jastip_order.dart';
import 'jastip_nota_pdf_builder.dart';

/// Generate & bagikan nota PDF untuk satu order jastip. [tokoNama] boleh
/// kosong kalau gagal diambil (mis. request profil toko gagal) — nota tetap
/// dibuat, cuma baris toko dikosongkan.
///
/// Logika pembangun dokumen (layout, tabel, watermark) ada di
/// `jastip_nota_pdf_builder.dart` — file itu pure Dart, dipisah dari sini
/// supaya bisa di-preview lewat `dart run` tanpa Flutter engine.
Future<void> exportJastipNotaPdf({
  required JastipOrder order,
  String tokoNama = '',
}) async {
  // Logo dimuat sekali, dipakai di header nota — PAKAI logo brand
  // zasha.online (zs-mark.png), BUKAN assets/images/logo.png (itu logo
  // "Zasha Mitra" internal, salah kalau ditampilkan ke pelanggan). Gagal
  // load (mis. asset hilang) tidak boleh gagalkan nota, header cukup
  // tanpa logo.
  pw.MemoryImage? logo;
  try {
    final bytes = await rootBundle.load('assets/images/zs-mark.png');
    logo = pw.MemoryImage(bytes.buffer.asUint8List());
  } catch (_) {
    logo = null;
  }

  final doc = buildJastipNotaDocument(order: order, tokoNama: tokoNama, logo: logo);

  final bytes = await doc.save();
  final fileName = 'nota_zasha_${order.id > 0 ? order.id : order.uuid}.pdf';
  await Printing.sharePdf(bytes: bytes, filename: fileName);
}
