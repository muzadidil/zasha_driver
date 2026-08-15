import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'dart:ui' show Color;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../api/endpoints.dart';
import '../nav/sepakat_nav.dart';
import '../../features/akun/presentation/profile_provider.dart';
import '../../router/app_router.dart';

/// Top-level background message handler — wajib top-level + `@pragma(...)`
/// supaya survived tree-shaking di release build dan bisa di-invoke Flutter
/// engine dari isolate baru pas app ke-suspend.
///
/// Server kirim payload dengan field `notification` → Android system layer
/// sendiri yang tampilkan notif (sound + vibration ngikutin channel). Untuk
/// data-only payload, di sini perlu `Firebase.initializeApp()` +
/// `FlutterLocalNotificationsPlugin.show(...)` — di-skip karena belum ada
/// use case data-only di mitra.
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kDebugMode) {
    debugPrint(
      '[FcmService] bg message: id=${message.messageId} '
      'notif=${message.notification?.title} data=${message.data}',
    );
  }
}

/// FCM + flutter_local_notifications wiring untuk app MITRA.
///
/// Tanggung jawab:
///  - bikin Android notification channel `zasha_notif` (High importance,
///    sound + vibration default) supaya notif muncul + bunyi walau layar mati.
///  - request POST_NOTIFICATIONS (Android 13+) + APNs (iOS).
///  - ambil FCM token + sync ke backend (PUT /v1/zasha/fcm-token, bearer
///    Sanctum mitra lewat ApiClient yang ada).
///  - listen onTokenRefresh → re-sync.
///  - foreground onMessage → render via flutter_local_notifications.
///  - onMessageOpenedApp → log dulu, navigasi nyusul.
///  - logout hook: DELETE /v1/zasha/fcm-token + invalidate FCM token lokal.
///
/// Pola singleton (sama dgn PusherService.instance) — init sekali di
/// main(), re-used selama app lifetime.
class FcmService {
  FcmService._();
  static final FcmService instance = FcmService._();

  static const String channelId = 'zasha_notif';
  static const String channelName = 'Notifikasi Zasha Mitra';
  static const String channelDesc =
      'Order masuk, status tawaran, dan info penting dari Zasha.';

  // Channel khusus panggilan jastip produk — suara dering_jastip.wav.
  // ID baru (bukan modifikasi channel lama) karena Android tidak bisa
  // update sound channel yang sudah pernah dibuat di sebuah HP.
  static const String jastipChannelId = 'panggilan_jastip';
  static const String jastipChannelName = 'Panggilan Jastip';
  static const String jastipChannelDesc =
      'Notifikasi order jastip produk masuk dengan suara dering khusus.';

  final FlutterLocalNotificationsPlugin _localNotif =
      FlutterLocalNotificationsPlugin();

  bool _inited = false;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onOpenedAppSub;
  StreamSubscription<String>? _tokenRefreshSub;

