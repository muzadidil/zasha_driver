import 'package:zasha_core/zasha_core.dart';
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../../features/bidding/data/bidding_mitra_repository.dart';

/// Interval sampling GPS. Selaras dengan backend route-level throttle
/// `throttle:12,1` (12 req/min ≈ 5 detik antar request) — zero 429 noise.
/// Kalau ke depan throttle backend dilonggarin, interval bisa diturunin
/// (handler 429 + backoff 5 detik di [_handleTickError] tetap di-keep
/// sebagai safety net).
const Duration _kSampleInterval = Duration(seconds: 5);

/// Timeout single GPS read. Lebih panjang dari interval = OK, karena dipanggil
/// dari Timer.periodic per-tick (kalau tick sebelumnya belum kelar, tick baru
/// di-skip via [_busy] guard).
const Duration _kGpsTimeout = Duration(seconds: 5);

/// Backoff pasca 429 throttle dari backend (1 skip = 3 detik next tick + ini).
const Duration _kThrottleBackoff = Duration(seconds: 5);

/// State controller — driver UI badge "Lokasi dibagi".
class LocationTrackingState {
  /// Sampling aktif & paling tidak satu POST sukses (atau lagi attempt). Badge
  /// UI watch ini.
  final bool isTracking;

  /// UUID order yang lagi di-track. Null = idle.
  final String? activeUuid;

  /// True kalau user nolak permission lokasi → screen tampilin snackbar 1x.
  /// Direset ke false pas controller `stop()` atau `start()` lagi.
  final bool permissionDenied;

  /// Posisi GPS terakhir yang sukses dibaca (bukan yang sukses dikirim ke
  /// server — dibaca duluan lalu di-POST, jadi selalu paling baru untuk UI
  /// map lokal). Null selama belum ada satupun tick sukses.
  final LatLng? lastPosition;

  const LocationTrackingState({
    this.isTracking = false,
    this.activeUuid,
    this.permissionDenied = false,
    this.lastPosition,
  });

  LocationTrackingState copyWith({
    bool? isTracking,
    String? activeUuid,
    bool? permissionDenied,
    LatLng? lastPosition,
    bool clearActiveUuid = false,
  }) {
    return LocationTrackingState(
      isTracking: isTracking ?? this.isTracking,
      activeUuid: clearActiveUuid ? null : (activeUuid ?? this.activeUuid),
      permissionDenied: permissionDenied ?? this.permissionDenied,
      lastPosition: lastPosition ?? this.lastPosition,
    );
  }
}

/// Singleton service yang mempertahankan Timer.periodic untuk sampling lokasi.
///
/// Lifecycle dimiliki SCREEN: screen yang nampilin order status sepakat
/// panggil [start] pas mount + status sepakat, dan [stop] pas dispose /
/// transisi status ke non-sepakat.
///
/// Karena singleton, kalau dua screen sama-sama mount dan call start untuk
/// uuid yang sama → noop (idempotent). Kalau uuid beda → stop yang lama,
/// start yang baru.
class LocationTrackingController extends Notifier<LocationTrackingState> {
  Timer? _timer;
  bool _busy = false; // guard tick overlap (GPS read lambat / network lambat).
  DateTime? _backoffUntil; // kalau di-set, skip tick sampai waktu ini.

  late final BiddingMitraRepository _repo;

  @override
  LocationTrackingState build() {
    _repo = ref.read(biddingMitraRepositoryProvider);
    ref.onDispose(_cancelTimer);
    return const LocationTrackingState();
  }

  /// Start sampling untuk order [uuid]. Idempotent.
  Future<void> start(String uuid) async {
    if (state.activeUuid == uuid && _timer != null) return;
    if (state.activeUuid != null && state.activeUuid != uuid) stop();

    // Permission check di awal — kalau denied, set flag biar screen kasih
    // snackbar 1x; TIDAK retry terus.
    final hasPermission = await _ensurePermission();
    if (!hasPermission) {
      state = state.copyWith(
        permissionDenied: true,
        clearActiveUuid: true,
        isTracking: false,
      );
      return;
    }

    state = LocationTrackingState(isTracking: true, activeUuid: uuid);
    _timer = Timer.periodic(_kSampleInterval, (_) => _tick(uuid));
    // Fire tick pertama langsung (gak nunggu 3 detik) — UX langsung "alive".
    unawaited(_tick(uuid));
  }

  /// Stop sampling + reset state (kecuali permissionDenied — biar screen
  /// sempat baca flag itu sebelum dia clear). Pemanggil bisa pass
  /// `clearPermissionDenied: true` setelah snackbar di-show.
  void stop({bool clearPermissionDenied = false}) {
    _cancelTimer();
    state = state.copyWith(
      isTracking: false,
      clearActiveUuid: true,
      permissionDenied: clearPermissionDenied ? false : null,
    );
  }

  /// Reset flag permissionDenied setelah screen tampilin snackbar.
  void acknowledgePermissionDenied() {
    if (state.permissionDenied) {
      state = state.copyWith(permissionDenied: false);
    }
  }

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
    _busy = false;
    _backoffUntil = null;
  }

  Future<bool> _ensurePermission() async {
    final enabled = await Geolocator.isLocationServiceEnabled();
    if (!enabled) return false;

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    return perm != LocationPermission.denied &&
        perm != LocationPermission.deniedForever;
  }

  Future<void> _tick(String uuid) async {
    // UUID berubah di tengah jalan (start uuid lain) → skip.
    if (state.activeUuid != uuid || _timer == null) return;
    if (_busy) return;
    if (_backoffUntil != null && DateTime.now().isBefore(_backoffUntil!)) {
      return;
    }
    _busy = true;
    try {
      final pos = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
        timeLimit: _kGpsTimeout,
      );
      // Re-cek state setelah await (bisa keburu stop).
      if (state.activeUuid != uuid) return;
      state = state.copyWith(
        lastPosition: LatLng(pos.latitude, pos.longitude),
      );
      await _repo.updateMitraLocation(uuid, pos.latitude, pos.longitude);
    } catch (e) {
      _handleTickError(uuid, e);
    } finally {
      _busy = false;
    }
  }

  void _handleTickError(String uuid, Object e) {
    if (e is ApiException) {
      // 403: bukan order kamu (race condition / order ke-takeover) → STOP.
      // 422: status bukan sepakat (selesai/batal/expired) → STOP. Screen yang
      //      polling boardDetailProvider bakal dapet status baru → unmount
      //      kalau perlu.
      if (e.statusCode == 403 || e.statusCode == 422) {
        stop();
        return;
      }
      // 429: throttle. Set backoff biar 1-2 tick berikutnya di-skip.
      if (e.statusCode == 429) {
        _backoffUntil = DateTime.now().add(_kThrottleBackoff);
        return;
      }
      // Error lain (5xx / network) → log via state? Simplest: skip tick,
      // tunggu tick berikutnya. Sampling tetap jalan.
      return;
    }
    // Geolocator timeout / permission revoked mid-flight → cek permission
    // ulang. Kalau permission denied → stop + flag biar screen tampilin
    // snackbar. Kalau cuma timeout/GPS unavailable → skip, lanjut next tick.
    if (e is LocationServiceDisabledException ||
        e is PermissionDeniedException) {
      state = state.copyWith(permissionDenied: true);
      stop();
    }
    // TimeoutException dari getCurrentPosition → biarkan, tick berikutnya.
  }
}

final locationTrackingControllerProvider =
    NotifierProvider<LocationTrackingController, LocationTrackingState>(
  LocationTrackingController.new,
);
