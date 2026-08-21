import 'package:zasha_core/zasha_core.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/endpoints.dart';
import '../domain/jastip_order.dart';
import '../domain/kurir_order.dart';

/// Repository pesanan toko (jastip) untuk MITRA. Semua method melempar
/// [ApiException] kalau gagal — UI cukup catch satu tipe. READ-ONLY:
/// Tahap 1 hanya GET daftar order. Endpoint match guard `sanctum_zasha`.
class JastipRepository {
  JastipRepository(this._dio);
  final Dio _dio;

  /// GET /v1/zasha/jastip/orders (+ optional ?status=).
  ///
  /// `status` opsional untuk filter di sisi backend. Null → tidak dikirim
  /// (backend pakai default-nya).
  Future<List<JastipOrder>> getOrders({String? status}) async {
    try {
      final res = await _dio.get(
        Endpoints.jastipOrders,
        queryParameters: {'status': ?status},
      );
      return _extractList(res.data)
          .whereType<Map>()
          .map((e) => JastipOrder.fromJson(e.cast<String, dynamic>()))
          .toList(growable: false);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat pesanan toko.');
    }
  }

  /// POST /v1/zasha/jastip/orders/{uuid}/tawar-ongkir
  ///
  /// Ajukan tawaran ongkir ke pelanggan. [ongkir] = nilai dalam rupiah (int),
  /// [lat]/[lng] opsional (posisi GPS mitra saat mengajukan).
  Future<void> submitOngkir(
    String uuid,
    int ongkir, {
    double? lat,
    double? lng,
  }) async {
    try {
      await _dio.post(
        Endpoints.jastipSubmitOngkir(uuid),
        data: {
          'harga_tawar': ongkir,
          'lat': lat,
          'lng': lng,
        },
      );
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengirim tawaran ongkir.');
    }
  }

  /// POST /v1/zasha/jastip/orders/{uuid}/proses-belanja
  ///
  /// Mitra mulai belanja. Backend set status → 'berjalan' dan kirim
  /// event OrderBerjalan ke pelanggan.
  Future<void> prosesBelanja(String uuid) async {
    try {
      await _dio.post(Endpoints.jastipProsesBelanja(uuid));
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mulai proses belanja.');
    }
  }

  /// POST /v1/zasha/jastip/orders/{uuid}/tolak
  ///
  /// Toko menolak pesanan produk yang masuk (hanya status mencari/nego).
  /// Backend set status → 'batal' + notif pelanggan.
  Future<void> tolakOrder(String uuid) async {
    try {
      await _dio.post(Endpoints.jastipTolak(uuid));
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menolak pesanan.');
    }
  }

  /// POST /v1/zasha/jastip/orders/{uuid}/confirm-pin
  ///
  /// Mitra tap konfirmasi "pesanan selesai" saat serah barang ke pelanggan
  /// — TANPA PIN (dihapus 4 Agustus 2026, disamakan Gojek: cukup tap
  /// manual, tidak ada kode). Backend validasi status='berjalan', lalu set
  /// status → 'selesai' + potong komisi 5% dari ongkir (harga_sepakat).
  /// Nama method & endpoint sengaja TETAP `confirmPin`/`confirm-pin`
  /// (cuma perilakunya yang berubah, bukan kontrak API).
  ///
  /// JANGAN reuse BiddingMitraRepository.confirmPin — endpoint backend
  /// beda (guard status 'berjalan', bukan 'sepakat').
  Future<void> confirmPin(String uuid) async {
    try {
      await _dio.post(Endpoints.jastipConfirmPin(uuid));
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal konfirmasi pesanan selesai.');
    }
  }

  /// GET /v1/zasha/jastip/kurir/board
  ///
  /// Order toko mitra LAIN yang dilempar ke kurir. Backend sudah menyaring
  /// kelayakan (radius toko, tidak punya order aktif, akun aktif) — klien
  /// menampilkan apa adanya, JANGAN memfilter ulang di sini.
  ///
  /// List kosong = tidak ada tawaran, bukan error.
  Future<List<KurirOrder>> getKurirBoard() async {
    try {
      final res = await _dio.get(Endpoints.jastipKurirBoard);
      return _extractList(res.data)
          .whereType<Map>()
          .map((e) => KurirOrder.fromJson(e.cast<String, dynamic>()))
          .toList(growable: false);
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal memuat order kurir.');
    }
  }

  /// POST /v1/zasha/jastip/kurir/orders/{uuid}/ambil
  ///
  /// Ambil order sebagai kurir. Ongkir tidak dinegosiasi — dikunci di tarif
  /// toko asal. Backend memvalidasi ulang kelayakan, jadi 422 di sini normal
  /// kalau order keburu diambil kurir lain.
  ///
  /// Mengembalikan nominal talangan yang harus dibawa ke toko.
  Future<double> ambilOrderKurir(String uuid) async {
    try {
      final res = await _dio.post(Endpoints.jastipKurirAmbil(uuid));
      final data = res.data;
      if (data is Map && data['talangan'] != null) {
        final t = data['talangan'];
        if (t is num) return t.toDouble();
        return double.tryParse(t.toString()) ?? 0;
      }
      return 0;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengambil order.');
    }
  }

