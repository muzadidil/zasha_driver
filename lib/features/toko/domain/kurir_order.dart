/// Domain model untuk GET /api/v1/zasha/jastip/kurir/board (guard sanctum_zasha).
///
/// Order produk toko mitra LAIN yang dilempar ke kurir karena pemiliknya
/// sedang mengantar order lain. Mitra login boleh mengambilnya sebagai kurir:
/// jemput barang ke toko, TALANGI harga barangnya, antar ke pelanggan, lalu
/// tarik uang barang + ongkir dari pelanggan.
///
/// Ongkir tidak dinegosiasi — sudah dikunci di tarif per km toko asal.
/// Komisi 5% dipotong dari ongkir saat konfirmasi PIN, seperti order biasa.
///
/// Parsing defensif (null-safe), pola sama [JastipOrder].
class KurirOrder {
  final String uuid;

  /// Order milik toko mitra login sendiri yang terlanjur dilempar dan belum
  /// diambil siapa pun. Ditampilkan sebagai "Antar sendiri" — tidak ada
  /// talangan karena barangnya sendiri.
  final bool milikSendiri;

  final KurirTokoRef toko;

  /// Area tujuan saja — alamat lengkap & kontak pelanggan baru terbuka
  /// setelah order diambil (pola sensor board).
  final String? areaAntar;
  final double? lat;
  final double? lng;

  final int ongkir;
  final double talangan;

  /// Jarak kurir → toko (km). Null kalau koordinat tidak lengkap.
  final double? jarakKeToko;
  final int jumlahItem;
  final DateTime? dibukaAt;

  const KurirOrder({
    required this.uuid,
    required this.toko,
    required this.ongkir,
    required this.talangan,
    required this.jumlahItem,
    this.milikSendiri = false,
    this.areaAntar,
    this.lat,
    this.lng,
    this.jarakKeToko,
    this.dibukaAt,
  });

  factory KurirOrder.fromJson(Map<String, dynamic> json) {
    return KurirOrder(
      uuid: (json['uuid'] ?? '') as String,
      milikSendiri: json['milik_sendiri'] == true,
      toko: KurirTokoRef.fromJson(
        (json['toko'] as Map?)?.cast<String, dynamic>() ?? const {},
      ),
      areaAntar: json['area_antar'] as String?,
      lat: _toDoubleOrNull(json['lokasi_lat']),
      lng: _toDoubleOrNull(json['lokasi_lng']),
      ongkir: _toInt(json['ongkir']),
      talangan: _toDoubleOrNull(json['talangan']) ?? 0,
      jarakKeToko: _toDoubleOrNull(json['jarak_ke_toko']),
      jumlahItem: _toInt(json['jumlah_item']),
      dibukaAt: json['dibuka_at'] == null
          ? null
          : DateTime.tryParse(json['dibuka_at'].toString()),
    );
  }

  static int _toInt(dynamic v) {
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  static double? _toDoubleOrNull(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }
}

/// Toko asal barang — titik jemput kurir.
class KurirTokoRef {
  final String namaToko;
  final String? alamat;
  final double? lat;
  final double? lng;

  const KurirTokoRef({
    required this.namaToko,
    this.alamat,
    this.lat,
    this.lng,
  });

  factory KurirTokoRef.fromJson(Map<String, dynamic> json) {
    return KurirTokoRef(
      namaToko: (json['nama_toko'] ?? '') as String,
      alamat: json['alamat'] as String?,
      lat: KurirOrder._toDoubleOrNull(json['lat']),
      lng: KurirOrder._toDoubleOrNull(json['lng']),
    );
  }
}
