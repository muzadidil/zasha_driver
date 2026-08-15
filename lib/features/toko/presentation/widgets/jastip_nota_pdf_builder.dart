import 'package:zasha_core/zasha_core.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../../domain/jastip_order.dart';

/// Logika pure pembangun dokumen PDF nota — SENGAJA tidak import apa pun
/// dari `package:flutter` (cuma `pdf`+`intl`, keduanya pure Dart).
/// Tujuan: bisa di-render/preview lewat `dart run` biasa tanpa perlu build
/// APK Android (5-10 menit tiap kali), dan bisa di-unit-test tanpa widget
/// test harness. I/O (load asset logo, share PDF) tetap di
/// `jastip_nota_pdf.dart` — file itu yang dipanggil dari UI mitra.
///
/// Struktur generik (`NotaData`) dipakai dua adapter:
///  - [buildJastipNotaDocument] — order jastip katalog (items + varian)
///  - nota order jasa umum (rincian tabel pelanggan) via [buildNotaDocument]
///    langsung dari caller (lihat `order_nota_pdf.dart`).

const navy = PdfColor.fromInt(0xFF1F2F65);
const gold = PdfColor.fromInt(0xFFC9A227);
const slate600 = PdfColor.fromInt(0xFF475569);
const slate200 = PdfColor.fromInt(0xFFE2E8F0);

const alamatToko =
    'Jl. Seokarno Hatta, Dusun. Krajan, Desa Karangsono, Bangsalsari';

/// Ukuran kertas printer nota thermal 58mm (lebar cetak riil ~50mm pada
/// kebanyakan printer). Tinggi `double.infinity` — halaman auto-tinggi
/// mengikuti panjang konten (pola standar roll receipt di package `pdf`,
/// sama seperti `PdfPageFormat.roll57` bawaan, cuma margin diperkecil
/// karena ruang cetak sudah sempit).
final notaFormat = PdfPageFormat(
  58 * PdfPageFormat.mm,
  double.infinity,
  marginAll: 3 * PdfPageFormat.mm,
);

/// Satu baris sub-detail item ("Sambal : Iya, Dikit Ajah (+Rp500)").
/// Titik dua dirender sejajar (kolom label fixed-width).
class NotaSubRow {
  final String label;
  final String value;
  const NotaSubRow(this.label, this.value);
}

/// Satu baris item nota (nama + qty + subtotal + sub-detail opsional).
class NotaItemRow {
  final String nama;
  final String qtyLabel; // mis. "x1" — boleh '' (baris rincian tanpa qty)
  final int subtotal;
  final List<NotaSubRow> subs;
  const NotaItemRow({
    required this.nama,
    this.qtyLabel = '',
    required this.subtotal,
    this.subs = const [],
  });
}

/// Baris ringkasan bawah (Total Produk / Ongkir / Grand Total).
class NotaTotalRow {
  final String label;
  final int nominal;
  final bool bold;
  const NotaTotalRow(this.label, this.nominal, {this.bold = false});
}

/// Data nota generik — dipakai nota jastip DAN nota order jasa umum.
class NotaData {
  final String judul; // "NOTA PESANAN JASTIP" / "NOTA PESANAN"
  final String orderKode; // id / uuid
  final DateTime? tanggal;
  final List<NotaItemRow> items;
  final List<NotaTotalRow> totals;
  final String pelanggan;
  final String alamat;
  final String tokoMitra;

  /// Jadwal pelaksanaan/acara (sudah terformat, mis. "23 Jul 2026, 08:00").
  /// Hindari karakter non-ASCII ('·'/'•') — tidak ada glyph-nya di font PDF.
  /// Kosong = baris tidak dirender (order tanpa jadwal — mayoritas).
  final String jadwal;

  const NotaData({
    required this.judul,
    required this.orderKode,
    this.tanggal,
    required this.items,
    required this.totals,
    required this.pelanggan,
    required this.alamat,
    required this.tokoMitra,
    this.jadwal = '',
  });
}

