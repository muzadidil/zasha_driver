import 'package:zasha_core/zasha_core.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/notif/fcm_service.dart';
import '../../core/realtime/rtdb_auth_service.dart';
import '../../features/auth/data/auth_repository.dart';

/// zasha_mitra sinkron FCM token & sign-in RTDB tiap login/logout (BEDA
/// dari zasha_seller yang sengaja tidak register FCM sama sekali — lihat
/// case-4 arsitektur 4 aplikasi) — hook [AuthNotifierBase] dipakai penuh.
class AuthNotifier extends AuthNotifierBase {
  final MitraAuthRepository _repo;
  AuthNotifier(this._repo)
      : super(
          onAuthenticated: () {
            unawaited(FcmService.instance.syncTokenToBackend());
            unawaited(RtdbAuthService.instance.signIn());
          },
          onLoggedOut: () async {
            // Hapus token di backend SEBELUM clear storage — Dio interceptor
            // butuh bearer token yang masih ada untuk hit DELETE
            // /v1/zasha/fcm-token.
            await FcmService.instance.deleteServerToken();
            await RtdbAuthService.instance.signOut();
          },
          onSessionExpired: () {
            unawaited(RtdbAuthService.instance.signOut());
          },
        );

  Future<bool> loginWith({
    required String hp,
    required String password,
  }) {
    return login(() => _repo.login(hp: hp, password: password));
  }

  /// Register mitra → simpan token + set user. Mirror [loginWith]. Error
  /// ApiException (422 validasi / duplikat NIK-HP) di-expose via state.error
  /// pakai pesan backend yang sudah user-friendly (ditangani AuthNotifierBase).
  Future<bool> registerWith({
    required String nama,
    required String hp,
    required String password,
    required String ktpNik,
    required String alamat,
    required double lat,
    required double lng,
    required String referralCode,
    required String golongan,
  }) {
    return register(() => _repo.register(
          nama: nama,
          hp: hp,
          password: password,
          ktpNik: ktpNik,
          alamat: alamat,
          lat: lat,
          lng: lng,
          referralCode: referralCode,
          golongan: golongan,
        ));
  }
}

final authRepositoryProvider = Provider((ref) => MitraAuthRepository());

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>(
  (ref) => AuthNotifier(ref.read(authRepositoryProvider)),
);
