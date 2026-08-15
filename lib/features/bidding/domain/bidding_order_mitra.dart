/// Order dari sisi MITRA. Dua audience backend:
///  - `mitra_board`  → order yang lagi mencari/nego (HP & koordinat
///                     pelanggan disensor; cuma nama + alamat area).
///  - `mitra_active` → order yang mitra ini menang/jalankan (full HP,
///                     alamat detail, koordinat lat/lng).
///
/// Field yang TIDAK selalu ada di kedua audience (lat/lng/hp/pin/
/// hargaSepakat/matchedAt/pinConfirmedAt) di-set nullable. UI/repo
/// jangan crash kalau field absent.
class BiddingOrderMitra {
  // ── Status canonical (sumber: backend Order model) ──────────────────────
  static const String statusMencari = 'mencari';
  static const String statusNego = 'nego';
  static const String statusSepakat = 'sepakat';
  static const String statusBerjalan = 'berjalan';
  static const String statusSelesai = 'selesai';
  static const String statusBatal = 'batal';
  static const String statusExpired = 'expired';

  final String uuid;

  /// Integer PK order. Dipakai chat channel `private-chat.order.{id}`.
  /// Nullable: backend BiddingPresenter kirim `id`, tapi guard jaga-jaga
  /// kalau audience tertentu tidak sertakan.
  final int? id;

  final String status;
  final OrderKategoriRef kategori;

  // Konten order
  final String? title;
  final String? deskripsi;
  final dynamic rincian;
  final int hargaAjuan;
  final int? hargaSepakat;
  final double komisi;
  final String? metodeBayar;

  // Waktu
  final DateTime? timeoutAt;
  final DateTime? matchedAt;
  final DateTime? pinConfirmedAt;
  final DateTime? createdAt;

  /// Jadwal pelaksanaan/acara (kategori butuh_jadwal — travel/charter).
  /// Mitra perlu tahu kapan acaranya sebelum menawar. Backend:
  /// `BiddingPresenter`, field `jadwal_mulai` (ISO8601, nullable).
  final DateTime? jadwalMulai;

  // Jarak (dihitung server-side haversine, nullable kalau mitra belum set lokasi)
  final double? jarakKm;

  // Lokasi
  final String? alamatArea; // mitra_board: kelurahan/area saja
  final String? alamat; // mitra_active: alamat lengkap
  final double? lokasiLat; // mitra_active only
  final double? lokasiLng; // mitra_active only

  // Jastip toko (untuk tracking 3-waypoint)
  final JastipTokoRef? jastipToko;

  // Titik penjemputan/belanja — kategori jastip/kurir (form bidding dengan
  // butuh_alamat_pickup). Tampil ke semua audience (lokasi toko publik,
  // bukan rumah pelanggan). Null untuk kategori biasa.
  final String? alamatPickup;
  final double? pickupLat;
  final double? pickupLng;

  // >1 titik jemput + rincian item per titik (opsional, kategori Jastip
  // tipeLokasi=='jastip' form biasa — bukan katalog toko). Null/kosong =
  // order 1 titik tanpa rincian (perilaku lama, cukup baca alamatPickup*
  // di atas). Backend: BiddingPresenter::order(), field `pickups`. Lihat
  // docs/rencana/refactor-3-titik-jastip-ojek.md.
  final List<OrderPickupRef> pickups;

  /// PIN handover (Jastip multi-lokasi, gerbang serah terima KEDUA) — 4
  /// digit, TAMPILAN SAJA, tidak divalidasi backend. Null sampai mitra
  /// check-in titik pickup terakhir (backend generate via
  /// BiddingService::generateHandoverPin()). Beda dari PIN pertama (gerbang
  /// sepakat→berjalan, tervalidasi) yang TIDAK ada di model ini sama sekali
  /// (sensitif — cuma diekspos backend lewat orderWithPin() saat status
  /// sepakat, sudah ditangani alur PIN pertama existing).
  final String? pinHandover;