/// Bangun dokumen PDF nota generik. [logo] opsional (null = tanpa logo).
/// Fungsi pure — tidak ada I/O, aman dipanggil dari mana saja.
pw.Document buildNotaDocument({
  required NotaData data,
  pw.MemoryImage? logo,
}) {
  final tanggal = data.tanggal != null
      ? DateFormat('d MMM yyyy, HH:mm', 'id_ID').format(data.tanggal!)
      : '-';

  final doc = pw.Document();

  doc.addPage(
    pw.Page(
      pageFormat: notaFormat,
      build: (context) {
        return pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            _header(logo, tanggal, data),
            pw.SizedBox(height: 6),
            pw.Divider(color: gold, thickness: 1),
            pw.SizedBox(height: 6),
            _itemTable(data.items),
            pw.SizedBox(height: 4),
            pw.Divider(color: slate200, thickness: 0.75),
            pw.SizedBox(height: 4),
            for (final t in data.totals) ...[
              if (t.bold) ...[
                pw.Divider(color: slate200, thickness: 0.75),
                pw.SizedBox(height: 4),
              ],
              _totalRow(t.label, Formatters.rupiah(t.nominal), bold: t.bold),
              pw.SizedBox(height: t.bold ? 4 : 2),
            ],
            pw.SizedBox(height: 6),
            pw.Divider(color: slate200, thickness: 0.75),
            pw.SizedBox(height: 6),
            _footerRow('Pelanggan', data.pelanggan.isEmpty ? '-' : data.pelanggan),
            _footerRow('Alamat', data.alamat.trim().isEmpty ? '-' : data.alamat),
            if (data.jadwal.isNotEmpty) _footerRow('Jadwal acara', data.jadwal),
            _footerRow('Toko/mitra', data.tokoMitra.isEmpty ? '-' : data.tokoMitra),
            pw.SizedBox(height: 8),
            pw.Divider(color: slate200, thickness: 0.75),
            pw.SizedBox(height: 5),
            _footerPromo(),
          ],
        );
      },
    ),
  );

  return doc;
}

/// Adapter nota jastip — sama seperti versi lama, sekarang cuma memetakan
/// `JastipOrder` ke [NotaData] generik.
pw.Document buildJastipNotaDocument({
  required JastipOrder order,
  required String tokoNama,
  pw.MemoryImage? logo,
}) {
  final grouped = order.groupedItems;
  final totalProduk = order.totalProduk.abs();
  final ongkir = (order.hargaSepakat ?? order.hargaAjuan).abs();
  final ongkirLabel = order.hargaSepakat != null ? 'Ongkir' : 'Est. Ongkir';

  final data = NotaData(
    judul: 'NOTA PESANAN JASTIP',
    orderKode: order.id > 0 ? '${order.id}' : order.uuid,
    tanggal: order.createdAt,
    items: [
      for (final item in grouped)
        NotaItemRow(
          nama: item.nama.isEmpty ? 'Produk' : item.nama,
          qtyLabel: 'x${item.qty}',
          subtotal: item.subtotal.abs(),
          subs: [
            for (final v in item.varians)
              NotaSubRow(
                v.namaGroup,
                '${v.label}'
                '${v.tambahHarga > 0 ? ' (+${Formatters.rupiah(v.tambahHarga)})' : ''}',
              ),
          ],
        ),
    ],
    totals: [
      NotaTotalRow('Total Produk', totalProduk),
      NotaTotalRow(ongkirLabel, ongkir),
      NotaTotalRow('Grand Total', totalProduk + ongkir, bold: true),
    ],
    pelanggan: order.pelanggan.nama,
    alamat: order.alamatAntar ?? '',
    tokoMitra: tokoNama,
  );

  return buildNotaDocument(data: data, logo: logo);
}

