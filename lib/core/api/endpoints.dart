/// API endpoints — sumber tunggal path. Base URL juga di sini biar
/// satu titik ubah saat ganti environment.
class Endpoints {
  static const String baseUrl = 'https://zasha.online/api';

  // ── Auth (Sanctum guard: sanctum_zasha) ──────────────────────────────────
  static const String authLogin = '/v1/auth/zasha/login';
  static const String authRegister = '/v1/auth/zasha/register';
  static const String authLogout = '/v1/auth/zasha/logout';
  static const String authMe = '/v1/auth/zasha/me';

  // ── Bidding — Board (lihat order biddable: mencari/nego) ─────────────────
  static const String board = '/v1/bidding/board';
  static String boardDetail(String uuid) => '/v1/bidding/board/$uuid';
  static String submitOffer(String uuid) => '/v1/bidding/orders/$uuid/offer';

  // ── Bidding — Order Aktif Mitra (sepakat → berjalan → selesai) ──────────
  static const String myOrders = '/v1/bidding/my-orders';
  static String myOfferStatus(String uuid) =>
      '/v1/bidding/orders/$uuid/my-offer-status';
  static String confirmPin(String uuid) =>
      '/v1/bidding/orders/$uuid/confirm-pin';
  // PIN pertama verbal-only (4-digit, SWIPE tanpa input) — HANYA order
  // kategori Jastip/Ojek (tipeLokasi). Kecocokan PIN murni lisan, endpoint
  // ini tidak menerima parameter PIN apa pun. Lihat
  // prompts/case-14-pin-pertama-4digit-jastip-ojek.md.
  static String confirmPinVerbal(String uuid) =>
      '/v1/bidding/orders/$uuid/confirm-pin-verbal';
  static String selesai(String uuid) => '/v1/bidding/orders/$uuid/selesai';
  static String batal(String uuid) => '/v1/bidding/orders/$uuid/batal';
  static String ratePelanggan(String uuid) =>
      '/v1/bidding/orders/$uuid/rate-pelanggan';
  static String updateMitraLocation(String uuid) =>
      '/v1/bidding/orders/$uuid/location';
  // Rincian audit harga (jarak x tarif) untuk order kategori ojek/jastip/
  // kurir (2-titik). 422 kalau kategori bukan salah satu dari tiga tipe ini.
  static String auditHarga(String uuid) =>
      '/v1/bidding/orders/$uuid/audit-harga';
  // Koreksi harga satuan 1 baris rincian item (kategori Jastip form biasa,
  // >1 titik pickup) — overwrite langsung, tanpa histori. Guard backend:
  // status sepakat/berjalan + item milik order ini.
  static String updatePickupItemHarga(String uuid, int itemId) =>
      '/v1/bidding/orders/$uuid/pickup-items/$itemId/harga';
  // Check-in per lokasi ("Saya sudah di [lokasi]") — self-report, no
  // geofence. Idempotent. Saat titik TERAKHIR di-check-in, backend
  // auto-generate PIN handover kedua (lihat confirmHandoverPin di bawah).
  static String checkInPickup(String uuid, int pickupId) =>
      '/v1/bidding/orders/$uuid/pickups/$pickupId/check-in';
  // Checkpoint "Menuju Lokasi N" — snapshot GPS SEKALI saat tombol ditekan
  // (bukan sampling terus). Khusus Jastip multi-lokasi (pickups.length>1).
  // Lihat case-15-prompt-tracking-checkpoint-ganti-polling.md.
  static String menujuPickup(String uuid, int pickupId) =>
      '/v1/bidding/orders/$uuid/pickups/$pickupId/menuju';
  // Serah terima akhir (SWIPE, TANPA PIN) — gerbang KEDUA khusus Jastip
  // multi-lokasi (>1 titik pickup). Dipakai setelah status berjalan +
  // semua titik pickup sudah check-in. PIN handover 4-digit cuma
  // ditampilkan, dicocokkan lisan — TIDAK dikirim ke endpoint ini.
  static String confirmHandoverPin(String uuid) =>
      '/v1/bidding/orders/$uuid/confirm-handover-pin';

  // Review pelanggan TERTENTU (dilihat mitra) — dipopupkan saat mitra tap
  // avatar pelanggan di kartu detail order. Bukan paginated, cukup 20
  // terakhir. Response: { pelanggan: {...}, reviews: [...] }
  static String pelangganReviews(int id) => '/v1/zasha/pelanggan/$id/reviews';

