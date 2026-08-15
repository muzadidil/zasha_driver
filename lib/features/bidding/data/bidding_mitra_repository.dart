import 'package:zasha_core/zasha_core.dart';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/endpoints.dart';
import '../domain/bidding_order_mitra.dart';
import '../domain/order_offer_mitra.dart';

/// Pagination meta — sama bentuk untuk board & my-orders.
class PaginationMeta {
  final int currentPage;
  final int lastPage;
  final int perPage;
  final int total;

  const PaginationMeta({
    required this.currentPage,
    required this.lastPage,
    required this.perPage,
    required this.total,
  });

  factory PaginationMeta.fromJson(Map<String, dynamic> json) {
    return PaginationMeta(
      currentPage: (json['current_page'] as num?)?.toInt() ?? 1,
      lastPage: (json['last_page'] as num?)?.toInt() ?? 1,
      perPage: (json['per_page'] as num?)?.toInt() ?? 0,
      total: (json['total'] as num?)?.toInt() ?? 0,
    );
  }

  bool get hasNextPage => currentPage < lastPage;
}

/// Hasil board list (orders biddable + pagination + flag punya order aktif).
typedef BoardResult = ({
  List<BiddingOrderMitra> orders,
  PaginationMeta pagination,
  bool hasOrderAktif,
});

/// Hasil board detail (order + my offer kalau pernah submit + flag aktif).
typedef BoardDetailResult = ({
  BiddingOrderMitra order,
  OrderOfferMitra? myOffer,
  bool hasOrderAktif,
});

/// Hasil confirm PIN — backend reply komisi yang dipotong + saldo total
/// baru. Tampilkan apa adanya (single field, sudah komisi+utama).
typedef ConfirmPinResult = ({
  BiddingOrderMitra order,
  double komisiDipotong,
  double saldo,
});

/// Hasil my-orders (daftar order mitra). Tidak return pagination ke caller
/// karena UI default tampil all status aktif (sepakat+berjalan) — kalau
/// nanti butuh pagination, expand result jadi record.
typedef MyOrdersResult = List<BiddingOrderMitra>;

/// Hasil GET /v1/bidding/orders/{uuid}/my-offer-status.
/// Dipakai saat order sudah tidak ada di board (404) — misal setelah
/// TawaranDitolak / OrderKadaluarsa — untuk tahu status final tawaran mitra.
typedef MyOfferStatusResult = ({
  String orderUuid,
  String orderStatus,
  String? offerStatus,
});

/// Hasil GET /v1/zasha/wallet — breakdown saldo komisi & utama.
/// `saldoKomisi` = welcome bonus + referral payout (tidak bisa cair).
/// `saldoUtama`  = topup Tokopay.
/// `total` = jumlahan.
typedef WalletBalance = ({
  double saldoKomisi,
  double saldoUtama,
  double total,
});

/// Hasil GET /v1/bidding/orders/{uuid}/audit-harga — rincian jarak x tarif
/// untuk order kategori ojek/jastip/kurir (2-titik). Dipakai mitra untuk
/// verifikasi harga_ajuan/harga_sepakat tidak salah hitung. Read-only,
/// tidak menyentuh logika komisi/wallet.
typedef AuditHargaResult = ({
  String? jemputAlamat,
  String? titikKeduaAlamat,
  double? jarakKm,
  double? tarifPerKm,
  int hargaAjuan,
  int? hargaSepakat,
  String? catatan,
});

/// Repository BIDDING untuk MITRA. Semua method ngelempar [ApiException]
/// kalau gagal — UI cukup catch satu tipe.
///
/// Endpoint match `BoardApiController` & `MitraOrderApiController` di backend
/// (auth:sanctum_zasha). PIN dikirim sebagai STRING 6 digit (regex backend).
class BiddingMitraRepository {
  final Dio _dio;

  BiddingMitraRepository(this._dio);

