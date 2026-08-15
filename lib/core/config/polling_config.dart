import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/foundation.dart';
import '../api/endpoints.dart';

/// Kontrol polling fallback — dikontrol admin via Filament (Pengaturan →
/// tab Polling), dibaca app SEKALI saat start dari `GET /v1/app-config`
/// (public, no-auth).
///
/// Toggle terpisah per layar ([chatEnabled], [orderDetailEnabled],
/// [trackingEnabled], [pesananTokoEnabled]) — masing-masing jaring
/// pengaman untuk channel Pusher tertentu (lihat SettingSeeder backend
/// untuk detail channel/event). [interval] SATU angka berlaku untuk
/// keempat layar (jeda-nya, bukan on/off-nya — granular ada di toggle).
///
/// Default fail-open (semua enabled=true, interval=10s): kalau fetch
/// gagal (offline saat cold start, endpoint belum ke-deploy, dll),
/// polling fallback tetap aktif — jangan sampai kegagalan network
/// membisukan jaring pengaman yang justru dibutuhkan saat network/
/// realtime bermasalah.
///
/// TIDAK live — admin ubah nilai baru kebaca sesi berikutnya (app restart).
/// Sengaja: fetch berkala untuk config ini sendiri = nambah polling baru,
/// ironis untuk fitur yang tujuannya kontrol polling.
class PollingConfig {
  PollingConfig._();

  static bool _chatEnabled = true;
  static bool _orderDetailEnabled = true;
  static bool _trackingEnabled = true;
  static bool _pesananTokoEnabled = true;
  static int _intervalSeconds = 10;

  static bool get chatEnabled => _chatEnabled;
  static bool get orderDetailEnabled => _orderDetailEnabled;
  static bool get trackingEnabled => _trackingEnabled;
  static bool get pesananTokoEnabled => _pesananTokoEnabled;
  static Duration get interval => Duration(seconds: _intervalSeconds);

  static Future<void> fetch() async {
    try {
      final dio = ApiClient.createDio();
      final res = await dio.get(Endpoints.appConfig);
      final data = res.data;
      if (data is! Map) return;

      final chatVal = data['polling_chat_mitra_enabled'];
      if (chatVal is bool) _chatEnabled = chatVal;
      final orderDetailVal = data['polling_order_detail_mitra_enabled'];
      if (orderDetailVal is bool) _orderDetailEnabled = orderDetailVal;
      final trackingVal = data['polling_tracking_mitra_enabled'];
      if (trackingVal is bool) _trackingEnabled = trackingVal;
      final pesananTokoVal = data['polling_pesanan_toko_enabled'];
      if (pesananTokoVal is bool) _pesananTokoEnabled = pesananTokoVal;

      final intervalVal = data['polling_mitra_interval_seconds'];
      if (intervalVal is num && intervalVal >= 1) {
        _intervalSeconds = intervalVal.toInt();
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[PollingConfig] fetch gagal, pakai default: $e');
      }
      // fail-open — nilai tetap default.
    }
  }
}