  /// Idempotent init. Call once di main() setelah `Firebase.initializeApp()`.
  /// Kalau fail (mis. Play Services absent), silent — fitur core app tetap
  /// jalan tanpa push notif.
  Future<void> init() async {
    if (_inited) return;
    _inited = true;

    // 1. Init flutter_local_notifications + bikin channel Android.
    try {
      await _localNotif.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat_notify'),
          iOS: DarwinInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (resp) {
          if (kDebugMode) {
            debugPrint(
              '[FcmService] local notif tapped: payload=${resp.payload}',
            );
          }
        },
      );

      final androidImpl = _localNotif
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.createNotificationChannel(
        const AndroidNotificationChannel(
          channelId,
          channelName,
          description: channelDesc,
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
          showBadge: true,
        ),
      );

      // Channel panggilan jastip — suara custom dering_jastip.wav.
      // Dibuat TERPISAH dari channel zasha_notif supaya tidak menimpa
      // channel lama yang sudah terbuat di HP user.
      await androidImpl?.createNotificationChannel(
        const AndroidNotificationChannel(
          jastipChannelId,
          jastipChannelName,
          description: jastipChannelDesc,
          importance: Importance.max,
          playSound: true,
          sound: RawResourceAndroidNotificationSound('dering_jastip'),
          enableVibration: true,
          showBadge: true,
        ),
      );

      // POST_NOTIFICATIONS runtime permission (Android 13+). Pre-13 no-op.
      await androidImpl?.requestNotificationsPermission();
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('[FcmService] localNotif init gagal: $e\n$st');
      }
    }

    // 2. Permission FCM (alert/badge/sound — iOS APNs + Android wrapper).
    try {
      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        badge: true,
        sound: true,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FcmService] requestPermission gagal: $e');
      }
    }

    // 3. Foreground handler: render local notif pakai channel zasha_notif
    // supaya getar + bunyi walau app aktif.
    _onMessageSub =
        FirebaseMessaging.onMessage.listen(_onForegroundMessage);

    // 4. App di-buka via tap notif (background → foreground).
    _onOpenedAppSub =
        FirebaseMessaging.onMessageOpenedApp.listen(_onMessageOpenedApp);

    // 4b. App di-launch dari terminated via tap notif → route setelah splash
    // selesai. Fire-and-forget, gak nahan startup.
    unawaited(_handleInitialMessage());

    // 5. Token refresh — re-sync ke backend.
    _tokenRefreshSub =
        FirebaseMessaging.instance.onTokenRefresh.listen((newToken) {
      if (kDebugMode) {
        debugPrint('[FcmService] token refresh: ${newToken.substring(0, 16)}…');
      }
      unawaited(_pushTokenToBackend(newToken));
    });
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    if (kDebugMode) {
      debugPrint(
        '[FcmService] fg message: id=${message.messageId} '
        'notif=${message.notification?.title} data=${message.data}',
      );
    }
    // Pengumuman admin (maintenance/perbaikan/info penting) → langsung
    // tampil sebagai popup, BUKAN masuk system tray seperti notif biasa.
    if (message.data['type'] == 'announcement') {
      _showAnnouncementDialog(message.data);
      return;
    }

    final notif = message.notification;
    if (notif == null) return;

    // Order jastip produk baru → channel panggilan_jastip (suara custom).
    if (message.data['type'] == 'jastip_produk_baru') {
      await showJastipNotif(
        title: notif.title ?? 'Panggilan Jastip',
        body: notif.body ?? 'Ada order jastip produk baru!',
        payload: message.data.isEmpty ? null : message.data.toString(),
      );
      return;
    }

    try {
      await _localNotif.show(
        (message.messageId ??
                notif.title ??
                '${DateTime.now().millisecondsSinceEpoch}')
            .hashCode,
        notif.title,
        notif.body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            channelId,
            channelName,
            channelDescription: channelDesc,
            importance: Importance.high,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
            icon: '@drawable/ic_stat_notify',
            color: const Color(0xFF1F2F65),
            ticker: notif.title,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: message.data.isEmpty ? null : message.data.toString(),
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FcmService] show localNotif gagal: $e');
      }
    }
  }

  /// Tampilkan notifikasi lokal via channel 'panggilan_jastip' (suara custom).
  ///
  /// Dipanggil oleh caller (mis. dari _onForegroundMessage kalau
  /// data['type'] == 'jastip_produk_baru'). Judul + body dari FCM payload.
  Future<void> showJastipNotif({
    required String title,
    required String body,
    String? payload,
  }) async {
    try {
      await _localNotif.show(
        DateTime.now().millisecondsSinceEpoch.hashCode,
        title,
        body,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            jastipChannelId,
            jastipChannelName,
            channelDescription: jastipChannelDesc,
            importance: Importance.max,
            priority: Priority.max,
            playSound: true,
            sound: RawResourceAndroidNotificationSound('dering_jastip'),
            enableVibration: true,
            icon: '@drawable/ic_stat_notify',
            color: Color(0xFF1F2F65),
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: payload,
      );
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FcmService] showJastipNotif gagal: $e');
      }
    }
  }

  void _onMessageOpenedApp(RemoteMessage message) {
    if (kDebugMode) {
      debugPrint(
        '[FcmService] notification opened app: '
        'data=${message.data} notif=${message.notification?.title}',
      );
    }
    _routeByType(message.data);
  }

  /// Navigasi berdasarkan `data.type` saat notif di-tap.
  ///
  /// Route untuk:
  ///   - `order_sepakat` → /order/{uuid} (tawaran diterima). BUKAN langsung
  ///     /tracking/{uuid} lagi (Case 22) — payload notif cuma bawa uuid,
  ///     tidak ada kategori, jadi keputusan lanjut-ke-tracking-atau-tidak
  ///     didelegasikan ke order_detail_screen.dart yang sudah punya data
  ///     kategori penuh begitu order termuat.
  ///   - `jastip_ongkir_sepakat` → detail order (path beda per golongan mitra)
  ///   - `jastip_order_baru` → daftar Pesanan Toko (path beda per golongan mitra)
  ///   - `chat` → /chat/{orderId} (Detail order + chat)
  ///   - `announcement` → tampil popup (bukan navigasi ke route)
  ///
  /// Golongan Jastip (lihat ZashaProfile.isGolonganJastip) sudah punya
  /// "rumah" sendiri (/jastip/toko, shell terpisah — keputusan Muzadidil
  /// 4 Agustus 2026) — notif jastip diarahkan ke sana, BUKAN /toko/pesanan
  /// lama (yang tetap dipakai golongan Umum yang kebetulan punya toko).
  /// Fallback ke /toko/pesanan kalau profile belum termuat (mis. notif
  /// tap sesaat setelah app baru dibuka) — path lama tetap valid di semua
  /// golongan, jadi aman dipakai sebagai default.
  void _routeByType(Map<String, dynamic> data) {
    final type = data['type']?.toString();
    final orderUuid = data['order_uuid']?.toString();
    final isJastipMitra = _isGolonganJastip();
    final pesananTokoBase = isJastipMitra ? '/jastip/toko' : '/toko/pesanan';

    if (type == 'order_sepakat' && orderUuid != null && orderUuid.isNotEmpty) {
      // Latch anti-dobel: Pusher (foreground) mungkin sudah melempar mitra
      // ke detail sesaat sebelum notif di-tap.
      if (SepakatNav.claim(orderUuid)) _navigate('/order/$orderUuid');
    } else if (type == 'jastip_ongkir_sepakat' &&
        orderUuid != null &&
        orderUuid.isNotEmpty) {
      // Detail order (/toko/pesanan/{uuid}) TIDAK punya varian /jastip/*
      // sendiri — cukup satu route, dipush di atas shell manapun yang aktif.
      if (SepakatNav.claim(orderUuid)) _navigate('/toko/pesanan/$orderUuid');
    } else if (type == 'jastip_order_baru' || type == 'jastip_produk_baru') {
      _navigate(pesananTokoBase);
    } else if (type == 'chat') {
      final orderId = data['order_id'];
      if (orderId != null) {
        final orderIdStr = orderId.toString();
        _navigate('/chat/$orderIdStr');
      }
    } else if (type == 'announcement') {
      _showAnnouncementDialog(data);
    }
  }

  /// Tampilkan popup pengumuman via root navigator context. No-op kalau
  /// context belum tersedia (gagal aman, sama seperti `_navigate`).
  void _showAnnouncementDialog(Map<String, dynamic> data) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) {
      if (kDebugMode) {
        debugPrint('[FcmService] showAnnouncementDialog skip: navigator belum siap');
      }
      return;
    }
    final judul = data['judul']?.toString() ?? 'Pengumuman';
    final deskripsi = data['deskripsi']?.toString() ?? '';
    unawaited(AnnouncementDialog.show(ctx, judul: judul, deskripsi: deskripsi));
  }

  /// Baca golongan mitra dari profileProvider (sudah termuat sejak
  /// splash/login — lihat splash_screen.dart, login_screen.dart). Read-only,
  /// TIDAK trigger fetch baru. Default false (golongan umum / belum
  /// termuat) — fallback aman ke path /toko/pesanan lama.
  bool _isGolonganJastip() {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) return false;
    final container = ProviderScope.containerOf(ctx, listen: false);
    return container.read(profileProvider).valueOrNull?.isGolonganJastip ??
        false;
  }

  /// Push lokasi lewat root navigator (GoRouter). No-op kalau context belum
  /// tersedia — gagal aman, tidak crash.
  void _navigate(String location) {
    final ctx = rootNavigatorKey.currentContext;
    if (ctx == null) {
      if (kDebugMode) {
        debugPrint('[FcmService] navigate skip: navigator belum siap');
      }
      return;
    }
    GoRouter.of(ctx).push(location);
  }

  /// App di-LAUNCH dari kondisi terminated via tap notif. SplashScreen baru
  /// menavigasi ke /papan|/login ~1,8 detik setelah start; kalau push
  /// sekarang, splash.go() bakal me-reset stack. Jadi tunggu splash selesai +
  /// pastikan sudah login, baru route. Best-effort: gagal/timeout → user
  /// mendarat di papan (perilaku lama, tanpa regresi).
  Future<void> _handleInitialMessage() async {
    try {
      final initial = await FirebaseMessaging.instance.getInitialMessage();
      if (initial == null) return;
      await Future.delayed(const Duration(milliseconds: 2200));
      final token = await AuthStorage.getToken();
      if (token == null || token.isEmpty) return;
      _routeByType(initial.data);
    } catch (e) {
      if (kDebugMode) debugPrint('[FcmService] initialMessage gagal: $e');
    }
  }

  /// Push FCM token ke backend kalau mitra sudah login. Idempotent — boleh
  /// panggil berkali-kali (di main() saat app start, di login/register flow,
  /// di onTokenRefresh).
  Future<void> syncTokenToBackend() async {
    final authToken = await AuthStorage.getToken();
    if (authToken == null || authToken.isEmpty) {
      if (kDebugMode) {
        debugPrint('[FcmService] syncTokenToBackend skip: belum login');
      }
      return;
    }
    String? fcmToken;
    try {
      fcmToken = await FirebaseMessaging.instance.getToken();
    } catch (e) {
      if (kDebugMode) debugPrint('[FcmService] getToken gagal: $e');
      return;
    }
    if (fcmToken == null || fcmToken.isEmpty) {
      if (kDebugMode) {
        debugPrint('[FcmService] FCM token null/empty — skip sync');
      }
      return;
    }
    await _pushTokenToBackend(fcmToken);
  }

  Future<void> _pushTokenToBackend(String fcmToken) async {
    try {
      final dio = ApiClient.createDio();
      await dio.put(
        Endpoints.zashaFcmToken,
        data: {'token': fcmToken},
      );
      if (kDebugMode) {
        debugPrint('[FcmService] token synced: ${fcmToken.substring(0, 16)}…');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FcmService] sync gagal: $e');
      }
    }
  }

  /// Hapus FCM token di backend. WAJIB panggil SEBELUM `AuthStorage.clear()`
  /// supaya bearer Sanctum masih nempel di Dio interceptor.
  Future<void> deleteServerToken() async {
    try {
      final dio = ApiClient.createDio();
      await dio.delete(Endpoints.zashaFcmToken);
      if (kDebugMode) {
        debugPrint('[FcmService] token deleted at backend');
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FcmService] delete gagal: $e');
      }
    }
    try {
      await FirebaseMessaging.instance.deleteToken();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[FcmService] deleteToken (local) gagal: $e');
      }
    }
  }

  /// Tear down. Singleton hidup sepanjang app lifetime — tersedia buat test.
  Future<void> dispose() async {
    await _onMessageSub?.cancel();
    _onMessageSub = null;
    await _onOpenedAppSub?.cancel();
    _onOpenedAppSub = null;
    await _tokenRefreshSub?.cancel();
    _tokenRefreshSub = null;
    _inited = false;
  }
}