  /// POST /v1/zasha/jastip/orders/{uuid}/serahkan-barang
  ///
  /// Pemilik toko menandai barang sudah diserahkan ke kurir DAN talangan
  /// sudah diterima. Uangnya cash di luar app — ini cuma pencatatan.
  /// Kurir tidak bisa mulai mengantar sebelum ini ditekan.
  Future<void> serahkanBarang(String uuid) async {
    try {
      await _dio.post(Endpoints.jastipSerahkanBarang(uuid));
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menandai serah barang.');
    }
  }

  /// GET /v1/zasha/jastip/orders/{uuid}/estimasi-ongkir?lat=&lng=
  ///
  /// Estimasi ongkir berdasarkan posisi GPS mitra. Endpoint opsional — caller
  /// harus catch [ApiException] kalau endpoint belum tersedia (404).
  Future<int> getEstimasiOngkir(
    String uuid, {
    required double lat,
    required double lng,
  }) async {
    try {
      final res = await _dio.get(
        Endpoints.jastipEstimasiOngkir(uuid),
        queryParameters: {'lat': lat, 'lng': lng},
      );
      final raw = res.data;
      // Terima { data: { ongkir: 15000 } } atau { ongkir: 15000 } atau angka
      // langsung.
      dynamic val;
      if (raw is num) {
        val = raw;
      } else if (raw is Map) {
        final inner = raw['data'];
        val = inner is Map ? inner['ongkir'] : (raw['ongkir'] ?? inner);
      }
      if (val is num) return val.toInt();
      return int.tryParse(val?.toString() ?? '') ?? 0;
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal ambil estimasi ongkir.');
    }
  }

  /// PATCH /v1/zasha/jastip/orders/{uuid}/items/{itemId}/harga
  ///
  /// Case-19 — kurir ajukan koreksi harga 1 item saat belanja (harga
  /// lapangan beda dari snapshot). Backend set status item jadi 'pending'
  /// + koreksi_expired_at +60 detik, broadcast ke pelanggan. Pola sama
  /// persis `updatePickupItemHarga` (Jastip Custom, case-32) — JANGAN
  /// desain ulang state machine, cuma beda endpoint & tipe order.
  Future<JastipOrder> ajukanHargaItem(
    String uuid,
    int itemId,
    int hargaAjuan,
  ) async {
    try {
      final res = await _dio.patch(
        Endpoints.jastipAjukanHargaItem(uuid, itemId),
        data: {'harga_ajuan': hargaAjuan},
      );
      final body = res.data;
      final orderJson = body is Map ? body['order'] : null;
      if (orderJson is! Map) {
        throw ApiException('Respons server tidak valid.');
      }
      return JastipOrder.fromJson(orderJson.cast<String, dynamic>());
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal mengajukan harga baru.');
    }
  }

  /// POST /v1/zasha/jastip/orders/{uuid}/titik/{kunci}/kunjungi
  ///
  /// Case-28 — kurir tandai sudah mampir di 1 titik warung. Idempoten di
  /// sisi backend, jadi aman kalau tertekan dua kali.
  Future<JastipOrder> kunjungiTitik(String uuid, String kunci) async {
    try {
      final res = await _dio.post(Endpoints.jastipKunjungiTitik(uuid, kunci));
      final body = res.data;
      final orderJson = body is Map ? body['order'] : null;
      if (orderJson is! Map) {
        throw ApiException('Respons server tidak valid.');
      }
      return JastipOrder.fromJson(orderJson.cast<String, dynamic>());
    } on DioException catch (e) {
      throw ApiException.fromDio(e, fallback: 'Gagal menandai kunjungan.');
    }
  }

  /// Ambil array order dari body secara defensif. Backend envelope di app ini
  /// beragam (`{orders: []}` di bidding, `{data: []}` di kategoris), jadi
  /// terima ketiga bentuk: list langsung, `{data: []}`, atau `{orders: []}`.
  static List<dynamic> _extractList(dynamic data) {
    if (data is List) return data;
    if (data is Map) {
      final d = data['data'];
      if (d is List) return d;
      final o = data['orders'];
      if (o is List) return o;
      // Nested: {data: {orders: []}}
      if (d is Map && d['orders'] is List) return d['orders'] as List;
    }
    return const [];
  }
}

final jastipRepositoryProvider = Provider<JastipRepository>(
  (ref) => JastipRepository(ref.read(dioProvider)),
);

/// Daftar order jastip yang masuk. `arg` = filter status (null = semua/
/// default backend). Pola sama dengan `referralProvider` — read-only
/// FutureProvider, di-refresh via `ref.invalidate`.
final jastipOrdersProvider =
    FutureProvider.family<List<JastipOrder>, String?>((ref, status) {
  return ref.read(jastipRepositoryProvider).getOrders(status: status);
});

/// Tawaran order kurir untuk mitra login (order toko mitra lain yang
/// dilempar). Di-refresh via `ref.invalidate` — dipicu pull-to-refresh dan
/// event Pusher `JastipKurirDibuka`.
final kurirBoardProvider = FutureProvider<List<KurirOrder>>((ref) {
  return ref.read(jastipRepositoryProvider).getKurirBoard();
});
