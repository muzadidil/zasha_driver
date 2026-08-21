/// Domain model untuk GET /api/v1/zasha/jastip/orders (guard sanctum_zasha).
///
/// Order PRODUK jastip yang masuk ke toko milik mitra. READ-ONLY untuk
/// Tahap 1 — cuma nampilin daftar + buka detail. Alur bidding ongkir
/// (mitra ajukan ongkir, dst.) = Tahap 2, JANGAN dibikin di sini.
///
/// Parsing defensif (null-safe) — backend boleh saja belum mengirim sebagian
/// field (mis. `harga_sepakat` sebelum deal, `lat`/`lng` kalau alamat manual).
/// UI/repo jangan crash kalau field absent. Pola sama dengan
/// `BiddingOrderMitra` & `ReferralData`.
class JastipOrder {
  // Int PK order — dipakai route chat mitra /chat/{id}. 0 kalau backend
  // belum kirim (build lama) — caller (tombol Chat) disable kalau <= 0.
  final int id;
  final String uuid;
  final String status;

  final JastipPelanggan pelanggan;

  // Lokasi antar (tujuan pelanggan)
  final String? alamatAntar;
  final double? lat;
  final double? lng;

  // Lokasi toko (asal belanja) — untuk tracking map 3-waypoint mitra
  // (mirip pola bidding: [BiddingOrderMitra.jastipToko]).
  final double? tokoLat;
  final double? tokoLng;

  // Isi pesanan
  final List<JastipOrderItem> items;

  /// Case-28 — semua titik jemput (warung) yang harus disinggahi kurir.
  /// Kosong = backend lama / order non-katalog; peta jatuh balik ke
  /// [tokoLat]/[tokoLng] (anchor tunggal) seperti perilaku sebelumnya.
  final List<JastipTitikJemput> titikJemput;
  final int totalProduk;

  // Harga
  final int hargaAjuan;
  final int? hargaSepakat;
  final String? metodeBayar;
  final String? catatan;

  // Waktu
  final DateTime? timeoutAt;
  final DateTime? createdAt;

  // ── Kurir talangan ──────────────────────────────────────────────────────
  // Order toko boleh diantar mitra LAIN saat pemilik toko sedang mengantar
  // order lain. Kurir menalangi harga barang ke toko saat jemput.
  //
  /// Peran mitra login terhadap order ini: `pemilik_toko` atau `kurir`.
  /// Satu order bisa muncul di daftar dua mitra sekaligus dengan peran beda —
  /// menentukan tombol aksi mana yang dirender. Null = backend lama.
  final String? peran;

  // Sudah dilempar ke kurir, belum ada yang mengambil.
  final bool menungguKurir;
  // Pengantarnya mitra lain (bukan pemilik toko).
  final bool diantarKurirLain;
  final JastipKurir? kurir;
  // Nominal yang ditalangi kurir ke toko. Null kalau bukan order kurir.
  final double? talanganKurir;
  // Kapan pemilik toko menyerahkan barang + menerima talangan.
  final DateTime? barangDiserahkanAt;

  /// Berapa pesanan yang sedang dibawa PENGANTAR order ini sekaligus
  /// (multi-order satu toko — kurir menunggu di toko lalu menerima pesanan
  /// tambahan dari toko yang sama, diantar satu per satu ala kurir JNT).
  ///
  /// Dipakai untuk peringatan LUNAK "kamu sedang membawa N pesanan" — sengaja
  /// informasi saja, bukan blokir: kurir yang paling tahu kapasitas motornya.
  /// 1 = normal. Backend lama (field absent) → 1, perilaku lama.
  final int pesananDibawa;

  const JastipOrder({
    this.id = 0,
    required this.uuid,
    required this.status,
    required this.pelanggan,
    required this.items,
    this.titikJemput = const [],
    required this.totalProduk,
    required this.hargaAjuan,
    this.hargaSepakat,
    this.alamatAntar,
    this.lat,
    this.lng,
    this.tokoLat,
    this.tokoLng,
    this.metodeBayar,
    this.catatan,
    this.timeoutAt,
    this.createdAt,
    this.peran,
    this.menungguKurir = false,
    this.diantarKurirLain = false,
    this.kurir,
    this.talanganKurir,
    this.barangDiserahkanAt,
    this.pesananDibawa = 1,
  });

  /// Mitra login adalah KURIR order ini (bukan pemilik tokonya).
  /// Backend lama (peran null) selalu berarti pemilik toko — dulu daftar
  /// pesanan toko memang cuma berisi order milik toko sendiri.
  bool get sayaKurir => peran == 'kurir';

  /// Total kuantitas seluruh item (untuk ringkasan "N item").
  int get totalQty => items.fold(0, (sum, it) => sum + it.qty);