  // Rating yang DITERIMA mitra yang sedang login (halaman "Rating & Ulasan").
  // Paginated 15/page. Response: { stats: {rating_avg, total_rating},
  // ratings: [...], pagination }. BEDA shape dari pelangganReviews di atas —
  // item rating di sini TIDAK punya from_nama/waktu_relatif (backend belum
  // resolve nama pemberi untuk endpoint ini), cuma from_type/kategori/
  // bintang/komentar/created_at (ISO string).
  static const String zashaRatings = '/v1/zasha/ratings';

  // ── Profile & Wallet mitra ──────────────────────────────────────────────
  static const String profile = '/v1/zasha/profile';
  static const String wallet = '/v1/zasha/wallet';
  static const String walletTransactions = '/v1/zasha/wallet/transactions';

  // ── Publik — master data ─────────────────────────────────────────────────
  static const String kategoris = '/v1/kategoris';
  // Flag remote (polling.enabled, dll) — fetch sekali saat app start.
  static const String appConfig = '/v1/app-config';

  // ── Kategori keahlian mitra ──────────────────────────────────────────────
  static const String zashaKategori = '/v1/zasha/kategori';
  static const String zashaKategoriSaya = '/v1/zasha/kategori/saya';
  static const String zashaKategoriSimpan = '/v1/zasha/kategori/simpan';

  // ── FCM push token ───────────────────────────────────────────────────────
  //  - PUT  /fcm-token { token: "..." } → register/update per device
  //  - DELETE /fcm-token              → unregister saat logout
  static const String zashaFcmToken = '/v1/zasha/fcm-token';
  static const String zashaAvatar = '/v1/zasha/avatar';
  static const String zashaStatusOnline = '/v1/zasha/status-online';
  // Set lokasi operasi mandiri (independen order aktif) — dipakai gerbang
  // radius kurir-talangan (JastipKurirService.wajib_punya_lokasi).
  static const String zashaLokasiOperasi = '/v1/zasha/mitra/lokasi-operasi';

  // Firebase custom token (jembatan Sanctum → RTDB, lihat RtdbAuthService).
  // 503 kalau layer RTDB belum aktif di backend — bukan error, silent-skip.
  static const String zashaFirebaseToken = '/v1/zasha/firebase/token';

  // ── Topup (Tokopay QRIS) ─────────────────────────────────────────────────
  static const String topupCreate = '/v1/zasha/topup';
  static String topupStatus(int id) => '/v1/zasha/topup/$id/status';

  // ── Dashboard / statistik mitra ─────────────────────────────────────────
  static const String zashaDashboard = '/v1/zasha/dashboard';

  // ── Referral mitra ───────────────────────────────────────────────────────
  static const String zashaReferral     = '/v1/zasha/referral';
  static const String zashaReferralCode = '/v1/zasha/referral/code';

  // ── Jastip — pesanan produk yang masuk ke toko mitra (sanctum_zasha) ──────
  // GET (+ ?status=) → daftar order produk jastip.
  static const String jastipOrders = '/v1/zasha/jastip/orders';
  // POST { harga_tawar, lat?, lng? } → ajukan tawaran ongkir ke pelanggan.
  static String jastipSubmitOngkir(String uuid) =>
      '/v1/zasha/jastip/orders/$uuid/tawar-ongkir';
  // GET ?lat=&lng= → estimasi ongkir berdasarkan posisi GPS mitra (opsional).
  static String jastipEstimasiOngkir(String uuid) =>
      '/v1/zasha/jastip/orders/$uuid/estimasi-ongkir';
  // POST → mitra mulai belanja, status order jadi 'berjalan'.
  static String jastipProsesBelanja(String uuid) =>
      '/v1/zasha/jastip/orders/$uuid/proses-belanja';
  // POST → toko tolak pesanan produk (mencari/nego → batal) + notif pelanggan.
  static String jastipTolak(String uuid) =>
      '/v1/zasha/jastip/orders/$uuid/tolak';
  // POST { pin } → mitra konfirmasi PIN dari pelanggan saat serah barang.
  // Status order jadi 'selesai' + potong komisi 5% dari ongkir (harga_sepakat).
  // BEDA dari bidding confirm-pin: guard status backend 'berjalan' (bukan
  // 'sepakat') — JANGAN reuse Endpoints.confirmPin (bidding) untuk jastip.
  static String jastipConfirmPin(String uuid) =>
      '/v1/zasha/jastip/orders/$uuid/confirm-pin';
  // PATCH { harga_ajuan } → kurir ajukan koreksi harga 1 item saat belanja
  // (case-19, harga lapangan beda dari snapshot). Pola sama
  // updatePickupItemHarga (case-32), beda tipe order.
  // POST → kurir tandai sudah mampir di 1 titik warung (case-28).
  //  = 'w{warung_id}' atau 'toko', ambil apa adanya dari payload
  // titik_jemput — jangan dibangun ulang di klien.
  static String jastipKunjungiTitik(String uuid, String kunci) =>
      '/v1/zasha/jastip/orders/$uuid/titik/$kunci/kunjungi';
  static String jastipAjukanHargaItem(String uuid, int itemId) =>
      '/v1/zasha/jastip/orders/$uuid/items/$itemId/harga';