// ── Header: logo + kop alamat + judul + info order 1 baris ──────────────

pw.Widget _header(pw.MemoryImage? logo, String tanggal, NotaData data) {
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.center,
    children: [
      if (logo != null) ...[
        pw.Image(logo, width: 14 * PdfPageFormat.mm),
        pw.SizedBox(height: 4),
      ],
      // Kop alamat — HARUS 1 baris, tidak boleh word-wrap. FittedBox
      // scaleDown otomatis mengecilkan font sampai muat, jadi aman
      // walau alamat toko berubah jadi lebih panjang/pendek nanti.
      pw.FittedBox(
        fit: pw.BoxFit.scaleDown,
        child: pw.Text(
          alamatToko,
          maxLines: 1,
          style: const pw.TextStyle(fontSize: 6, color: slate600),
        ),
      ),
      pw.SizedBox(height: 5),
      pw.Text(
        data.judul,
        style: pw.TextStyle(
          fontSize: 8.5,
          fontWeight: pw.FontWeight.bold,
          color: navy,
        ),
      ),
      pw.SizedBox(height: 2),
      // Cop nota — ID order + tanggal SATU baris hemat ruang, ala cop surat.
      // Pemisah pakai '|' ASCII — glyph '•'/'·' TIDAK ada di font bawaan
      // PDF (Helvetica base-14), render jadi kotak rusak di nota.
      pw.FittedBox(
        fit: pw.BoxFit.scaleDown,
        child: pw.Text(
          'ID Order: ${data.orderKode} | $tanggal',
          maxLines: 1,
          style: const pw.TextStyle(fontSize: 6.5, color: slate600),
        ),
      ),
    ],
  );
}

// ── Tabel rincian item ──────────────────────────────────────────────────

pw.Widget _itemTable(List<NotaItemRow> items) {
  return pw.Table(
    columnWidths: const {
      0: pw.FlexColumnWidth(5),
      1: pw.FlexColumnWidth(1.6),
      2: pw.FlexColumnWidth(2.6),
    },
    border: const pw.TableBorder(
      horizontalInside: pw.BorderSide(color: slate200, width: 0.5),
    ),
    defaultVerticalAlignment: pw.TableCellVerticalAlignment.top,
    children: [
      pw.TableRow(
        children: [
          _cell('Item', bold: true, header: true),
          _cell('Qty', bold: true, header: true, align: pw.TextAlign.center),
          _cell('Subtotal', bold: true, header: true, align: pw.TextAlign.right),
        ],
      ),
      for (final item in items)
        pw.TableRow(
          children: [
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 3),
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.start,
                children: [
                  pw.Text(
                    item.nama,
                    style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold),
                  ),
                  if (item.subs.isNotEmpty)
                    pw.Padding(
                      padding: const pw.EdgeInsets.only(top: 1),
                      child: _subTable(item.subs),
                    ),
                ],
              ),
            ),
            _cell(item.qtyLabel, align: pw.TextAlign.center),
            _cell(Formatters.rupiah(item.subtotal), align: pw.TextAlign.right),
          ],
        ),
    ],
  );
}

/// Sub-detail item dengan kolom label fixed-width supaya titik dua ":"
/// sejajar lurus ke bawah (rapi seperti pakai TAB di Word).
pw.Widget _subTable(List<NotaSubRow> subs) {
  return pw.Table(
    columnWidths: const {
      0: pw.FixedColumnWidth(13 * PdfPageFormat.mm),
      1: pw.FixedColumnWidth(2.2 * PdfPageFormat.mm),
      2: pw.FlexColumnWidth(),
    },
    defaultVerticalAlignment: pw.TableCellVerticalAlignment.top,
    children: [
      for (final s in subs)
        pw.TableRow(
          children: [
            pw.Text(
              s.label,
              style: const pw.TextStyle(fontSize: 6.5, color: slate600),
            ),
            pw.Text(
              ':',
              style: const pw.TextStyle(fontSize: 6.5, color: slate600),
            ),
            pw.Text(
              s.value,
              style: const pw.TextStyle(fontSize: 6.5, color: slate600),
            ),
          ],
        ),
    ],
  );
}