  /// Pemilik toko masih harus menyerahkan barang + menerima talangan dari
  /// kurir sebelum kurir boleh jalan.
  bool get perluSerahkanBarang =>
      diantarKurirLain && barangDiserahkanAt == null && status == 'sepakat';

  factory JastipOrder.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((e) => JastipOrderItem.fromJson(e.cast<String, dynamic>()))
            .toList(growable: false)
        : const <JastipOrderItem>[];

    return JastipOrder(
      id: _toInt(json['id']),
      uuid: (json['uuid'] ?? '') as String,
      status: (json['status'] ?? '') as String,
      pelanggan: JastipPelanggan.fromJson(
        (json['pelanggan'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      alamatAntar: json['alamat_antar'] as String?,
      // Backend kirim key 'lokasi_lat'/'lokasi_lng' (lihat
      // MitraJastipOrderController::presentOrder) — BUKAN 'lat'/'lng'.
      // Bug lama: field ini selalu null karena baca key yang salah.
      lat: _toDoubleOrNull(json['lokasi_lat']),
      lng: _toDoubleOrNull(json['lokasi_lng']),
      tokoLat: _toDoubleOrNull(json['toko_lat']),
      tokoLng: _toDoubleOrNull(json['toko_lng']),
      // Case-28 — N titik jemput. Backend lama tidak mengirim field ini,
      // hasilnya list kosong dan peta otomatis jatuh balik ke tokoLat/Lng.
      titikJemput: json['titik_jemput'] is List
          ? (json['titik_jemput'] as List)
              .whereType<Map>()
              .map((e) => JastipTitikJemput.fromJson(e.cast<String, dynamic>()))
              .whereType<JastipTitikJemput>()
              .toList(growable: false)
          : const <JastipTitikJemput>[],
      items: items,
      totalProduk: _toInt(json['total_produk']),
      hargaAjuan: _toInt(json['harga_ajuan']),
      hargaSepakat: _toIntOrNull(json['harga_sepakat']),
      metodeBayar: json['metode_bayar'] as String?,
      catatan: json['catatan'] as String?,
      timeoutAt: _parseDate(json['timeout_at']),
      createdAt: _parseDate(json['created_at']),
      // Default false/null supaya build app lama tetap jalan terhadap backend
      // baru DAN app baru tetap jalan terhadap backend lama (field absent).
      peran: json['peran'] as String?,
      menungguKurir: json['menunggu_kurir'] == true,
      diantarKurirLain: json['diantar_kurir_lain'] == true,
      kurir: (json['kurir'] as Map?) != null
          ? JastipKurir.fromJson((json['kurir'] as Map).cast<String, dynamic>())
          : null,
      talanganKurir: _toDoubleOrNull(json['talangan_kurir']),
      barangDiserahkanAt: _parseDate(json['barang_diserahkan_at']),
      // Clamp minimal 1 supaya UI tidak pernah menampilkan "0 pesanan".
      pesananDibawa: (_toIntOrNull(json['pesanan_dibawa']) ?? 1).clamp(1, 999),
    );
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static int? _toIntOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toInt();
    return int.tryParse(v.toString());
  }

  static double? _toDoubleOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  static DateTime? _parseDate(dynamic v) {
    if (v == null) return null;
    return DateTime.tryParse(v.toString());
  }
}

/// Satu titik jemput (warung) dalam order jastip katalog — case-28.
///
/// Satu toko boleh punya banyak warung, jadi 1 order bisa perlu mampir ke
/// beberapa lokasi fisik. Diturunkan backend dari `warung_id` tiap item
/// (`JastipTitikJemputService`), BUKAN dari tabel pickup Jastip Custom.
///
/// `urutan` cuma untuk penomoran/tampilan — kurir BEBAS mampir dengan
/// urutan apa pun (keputusan pemilik produk 22 Agustus 2026).
class JastipTitikJemput {
  /// Penanda titik dari backend: 'w{warung_id}' atau 'toko'. Dipakai saat
  /// menandai kunjungan — ambil APA ADANYA dari payload, JANGAN dibangun
  /// ulang di klien (harus sama persis dengan JastipTitikJemputService).
  final String kunci;
  final int? warungId;
  final String? warungNama;
  final String? alamat;
  final double lat;
  final double lng;
  final int urutan;

  /// Null = kurir belum menandai mampir ke titik ini (case-28).
  final DateTime? visitedAt;

  const JastipTitikJemput({
    required this.kunci,
    required this.lat,
    required this.lng,
    required this.urutan,
    this.warungId,
    this.warungNama,
    this.alamat,
    this.visitedAt,
  });

  bool get sudahMampir => visitedAt != null;

  String get label => warungNama ?? (warungId != null ? 'Warung #$warungId' : 'Toko');

  static JastipTitikJemput? fromJson(Map<String, dynamic> json) {
    final lat = JastipOrder._toDoubleOrNull(json['lat']);
    final lng = JastipOrder._toDoubleOrNull(json['lng']);
    // Titik tanpa koordinat tidak berguna untuk peta — buang, jangan
    // dipaksa jadi 0,0 (akan menggambar marker di tengah laut).
    if (lat == null || lng == null) return null;

    return JastipTitikJemput(
      kunci: (json['kunci'] ?? '') as String,
      warungId: JastipOrder._toIntOrNull(json['warung_id']),
      warungNama: json['warung_nama'] as String?,
      alamat: json['alamat'] as String?,
      lat: lat,
      lng: lng,
      urutan: JastipOrder._toInt(json['urutan']),
      visitedAt: JastipOrder._parseDate(json['visited_at']),
    );
  }
}

/// Item produk di dalam satu order jastip.
class JastipOrderItem {
  // Case-19 — id row OrderJastipItem, WAJIB ada supaya kurir bisa ajukan
  // koreksi harga per item (PATCH .../items/{id}/harga). Nullable cuma
  // untuk jaga-jaga respons lama yang belum kirim field ini — di alur
  // baru selalu terisi.
  final int? id;
  final int? warungId;
  final String? warungNama;
  final int? produkId;
  final String nama;
  final String? fotoUrl;
  final int qty;
  final int harga;
  final int biayaAdmin;
  final int subtotal;
  final List<JastipOrderItemVarian> varians;
  // Kategori-driven — badge peringatan buat driver/kurir, murni info
  // operasional (TIDAK dipakai kalkulasi ongkir). Sub-tugas 3.16.
  final double? panjang;
  final double? lebar;
  final double? tinggi;
  final bool mudahPecah;
  final bool makhlukHidup;
  // Case-19 — koreksi harga saat belanja. hargaAjuan/statusAjuan null =
  // belum pernah diajukan. Status: 'pending' (nunggu pelanggan),
  // 'dikunci' (disetujui/lazy-expired), 'ditolak'.
  final int? hargaAjuan;
  final String? statusAjuan;
  final DateTime? koreksiExpiredAt;

  const JastipOrderItem({
    required this.nama,
    required this.qty,
    required this.harga,
    required this.biayaAdmin,
    required this.subtotal,
    this.id,
    this.warungId,
    this.warungNama,
    this.produkId,
    this.fotoUrl,
    this.varians = const [],
    this.panjang,
    this.lebar,
    this.tinggi,
    this.mudahPecah = false,
    this.makhlukHidup = false,
    this.hargaAjuan,
    this.statusAjuan,
    this.koreksiExpiredAt,
  });

  /// True kalau minimal salah satu dimensi terisi — dipakai gate tampilan
  /// "Ukuran: PxLxT cm" (sub-tugas 3.16).
  bool get punyaDimensi => panjang != null || lebar != null || tinggi != null;

  /// Status efektif — lazy-expiry SAMA seperti backend
  /// (OrderJastipItem::statusEfektif()): 'pending' yang koreksiExpiredAt
  /// sudah lewat dianggap 'dikunci' otomatis tanpa perlu tap apapun.
  String? get statusAjuanEfektif {
    if (statusAjuan == 'pending' &&
        koreksiExpiredAt != null &&
        DateTime.now().isAfter(koreksiExpiredAt!)) {
      return 'dikunci';
    }
    return statusAjuan;
  }

  bool get ajuanMasihPending => statusAjuanEfektif == 'pending';

  factory JastipOrderItem.fromJson(Map<String, dynamic> json) {
    final rawVarians = json['varians'];
    final varians = rawVarians is List
        ? rawVarians
            .whereType<Map>()
            .map((e) => JastipOrderItemVarian.fromJson(e.cast<String, dynamic>()))
            .toList(growable: false)
        : const <JastipOrderItemVarian>[];

    return JastipOrderItem(
      id: JastipOrder._toIntOrNull(json['id']),
      warungId: JastipOrder._toIntOrNull(json['warung_id']),
      warungNama: json['warung_nama'] as String?,
      produkId: JastipOrder._toIntOrNull(json['produk_id']),
      nama: (json['nama'] ?? '') as String,
      fotoUrl: json['foto_url'] as String?,
      qty: JastipOrder._toInt(json['qty']),
      harga: JastipOrder._toInt(json['harga']),
      biayaAdmin: JastipOrder._toInt(json['biaya_admin']),
      subtotal: JastipOrder._toInt(json['subtotal']),
      varians: varians,
      panjang: JastipOrder._toDoubleOrNull(json['panjang']),
      lebar: JastipOrder._toDoubleOrNull(json['lebar']),
      tinggi: JastipOrder._toDoubleOrNull(json['tinggi']),
      mudahPecah: json['mudah_pecah'] == true || json['mudah_pecah'] == 1,
      makhlukHidup: json['makhluk_hidup'] == true || json['makhluk_hidup'] == 1,
      hargaAjuan: JastipOrder._toIntOrNull(json['harga_ajuan']),
      statusAjuan: json['status_ajuan'] as String?,
      koreksiExpiredAt: JastipOrder._parseDate(json['koreksi_expired_at']),
    );
  }
}

/// Varian terpilih untuk satu item produk di dalam order jastip
/// (snapshot dari order_jastip_item_varians — lihat
/// MitraJastipOrderController::presentOrder).
class JastipOrderItemVarian {
  final String namaGroup;
  final String namaVarian;
  // Snapshot sub-opsi terpilih pelanggan (mis. "2 sendok"). Null = varian
  // tanpa sub-opsi (atau order lama sebelum fitur ini).
  final String? subopsi;
  final double tambahHarga;

  const JastipOrderItemVarian({
    required this.namaGroup,
    required this.namaVarian,
    this.subopsi,
    required this.tambahHarga,
  });

  factory JastipOrderItemVarian.fromJson(Map<String, dynamic> json) {
    return JastipOrderItemVarian(
      namaGroup: (json['nama_group'] ?? '') as String,
      namaVarian: (json['nama_varian'] ?? '') as String,
      subopsi: json['subopsi'] as String?,
      tambahHarga: JastipOrder._toDoubleOrNull(json['tambah_harga']) ?? 0,
    );
  }

  /// "Saos (2 sendok)" kalau ada sub-opsi.
  String get label => subopsi == null ? namaVarian : '$namaVarian ($subopsi)';
}

/// Item hasil penggabungan baris `JastipOrderItem` yang produk + kombinasi
/// variannya identik (qty & subtotal dijumlah) — dipakai tampilan nota &
/// PDF supaya rincian tidak pecah jadi baris duplikat kalau pelanggan pesan
/// item+varian sama lebih dari sekali.
class JastipGroupedItem {
  final String nama;
  final int qty;
  final List<JastipOrderItemVarian> varians;
  final int subtotal;

  const JastipGroupedItem({
    required this.nama,
    required this.qty,
    required this.varians,
    required this.subtotal,
  });
}

extension JastipOrderGrouping on JastipOrder {
  /// Gabungkan [items] yang nama + variannya sama persis. Urutan hasil
  /// mengikuti kemunculan pertama tiap kombinasi di [items].
  List<JastipGroupedItem> get groupedItems {
    final result = <JastipGroupedItem>[];
    for (final item in items) {
      final idx = result.indexWhere(
        (g) => g.nama == item.nama && _sameVarians(g.varians, item.varians),
      );
      if (idx >= 0) {
        final g = result[idx];
        result[idx] = JastipGroupedItem(
          nama: g.nama,
          qty: g.qty + item.qty,
          varians: g.varians,
          subtotal: g.subtotal + item.subtotal,
        );
      } else {
        result.add(JastipGroupedItem(
          nama: item.nama,
          qty: item.qty,
          varians: item.varians,
          subtotal: item.subtotal,
        ));
      }
    }
    return result;
  }
}

bool _sameVarians(
  List<JastipOrderItemVarian> a,
  List<JastipOrderItemVarian> b,
) {
  if (a.length != b.length) return false;
  String key(List<JastipOrderItemVarian> v) {
    final sorted = [...v]
      ..sort((x, y) =>
          '${x.namaGroup}:${x.namaVarian}'.compareTo('${y.namaGroup}:${y.namaVarian}'));
    return sorted
        .map((e) => '${e.namaGroup}:${e.namaVarian}:${e.subopsi ?? ''}:${e.tambahHarga}')
        .join('|');
  }

  return key(a) == key(b);
}

/// Ref ringan kurir pengganti (mitra lain yang mengantar order toko ini).
class JastipKurir {
  final String nama;
  final String? hp;

  const JastipKurir({required this.nama, this.hp});

  factory JastipKurir.fromJson(Map<String, dynamic> json) {
    return JastipKurir(
      nama: (json['nama'] ?? '') as String,
      hp: json['hp'] as String?,
    );
  }
}

/// Ref ringan pelanggan (nama + hp) untuk order jastip.
class JastipPelanggan {
  final String nama;
  final String? hp;

  const JastipPelanggan({required this.nama, this.hp});

  factory JastipPelanggan.fromJson(Map<String, dynamic> json) {
    return JastipPelanggan(
      nama: (json['nama'] ?? '') as String,
      hp: json['hp'] as String?,
    );
  }
}