  /// PIN verbal PERTAMA (gerbang sepakat→berjalan, kategori Jastip/Ojek/
  /// Kurir) — 4 digit, TAMPILAN SAJA, tidak divalidasi backend
  /// (BiddingService::confirmPinVerbal). Beda dari [pinHandover] (gerbang
  /// KEDUA, berjalan→selesai). Backend cuma isi field ini untuk audience
  /// mitra_active + status sepakat + kategori verbal-PIN (lihat
  /// BiddingPresenter §PRIVACY RULES poin 1 pengecualian) — null di semua
  /// kasus lain, termasuk kategori Umum (PIN 6-digit TIDAK PERNAH sampai
  /// ke mitra).
  final String? pinVerbal;

  // Pelanggan
  final OrderPelangganRef pelanggan;

  const BiddingOrderMitra({
    required this.uuid,
    this.id,
    required this.status,
    required this.kategori,
    required this.hargaAjuan,
    required this.komisi,
    required this.pelanggan,
    this.title,
    this.deskripsi,
    this.rincian,
    this.hargaSepakat,
    this.metodeBayar,
    this.timeoutAt,
    this.matchedAt,
    this.pinConfirmedAt,
    this.createdAt,
    this.jadwalMulai,
    this.jarakKm,
    this.alamatArea,
    this.alamat,
    this.lokasiLat,
    this.lokasiLng,
    this.jastipToko,
    this.alamatPickup,
    this.pickupLat,
    this.pickupLng,
    this.pickups = const [],
    this.pinHandover,
    this.pinVerbal,
  });

  /// Order masih menerima offer baru dari mitra (board state).
  bool get isBiddable => status == statusMencari || status == statusNego;

  bool get isSepakat => status == statusSepakat;
  bool get isBerjalan => status == statusBerjalan;
  bool get isSelesai => status == statusSelesai;
  bool get isBatal => status == statusBatal;
  bool get isExpired => status == statusExpired;

  /// Sudah selesai/batal/expired — polling stop.
  bool get isFinal =>
      status == statusSelesai ||
      status == statusBatal ||
      status == statusExpired;

  /// Buat salinan dengan field tertentu di-override. Dipakai oleh provider
  /// untuk update data in-place (misal: harga naik via realtime) tanpa
  /// refetch ke server.
  BiddingOrderMitra copyWith({int? hargaAjuan, String? status}) {
    return BiddingOrderMitra(
      uuid: uuid,
      id: id,
      status: status ?? this.status,
      kategori: kategori,
      hargaAjuan: hargaAjuan ?? this.hargaAjuan,
      komisi: komisi,
      pelanggan: pelanggan,
      title: title,
      deskripsi: deskripsi,
      rincian: rincian,
      hargaSepakat: hargaSepakat,
      metodeBayar: metodeBayar,
      timeoutAt: timeoutAt,
      matchedAt: matchedAt,
      pinConfirmedAt: pinConfirmedAt,
      createdAt: createdAt,
      jadwalMulai: jadwalMulai,
      jarakKm: jarakKm,
      alamatArea: alamatArea,
      alamat: alamat,
      lokasiLat: lokasiLat,
      lokasiLng: lokasiLng,
      jastipToko: jastipToko,
      alamatPickup: alamatPickup,
      pickupLat: pickupLat,
      pickupLng: pickupLng,
      pickups: pickups,
      pinHandover: pinHandover,
      pinVerbal: pinVerbal,
    );
  }