  // ── Jastip kurir-talangan (sanctum_zasha) ────────────────────────────────
  // Order toko mitra LAIN yang dilempar karena pemiliknya sedang mengantar.
  // Backend sudah menyaring radius + kelayakan — klien tidak perlu memfilter.
  static const String jastipKurirBoard = '/v1/zasha/jastip/kurir/board';
  // POST → kurir mengambil order (nego → sepakat + PIN). Ongkir tidak dinego.
  static String jastipKurirAmbil(String uuid) =>
      '/v1/zasha/jastip/kurir/orders/$uuid/ambil';
  // POST → pemilik toko menyerahkan barang ke kurir + mengakui talangan.
  // Gate: kurir tidak boleh proses-belanja sebelum ini ditekan.
  static String jastipSerahkanBarang(String uuid) =>
      '/v1/zasha/jastip/orders/$uuid/serahkan-barang';

  // ── Setting toko jastip milik mitra (sanctum_zasha) ───────────────────────
  // CRUD produk/warung dipindah ke app zasha_seller (lihat
  // case-2-rencana-refactor-jastip.md) — endpoint produk/warung TIDAK
  // dikonsumsi lagi dari zasha_mitra, konstantanya dihapus dari sini.
  // Toggle buka/tutup toko — guard backend cukup punya jastip_toko (BEDA
  // dari endpoint produk di atas, tidak mensyaratkan boleh_kelola_produk).
  static const String zashaTokoToggleAktif = '/v1/zasha/toko/toggle-aktif';
  // Profil toko sendiri (jam operasional dkk) + update jam operasional.
  static const String zashaToko = '/v1/zasha/toko';
  static const String zashaTokoJamOperasional = '/v1/zasha/toko/jam-operasional';
  static const String zashaTokoTarif = '/v1/zasha/toko/tarif';
  // Ganti foto profil/logo & foto cover toko sendiri (20 Juli 2026).
  static const String zashaTokoFoto = '/v1/zasha/toko/foto';
  static const String zashaTokoCover = '/v1/zasha/toko/cover';

  // ── Laporan bug / penyalahgunaan ─────────────────────────────────────────
  static const String laporanBug = '/v1/zasha/laporan-bug';

  // ── Alamat tersimpan mitra (home base / lokasi operasional) ──────────────
  static const String alamats = '/v1/zasha/alamats';
  static String alamatById(int id) => '/v1/zasha/alamats/$id';
  static String alamatSetDefault(int id) => '/v1/zasha/alamats/$id/default';

  // ── Google Places proxy (API key di server, di-cache). Pakai ?q=&session=
  //    (uuid 36 char) untuk autocomplete+details, ?lat=&lng= untuk reverse. ──
  static const String placesAutocomplete = '/v1/zasha/places/autocomplete';
  static const String placesDetails = '/v1/zasha/places/details';
  static const String placesReverse = '/v1/zasha/places/reverse';
  // Rute jalan Google Directions (encoded polyline) — sumber polyline peta
  // tracking mitra. WAJIB dipakai alih-alih OSRM supaya rute yang dilihat
  // mitra sama persis dengan punya pelanggan.
  static const String placesDirections = '/v1/zasha/places/directions';

  // ── Chat per-order (Pusher Cloud, TERPISAH dari Reverb order) ────────────
  // Auth dispatch ke broadcaster `pusher` (PUSHER_APP_SECRET), bukan reverb.
  static const String chatBroadcastingAuth = '/chat/broadcasting/auth';
  static String chatSend(int orderId) => '/v1/chat/$orderId/send';
  static String chatHistory(int orderId) => '/v1/chat/$orderId/history';

  // Mark semua unread incoming messages sebagai dibaca. Backend juga
  // broadcast event `chat.read` ke channel setelah update DB.
  // Response: { data: { marked_ids: [int, ...] } }
  static String chatMarkRead(int orderId) => '/v1/chat/$orderId/read';
}