  /// GET /v1/bidding/board?kategori=&page=
  Future<BoardResult> getBoard({int? kategoriId, int page = 1}) async {
    try {
      final res = await _dio.get(
        Endpoints.board,
        queryParameters: {
          'kategori': ?kategoriId,
          'page': page,
        },
      );
      final body = res.data as Map<String, dynamic>;
      final orders = (body['orders'] as List? ?? const [])
          .map((e) => BiddingOrderMitra.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);
      final pagination = PaginationMeta.fromJson(
        (body['pagination'] as Map?)?.cast<String, dynamic>() ?? const {},
      );
      return (
        orders: orders,
        pagination: pagination,
        hasOrderAktif: body['has_order_aktif'] == true,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat papan order.');
    }
  }

  /// GET /v1/bidding/board/{uuid}
  Future<BoardDetailResult> getBoardDetail(String uuid) async {
    try {
      final res = await _dio.get(Endpoints.boardDetail(uuid));
      final body = res.data as Map<String, dynamic>;
      final order = BiddingOrderMitra.fromJson(
        body['order'] as Map<String, dynamic>,
      );
      final offerRaw = body['my_offer'];
      final offer = offerRaw is Map<String, dynamic>
          ? OrderOfferMitra.fromJson(offerRaw)
          : null;
      return (
        order: order,
        myOffer: offer,
        hasOrderAktif: body['has_order_aktif'] == true,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat detail order.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/offer
  ///
  /// Sukses backend = 201 (bukan 200) — diperlakukan sebagai success
  /// otomatis oleh Dio (default validateStatus). Return [OrderOfferMitra]
  /// dari field `offer`.
  Future<OrderOfferMitra> submitOffer(
    String uuid,
    int hargaTawar, {
    double? lat,
    double? lng,
  }) async {
    try {
      final res = await _dio.post(
        Endpoints.submitOffer(uuid),
        data: {
          'harga_tawar': hargaTawar,
          // Lokasi mitra (mode dinamis). Null → tidak dikirim → backend pakai
          // alamat default (mode tetap).
          'lat': ?lat,
          'lng': ?lng,
        },
      );
      final body = res.data as Map<String, dynamic>;
      return OrderOfferMitra.fromJson(body['offer'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengirim tawaran.');
    }
  }

  /// GET /v1/bidding/my-orders?status=
  ///
  /// `status` opsional: sepakat | berjalan | selesai | batal. Kalau null
  /// atau invalid, backend default ke aktif (sepakat+berjalan).
  Future<MyOrdersResult> getMyOrders({String? status}) async {
    try {
      final res = await _dio.get(
        Endpoints.myOrders,
        queryParameters: {'status': ?status},
      );
      final body = res.data as Map<String, dynamic>;
      return (body['orders'] as List? ?? const [])
          .map((e) => BiddingOrderMitra.fromJson(e as Map<String, dynamic>))
          .toList(growable: false);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat order kamu.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/confirm-pin
  ///
  /// PIN dikirim sebagai STRING "123456" (regex backend `^[0-9]{6}$`).
  /// JANGAN int.parse di sini — backend tolak kalau bukan string.
  Future<ConfirmPinResult> confirmPin(String uuid, String pin) async {
    try {
      final res = await _dio.post(
        Endpoints.confirmPin(uuid),
        data: {'pin': pin},
      );
      final body = res.data as Map<String, dynamic>;
      return (
        order: BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>),
        komisiDipotong: _toDouble(body['komisi_dipotong']),
        saldo: _toDouble(body['saldo']),
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal konfirmasi PIN.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/confirm-pin-verbal — swipe tanpa PIN,
  /// HANYA order Jastip/Ojek (case 14). Guard kategori ditegakkan backend.
  Future<ConfirmPinResult> confirmPinVerbal(String uuid) async {
    try {
      final res = await _dio.post(Endpoints.confirmPinVerbal(uuid));
      final body = res.data as Map<String, dynamic>;
      return (
        order: BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>),
        komisiDipotong: _toDouble(body['komisi_dipotong']),
        saldo: _toDouble(body['saldo']),
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal konfirmasi PIN.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/selesai
  Future<BiddingOrderMitra> selesai(String uuid) async {
    try {
      final res = await _dio.post(Endpoints.selesai(uuid));
      final body = res.data as Map<String, dynamic>;
      return BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menandai selesai.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/batal
  /// Body: reason (max 500 char). Hanya valid saat status SEPAKAT
  /// (sebelum PIN). Backend menolak kalau status BERJALAN.
  Future<BiddingOrderMitra> batal(String uuid, String reason) async {
    try {
      final res = await _dio.post(
        Endpoints.batal(uuid),
        data: {'reason': reason},
      );
      final body = res.data as Map<String, dynamic>;
      return BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal membatalkan order.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/location
  ///
  /// Live tracking lokasi mitra pas status order = SEPAKAT. Backend tolak:
  ///  - 403 kalau bukan winner (zasha_id != auth)
  ///  - 422 kalau status != sepakat (order udah berubah → controller stop)
  ///  - 429 throttle (route-level 12 req/min ≈ 5 detik antar request)
  ///
  /// Body: `{lat, lng}` numeric. Return void on success.
  Future<void> updateMitraLocation(
    String uuid,
    double lat,
    double lng,
  ) async {
    try {
      await _dio.post(
        Endpoints.updateMitraLocation(uuid),
        data: {'lat': lat, 'lng': lng},
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal kirim lokasi.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/rate-pelanggan
  ///
  /// Mitra kasih rating pelanggan setelah order selesai. Body:
  ///  - `bintang` int 1-5 (wajib)
  ///  - `komentar` string nullable (max 500 char)
  ///
  /// Backend validate: order status=selesai, mitra ini pemenang,
  /// belum pernah rate. Error 422 = sudah dinilai / belum selesai —
  /// caller (RatingSheet) tampilkan pesan apa adanya.
  Future<void> ratePelanggan(
    String uuid,
    int bintang,
    String? komentar,
  ) async {
    try {
      await _dio.post(
        Endpoints.ratePelanggan(uuid),
        data: {
          'bintang': bintang,
          'komentar': komentar,
        },
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal kirim rating.');
    }
  }

  /// POST /v1/zasha/avatar — upload foto profil, kembalikan avatar_url baru.
  Future<String> uploadAvatar(File file) async {
    try {
      final form = FormData.fromMap({
        'avatar': await MultipartFile.fromFile(
          file.path,
          filename: file.path.split('/').last,
        ),
      });
      final res = await _dio.post(Endpoints.zashaAvatar, data: form);
      final body = res.data as Map<String, dynamic>;
      return (body['avatar_url'] as String?) ?? '';
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal upload foto profil.');
    }
  }

  /// GET /v1/zasha/profile
  Future<ZashaProfile> getProfile() async {
    try {
      final res = await _dio.get(Endpoints.profile);
      final body = res.data as Map<String, dynamic>;
      // Backend bisa wrap di `user` atau langsung flat — handle dua-duanya.
      final raw = (body['user'] as Map?) ?? body;
      return ZashaProfile.fromJson(raw.cast<String, dynamic>());
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat profil.');
    }
  }

  /// GET /v1/zasha/wallet → breakdown saldo komisi + utama + total.
  /// Single source of truth saldo mitra di Flutter.
  Future<WalletBalance> getWallet() async {
    try {
      final res = await _dio.get(Endpoints.wallet);
      final body = res.data as Map<String, dynamic>;
      return (
        saldoKomisi: _toDouble(body['saldo_komisi']),
        saldoUtama: _toDouble(body['saldo_utama']),
        total: _toDouble(body['total']),
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat saldo.');
    }
  }

  /// PATCH /v1/zasha/status-online → toggle online/istirahat.
  /// Backend balas { is_online: bool } — return nilai barunya saja.
  /// Saat is_online=false, mitra dikecualikan dari FCM order baru.
  Future<bool> toggleOnline() async {
    try {
      final res = await _dio.patch(Endpoints.zashaStatusOnline);
      final body = res.data;
      if (body is Map) {
        return body['is_online'] == true || body['is_online'] == 1;
      }
      return false;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengubah status online.');
    }
  }

  /// POST /v1/zasha/mitra/lokasi-operasi — set lokasi operasi mandiri
  /// (`zashas.lokasi_lat/lng`), independen dari order bidding aktif.
  /// Dipakai gerbang radius kurir-talangan (JastipKurirService) — mitra
  /// yang belum pernah dapat order bidding sebelumnya (jadi belum pernah
  /// ke-track via LocationTrackingController) bisa isi lokasinya lewat sini.
  Future<void> updateLokasiOperasi(double lat, double lng) async {
    try {
      await _dio.post(
        Endpoints.zashaLokasiOperasi,
        data: {'lokasi_lat': lat, 'lokasi_lng': lng},
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menyimpan lokasi operasi.');
    }
  }

  /// GET /v1/bidding/orders/{uuid}/my-offer-status
  ///
  /// Endpoint khusus untuk order yang sudah tidak ada di board (misal sudah
  /// expired / offer ditolak → board 404). Balikkan order_status + offer_status
  /// tanpa butuh order masih biddable. Throw [ApiException] kalau gagal.
  Future<MyOfferStatusResult> getMyOfferStatus(String uuid) async {
    try {
      final res = await _dio.get(Endpoints.myOfferStatus(uuid));
      final body = res.data as Map<String, dynamic>;
      return (
        orderUuid: (body['order_uuid'] ?? uuid) as String,
        orderStatus: (body['order_status'] ?? '') as String,
        offerStatus: body['offer_status'] as String?,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat status tawaran.');
    }
  }

  /// GET /v1/bidding/orders/{uuid}/audit-harga
  ///
  /// Rincian jarak x tarif untuk order kategori ojek/jastip/kurir (2-titik).
  /// Backend balas 422 kalau kategori order bukan salah satu dari tiga tipe
  /// itu (tidak ada detail per-titik) — caller (UI) cukup tampilkan state
  /// netral "tidak tersedia", JANGAN treat sebagai error fatal.
  Future<AuditHargaResult> getAuditHarga(String uuid) async {
    try {
      final res = await _dio.get(Endpoints.auditHarga(uuid));
      final body = res.data as Map<String, dynamic>;
      final data = (body['data'] as Map?)?.cast<String, dynamic>() ?? body;
      return (
        jemputAlamat: data['jemput_alamat'] as String?,
        titikKeduaAlamat: data['titik_kedua_alamat'] as String?,
        jarakKm: _toDoubleOrNull(data['jarak_km']),
        tarifPerKm: _toDoubleOrNull(data['tarif_per_km']),
        hargaAjuan: (data['harga_ajuan'] as num?)?.toInt() ?? 0,
        hargaSepakat: (data['harga_sepakat'] as num?)?.toInt(),
        catatan: data['catatan'] as String?,
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat rincian harga.');
    }
  }

  /// PATCH /v1/bidding/orders/{uuid}/pickup-items/{itemId}/harga
  ///
  /// Mitra koreksi harga satuan 1 baris rincian item (mis. "gorengan naik").
  /// Overwrite langsung — TIDAK ada histori harga asli pelanggan tersimpan.
  /// Backend guard: status order sepakat/berjalan + item milik order ini
  /// (403/404/422 kalau tidak, caller cukup tampilkan message apa adanya).
  /// Return order terbaru — total per titik & total keseluruhan sudah
  /// ke-update (dihitung on-the-fly dari qty × harga_satuan baru).
  Future<BiddingOrderMitra> updatePickupItemHarga(
    String uuid,
    int itemId,
    int hargaSatuan,
  ) async {
    try {
      final res = await _dio.patch(
        Endpoints.updatePickupItemHarga(uuid, itemId),
        data: {'harga_satuan': hargaSatuan},
      );
      final body = res.data as Map<String, dynamic>;
      return BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memperbarui harga item.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/pickups/{pickupId}/check-in
  ///
  /// Mitra tekan "Saya sudah di [lokasi]" — self-report, tidak ada validasi
  /// geofence. Idempotent (re-tap cukup overwrite visited_at, tidak error).
  /// Backend guard: status sepakat/berjalan + pickup milik order ini.
  /// Kalau ini titik TERAKHIR yang belum visited, backend otomatis
  /// generate PIN handover kedua (mitra tidak perlu aksi tambahan — cukup
  /// refresh/poll order untuk tahu semua titik sudah selesai).
  Future<BiddingOrderMitra> checkInPickup(String uuid, int pickupId) async {
    try {
      final res = await _dio.post(Endpoints.checkInPickup(uuid, pickupId));
      final body = res.data as Map<String, dynamic>;
      return BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal check-in lokasi.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/pickups/{pickupId}/menuju
  ///
  /// Mitra tekan "Menuju Lokasi N" — kirim SATU snapshot GPS mitra saat itu
  /// (bukan sampling terus-menerus). Backend broadcast sekali ke pelanggan
  /// untuk re-center peta, TIDAK ada update lanjutan sampai checkpoint
  /// berikutnya. Khusus Jastip multi-lokasi (pickups.length > 1). Lihat
  /// case-15-prompt-tracking-checkpoint-ganti-polling.md.
  /// Body: `{lat, lng}` numeric.
  Future<void> menujuPickup(
    String uuid,
    int pickupId,
    double lat,
    double lng,
  ) async {
    try {
      await _dio.post(
        Endpoints.menujuPickup(uuid, pickupId),
        data: {'lat': lat, 'lng': lng},
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal kirim checkpoint lokasi.');
    }
  }

  /// POST /v1/bidding/orders/{uuid}/confirm-handover-pin
  ///
  /// Serah terima akhir khusus Jastip multi-lokasi — SWIPE, TANPA body PIN
  /// apa pun. PIN handover 4-digit yang tampil di kedua app cuma dicocokkan
  /// SECARA LISAN oleh mitra & pelanggan — backend tidak menerima/memvalidasi
  /// input PIN sama sekali (lihat prompts/koreksi-2-handover-pin-masih-salah.md).
  /// Sukses → status order 'selesai', TIDAK ada potongan komisi kedua
  /// (komisi sudah lunas di confirm-pin pertama). Backend guard: order
  /// harus >1 titik pickup (422 kalau tidak).
  Future<BiddingOrderMitra> confirmHandoverPin(String uuid) async {
    try {
      final res = await _dio.post(Endpoints.confirmHandoverPin(uuid));
      final body = res.data as Map<String, dynamic>;
      return BiddingOrderMitra.fromJson(body['order'] as Map<String, dynamic>);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menyelesaikan serah terima.');
    }
  }

  /// GET /v1/zasha/pelanggan/{id}/reviews
  ///
  /// Review pelanggan tertentu (dipopupkan saat mitra tap avatar pelanggan
  /// di kartu detail order). Return JSON mentah — shape { pelanggan: {...},
  /// reviews: [...] }, di-parse widget pemanggil langsung (kebutuhan
  /// sekali-pakai, tidak butuh model domain terpisah).
  Future<Map<String, dynamic>> getPelangganReviews(int pelangganId) async {
    try {
      final res = await _dio.get(Endpoints.pelangganReviews(pelangganId));
      return res.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat review pelanggan.');
    }
  }

  /// GET /v1/zasha/ratings
  ///
  /// Rating yang DITERIMA mitra yang sedang login (halaman "Rating &
  /// Ulasan"). Return JSON mentah — shape { stats: {...}, ratings: [...],
  /// pagination: {...} }. Cukup page 1 (15 item) untuk kebutuhan halaman
  /// ini, tidak load-more.
  Future<Map<String, dynamic>> getMyRatings() async {
    try {
      final res = await _dio.get(Endpoints.zashaRatings);
      return res.data as Map<String, dynamic>;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat ulasan.');
    }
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
}

/// Provider repo — singleton via [dioProvider].
final biddingMitraRepositoryProvider = Provider<BiddingMitraRepository>((ref) {
  return BiddingMitraRepository(ref.read(dioProvider));
});
