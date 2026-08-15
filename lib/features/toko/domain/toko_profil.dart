/// Profil toko jastip milik mitra login — bentuk match `presentToko()` di
/// `TokoApiController` backend (GET/PUT/POST /v1/zasha/toko*):
/// { id, nama_toko, is_aktif, foto_url, foto_cover_url, tarif_per_km,
///   jam_buka, jam_tutup, sedang_buka }.
///
/// `tarifPerKm` = tarif ongkir per km (Rp), dibaca LANGSUNG (tanpa cache)
/// oleh kalkulasi ongkir order jastip — null = ongkir diurus di luar app /
/// flat rate (fallback Rp 10.000 di backend).
///
/// `jamBuka`/`jamTutup` format `H:i` (mis. "08:00"), null = toko dianggap
/// buka 24 jam (salah satu atau keduanya kosong). `sedangBuka` dihitung
/// backend real-time tiap request (WIB, lihat `JastipToko::sedangBuka()`).
///
/// `fotoUrl` = foto profil/logo toko (thumbnail persegi di app pelanggan).
/// `fotoCoverUrl` = foto background/cover toko (belum dirender app
/// pelanggan — kolom baru 20 Juli 2026, siap dipakai kalau UI pelanggan
/// nanti nambah hero cover). Keduanya bisa diganti mitra sendiri lewat
/// `TokoSettingsRepository.uploadFotoToko`/`uploadCoverToko`.
class TokoProfil {
  final int id;
  final String namaToko;
  final bool isAktif;
  final String? fotoUrl;
  final String? fotoCoverUrl;
  final double? tarifPerKm;
  final String? jamBuka;
  final String? jamTutup;
  final bool sedangBuka;

  const TokoProfil({
    required this.id,
    required this.namaToko,
    required this.isAktif,
    this.fotoUrl,
    this.fotoCoverUrl,
    this.tarifPerKm,
    this.jamBuka,
    this.jamTutup,
    required this.sedangBuka,
  });

  factory TokoProfil.fromJson(Map<String, dynamic> json) {
    return TokoProfil(
      id: (json['id'] as num?)?.toInt() ?? 0,
      namaToko: (json['nama_toko'] ?? '') as String,
      isAktif: json['is_aktif'] == true || json['is_aktif'] == 1,
      fotoUrl: json['foto_url'] as String?,
      fotoCoverUrl: json['foto_cover_url'] as String?,
      tarifPerKm: (json['tarif_per_km'] as num?)?.toDouble(),
      jamBuka: json['jam_buka'] as String?,
      jamTutup: json['jam_tutup'] as String?,
      sedangBuka: json['sedang_buka'] == true || json['sedang_buka'] == 1,
    );
  }
}