  factory BiddingOrderMitra.fromJson(Map<String, dynamic> json) {
    return BiddingOrderMitra(
      uuid: json['uuid'] as String,
      id: _toIntOrNull(json['id']),
      status: (json['status'] ?? statusMencari) as String,
      kategori: OrderKategoriRef.fromJson(
        json['kategori'] as Map<String, dynamic>,
      ),
      title: json['title'] as String?,
      deskripsi: json['deskripsi'] as String?,
      rincian: json['rincian'],
      hargaAjuan: _toInt(json['harga_ajuan']),
      hargaSepakat: _toIntOrNull(json['harga_sepakat']),
      komisi: _toDouble(json['komisi']),
      metodeBayar: json['metode_bayar'] as String?,
      timeoutAt: _parseDate(json['timeout_at']),
      matchedAt: _parseDate(json['matched_at']),
      pinConfirmedAt: _parseDate(json['pin_confirmed_at']),
      createdAt: _parseDate(json['created_at']),
      jadwalMulai: _parseDate(json['jadwal_mulai']),
      jarakKm: _toDoubleOrNull(json['jarak_km']),
      alamatArea: json['alamat_area'] as String?,
      alamat: json['alamat'] as String?,
      lokasiLat: _toDoubleOrNull(json['lokasi_lat']),
      lokasiLng: _toDoubleOrNull(json['lokasi_lng']),
      jastipToko: json['jastip_toko'] != null
          ? JastipTokoRef.fromJson(
              (json['jastip_toko'] as Map).cast<String, dynamic>(),
            )
          : null,
      alamatPickup: json['alamat_pickup'] as String?,
      pickupLat: _toDoubleOrNull(json['alamat_pickup_lat']),
      pickupLng: _toDoubleOrNull(json['alamat_pickup_lng']),
      pickups: (json['pickups'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => OrderPickupRef.fromJson(e.cast<String, dynamic>()))
          .toList(growable: false),
      pinHandover: json['pin_handover'] as String?,
      pinVerbal: json['pin_verbal'] as String?,
      pelanggan: OrderPelangganRef.fromJson(
        (json['pelanggan'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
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

  static double _toDouble(dynamic v) {
    if (v == null) return 0;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString()) ?? 0;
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

/// Ref ringan untuk kategori (di-load via with() di backend).
class OrderKategoriRef {
  final int id;
  final String nama;
  final String? icon;
  final int hargaMinimum;
  // 'jastip' | 'ojek' | 'kurir' | null (kategori Umum). Dipakai untuk
  // tentukan gerbang PIN pertama: jastip/ojek/kurir → 4-digit verbal/swipe
  // (case 14 + case 21 perluasan kurir), selain itu (Umum) → 6-digit
  // input tervalidasi. Lihat prompts/case-14-pin-pertama-4digit-jastip-ojek.md
  // dan solution_and_problem/case-21-jawaban-*.md.
  final String? tipeLokasi;

  const OrderKategoriRef({
    required this.id,
    required this.nama,
    this.icon,
    required this.hargaMinimum,
    this.tipeLokasi,
  });

  /// Gerbang PIN pertama pakai sheet verbal (tampilan-saja, tanpa input) —
  /// jastip/ojek/kurir. Kategori Umum (tipeLokasi null) tetap 6-digit
  /// tervalidasi.
  bool get pinVerbalOnly =>
      tipeLokasi == 'jastip' || tipeLokasi == 'ojek' || tipeLokasi == 'kurir';

  factory OrderKategoriRef.fromJson(Map<String, dynamic> json) {
    return OrderKategoriRef(
      id: (json['id'] as num?)?.toInt() ?? 0,
      nama: (json['nama'] ?? '') as String,
      icon: json['icon'] as String?,
      hargaMinimum: (json['harga_minimum'] as num?)?.toInt() ?? 0,
      tipeLokasi: json['tipe_lokasi'] as String?,
    );
  }
}

/// Ref ringan untuk pelanggan. HP nullable karena audience mitra_board
/// menyensor HP.
class OrderPelangganRef {
  final int? id;
  final String nama;
  final String? hp;
  final double? avgRating;
  final int? totalOrder;

  const OrderPelangganRef({
    this.id,
    required this.nama,
    this.hp,
    this.avgRating,
    this.totalOrder,
  });

  factory OrderPelangganRef.fromJson(Map<String, dynamic> json) {
    return OrderPelangganRef(
      id: (json['id'] as num?)?.toInt(),
      nama: (json['nama'] ?? '') as String,
      hp: json['hp'] as String?,
      avgRating: (json['avg_rating'] as num?)?.toDouble(),
      totalOrder: (json['total_order'] as num?)?.toInt(),
    );
  }
}

/// Satu titik pickup ("Tempat Beli") — kategori Jastip form biasa
/// (tipeLokasi=='jastip'), bisa >1 per order. Backend: BiddingPresenter,
/// field `pickups[]` (child table `order_jastip_pickups`).
class OrderPickupRef {
  final int id;
  final String alamat;
  final double lat;
  final double lng;
  final int urutan;
  final List<OrderPickupItemRef> items;
  final int totalItems;

  /// Check-in mitra ("Saya sudah di [lokasi]") — self-report, null = belum
  /// dikunjungi. Backend: MitraOrderApiController::checkInPickup.
  final DateTime? visitedAt;

  const OrderPickupRef({
    required this.id,
    required this.alamat,
    required this.lat,
    required this.lng,
    required this.urutan,
    this.items = const [],
    this.totalItems = 0,
    this.visitedAt,
  });

  bool get isVisited => visitedAt != null;

  factory OrderPickupRef.fromJson(Map<String, dynamic> json) {
    return OrderPickupRef(
      id: (json['id'] as num?)?.toInt() ?? 0,
      alamat: (json['alamat'] ?? '') as String,
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lng: (json['lng'] as num?)?.toDouble() ?? 0.0,
      urutan: (json['urutan'] as num?)?.toInt() ?? 0,
      items: (json['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => OrderPickupItemRef.fromJson(e.cast<String, dynamic>()))
          .toList(growable: false),
      totalItems: (json['total_items'] as num?)?.toInt() ?? 0,
      visitedAt: json['visited_at'] != null
          ? DateTime.tryParse(json['visited_at'].toString())
          : null,
    );
  }
}

/// Satu baris rincian item (nama/qty/harga satuan) milik satu
/// [OrderPickupRef]. `hargaSatuan` bisa DIKOREKSI mitra (PATCH
/// /bidding/orders/{uuid}/pickup-items/{itemId}/harga) — overwrite
/// langsung, tanpa histori harga asli pelanggan.
class OrderPickupItemRef {
  static const String statusPending = 'pending';
  static const String statusDikunci = 'dikunci';
  static const String statusSepakat = 'sepakat';

  final int id;
  final String namaItem;
  final int qty;
  final int hargaSatuan;
  final int subtotal;
  final int urutan;

  /// Status EFEKTIF koreksi harga (§5.4 master spec) — sudah lazy-expired
  /// di backend (statusEfektif()), Flutter tidak perlu hitung timeout
  /// sendiri. Nilai umum: 'sepakat' (default/tidak ada koreksi pending),
  /// 'pending' (menunggu 60 detik / kunci manual pelanggan), 'dikunci'
  /// (pelanggan sudah kunci manual).
  final String? status;

  /// Batas waktu auto-accept koreksi harga (§5.4) — null kalau tidak ada
  /// koreksi pending. Info-only di sisi mitra (TIDAK blocking apa pun).
  final DateTime? koreksiExpiredAt;

  const OrderPickupItemRef({
    required this.id,
    required this.namaItem,
    required this.qty,
    required this.hargaSatuan,
    required this.subtotal,
    required this.urutan,
    this.status,
    this.koreksiExpiredAt,
  });

  bool get isPending => status == statusPending;

  factory OrderPickupItemRef.fromJson(Map<String, dynamic> json) {
    return OrderPickupItemRef(
      id: (json['id'] as num?)?.toInt() ?? 0,
      namaItem: (json['nama_item'] ?? '') as String,
      qty: (json['qty'] as num?)?.toInt() ?? 1,
      hargaSatuan: (json['harga_satuan'] as num?)?.toInt() ?? 0,
      subtotal: (json['subtotal'] as num?)?.toInt() ?? 0,
      urutan: (json['urutan'] as num?)?.toInt() ?? 0,
      status: json['status'] as String?,
      koreksiExpiredAt: json['koreksi_expired_at'] != null
          ? DateTime.tryParse(json['koreksi_expired_at'].toString())
          : null,
    );
  }
}

/// Ref untuk jastip toko. Nullable karena tidak semua order adalah jastip.
class JastipTokoRef {
  final int id;
  final String nama;
  final double lat;
  final double lng;

  const JastipTokoRef({
    required this.id,
    required this.nama,
    required this.lat,
    required this.lng,
  });

  factory JastipTokoRef.fromJson(Map<String, dynamic> json) {
    return JastipTokoRef(
      id: (json['id'] as num?)?.toInt() ?? 0,
      nama: (json['nama'] ?? '') as String,
      lat: (json['lat'] as num?)?.toDouble() ?? 0.0,
      lng: (json['lng'] as num?)?.toDouble() ?? 0.0,
    );
  }
}