pw.Widget _cell(
  String text, {
  bool bold = false,
  bool header = false,
  pw.TextAlign align = pw.TextAlign.left,
}) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Text(
      text,
      textAlign: align,
      style: pw.TextStyle(
        fontSize: header ? 7 : 7.5,
        fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
        color: header ? navy : PdfColors.black,
      ),
    ),
  );
}

// ── Baris total & footer ───────────────────────────────────────────────

pw.Widget _totalRow(String label, String value, {bool bold = false}) {
  return pw.Row(
    mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
    children: [
      pw.Text(label,
          style: pw.TextStyle(
            fontSize: bold ? 8.5 : 7.5,
            color: slate600,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
          )),
      pw.Text(value,
          style: pw.TextStyle(
            fontSize: bold ? 9 : 7.5,
            fontWeight: pw.FontWeight.bold,
            color: bold ? navy : PdfColors.black,
          )),
    ],
  );
}

pw.Widget _footerRow(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.only(bottom: 4),
    child: pw.Column(
      crossAxisAlignment: pw.CrossAxisAlignment.start,
      children: [
        pw.Text(label,
            style: pw.TextStyle(
              fontSize: 6.5,
              color: slate600,
              fontWeight: pw.FontWeight.bold,
            )),
        pw.Text(value, style: const pw.TextStyle(fontSize: 7.5)),
      ],
    ),
  );
}

/// Footer promosi ekosistem Zasha — font kecil (6pt) + tiap nilai dikunci
/// 1 baris (FittedBox scaleDown) supaya TIDAK pernah wrap/bertumpuk di
/// kertas 58mm. cs.zasha.online sengaja DIHAPUS (permintaan Muzadidil,
/// 23 Juli 2026) — 3 link saja.
pw.Widget _footerPromo() {
  const links = [
    NotaSubRow('Web Pelanggan', 'zasha.online'),
    NotaSubRow('Web Mitra', 'mitra.zasha.online'),
    NotaSubRow('Blog Info', 'blog.zasha.online'),
  ];
  return pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.stretch,
    children: [
      pw.Table(
        columnWidths: const {
          0: pw.FixedColumnWidth(15 * PdfPageFormat.mm),
          1: pw.FixedColumnWidth(2 * PdfPageFormat.mm),
          2: pw.FlexColumnWidth(),
        },
        defaultVerticalAlignment: pw.TableCellVerticalAlignment.middle,
        children: [
          for (final l in links)
            pw.TableRow(
              children: [
                pw.Padding(
                  padding: const pw.EdgeInsets.only(bottom: 2),
                  child: pw.Text(l.label,
                      maxLines: 1,
                      style:
                          const pw.TextStyle(fontSize: 6, color: slate600)),
                ),
                pw.Text(':',
                    style: const pw.TextStyle(fontSize: 6, color: slate600)),
                pw.Align(
                  alignment: pw.Alignment.centerLeft,
                  child: pw.FittedBox(
                    fit: pw.BoxFit.scaleDown,
                    child: pw.Text(l.value,
                        maxLines: 1,
                        style: pw.TextStyle(
                          fontSize: 6,
                          color: navy,
                          fontWeight: pw.FontWeight.bold,
                        )),
                  ),
                ),
              ],
            ),
        ],
      ),
      pw.SizedBox(height: 4),
      pw.Center(
        child: pw.FittedBox(
          fit: pw.BoxFit.scaleDown,
          child: pw.Text(
            'Terima kasih sudah pesan lewat Zasha.online',
            maxLines: 1,
            style: const pw.TextStyle(fontSize: 6.5, color: slate600),
          ),
        ),
      ),
    ],
  );
}
