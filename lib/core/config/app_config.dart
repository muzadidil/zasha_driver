/// Konfigurasi compile-time app mitra.
///
/// Semua event realtime (order + chat) kini pakai Pusher Cloud yang sama
/// (key 7272dab4c500f8bc1cfa, cluster ap1). Chat pakai koneksi terpisah
/// (chatPusher*) tapi kredensial identik.
///
/// Override saat dev:
///   flutter run --dart-define=PUSHER_CHAT_KEY=xxx \
///               --dart-define=PUSHER_CHAT_CLUSTER=ap1
class AppConfig {
  AppConfig._();

  /// Pusher Cloud app key untuk chat. Public — aman di client (sama dgn app
  /// pelanggan). Default hardcoded supaya realtime jalan tanpa --dart-define
  /// (yang terbukti tidak reliabel); masih bisa di-override via env saat dev.
  static const String chatPusherKey = String.fromEnvironment(
    'PUSHER_CHAT_KEY',
    defaultValue: '7272dab4c500f8bc1cfa',
  );

  /// Pusher cluster (ap1=Singapore, us2, eu, ...). Dipakai derive host.
  static const String chatPusherCluster = String.fromEnvironment(
    'PUSHER_CHAT_CLUSTER',
    defaultValue: 'ap1',
  );

  /// Host WebSocket Pusher Cloud — derived dari cluster. Format default
  /// Pusher: `ws-{cluster}.pusher.com`.
  static String get chatPusherHost => 'ws-$chatPusherCluster.pusher.com';

  static const int chatPusherPort = 443;
  static const String chatPusherScheme = 'wss';

  /// True kalau key chat di-config. ChatPusherService cek ini sebelum init.
  static bool get chatPusherConfigured => chatPusherKey.isNotEmpty;

  /// URL Realtime Database — WAJIB eksplisit (region asia-southeast1, bukan
  /// us-central1 default). Sinkron dengan zasha_mobile/app_config.dart dan
  /// `FIREBASE_DATABASE_URL` di backend `.env` (zasha-app) — SATU project
  /// Firebase yang sama dipakai app pelanggan & mitra.
  static const String firebaseDatabaseUrl = String.fromEnvironment(
    'FIREBASE_DATABASE_URL',
    defaultValue:
        'https://zasha-online-jember-default-rtdb.asia-southeast1.firebasedatabase.app',
  );
}
