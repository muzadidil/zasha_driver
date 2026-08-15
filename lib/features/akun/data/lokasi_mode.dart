import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Mode lokasi operasional mitra:
///  - [tetap]   : jarak ke order dihitung dari alamat default tersimpan
///                (jasa service base tetap). DEFAULT.
///  - [dinamis] : jarak dihitung dari posisi GPS mitra saat menawar
///                (jastip / kurir yang berpindah).
///
/// Preferensi disimpan lokal (shared_preferences) — hanya memengaruhi apakah
/// app mengirim koordinat GPS saat submit offer. Backend yang menentukan
/// jarak_km (pakai koordinat kalau dikirim, else alamat default).
enum LokasiMode { tetap, dinamis }

class LokasiModeNotifier extends Notifier<LokasiMode> {
  static const _key = 'lokasi_mode';

  @override
  LokasiMode build() {
    _load();
    return LokasiMode.tetap;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_key) == 'dinamis') {
      state = LokasiMode.dinamis;
    }
  }

  Future<void> set(LokasiMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key,
      mode == LokasiMode.dinamis ? 'dinamis' : 'tetap',
    );
  }
}

final lokasiModeProvider =
    NotifierProvider<LokasiModeNotifier, LokasiMode>(LokasiModeNotifier.new);
