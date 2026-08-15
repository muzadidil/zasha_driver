/// Latch anti-dobel untuk navigasi otomatis ke halaman tracking saat order
/// sepakat. Navigasi bisa dipicu dari 3 jalur yang mungkin fire hampir
/// bersamaan: Pusher (foreground), FCM tap (background), dan
/// OrderDetailScreen (buka order yang sudah sepakat). Tanpa latch, jalur
/// ganda menumpuk 2 halaman tracking di stack.
///
/// Pola sama dengan SessionExpiry (lib/core/api/session_expiry.dart):
/// static class kecil, bebas import-cycle.
class SepakatNav {
  SepakatNav._();

  static String? _lastUuid;
  static DateTime? _at;

  /// Klaim hak navigasi untuk [uuid]. Return true kalau boleh navigate
  /// (belum ada yang mengklaim uuid ini dalam 5 detik terakhir) — sekaligus
  /// mencatat klaim. False = jalur lain sudah menavigasikan, skip.
  static bool claim(String uuid) {
    final now = DateTime.now();
    if (_lastUuid == uuid &&
        _at != null &&
        now.difference(_at!) < const Duration(seconds: 5)) {
      return false;
    }
    _lastUuid = uuid;
    _at = now;
    return true;
  }
}
