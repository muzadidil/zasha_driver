import 'package:zasha_core/zasha_core.dart';
import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart';

import '../api/endpoints.dart';
import '../config/app_config.dart';

/// RtdbAuthService — jembatan Sanctum → Firebase custom token (RTDB).
///
/// Mirror persis dari `zasha_mobile/lib/core/realtime/rtdb_auth_service.dart`
/// — beda cuma endpoint (`zashaFirebaseToken`) dan uid prefix (`mitra_`,
/// diberikan server, client tidak perlu tahu). Lihat komentar lengkap di file
/// itu untuk penjelasan desain (kenapa Sanctum tetap satu-satunya auth asli,
/// kenapa fail-soft, kenapa refresh dijadwalkan, dst).
class RtdbAuthService {
  RtdbAuthService._();
  static final RtdbAuthService instance = RtdbAuthService._();

  Timer? _refreshTimer;
  bool _signingIn = false;

  bool get isSignedIn => FirebaseAuth.instance.currentUser != null;

  Future<void> signIn() async {
    if (_signingIn) return;
    _signingIn = true;
    try {
      final authToken = await AuthStorage.getToken();
      if (authToken == null || authToken.isEmpty) {
        if (kDebugMode) {
          debugPrint('[RtdbAuthService] signIn skip: belum login Sanctum');
        }
        return;
      }

      final dio = ApiClient.createDio();
      final resp = await dio.get(Endpoints.zashaFirebaseToken);
      final data = resp.data is Map ? resp.data['data'] : null;
      final firebaseToken = data is Map ? data['firebase_token'] as String? : null;
      final expiresInSeconds =
          data is Map ? (data['expires_in_seconds'] as num?)?.toInt() : null;

      if (firebaseToken == null || firebaseToken.isEmpty) {
        if (kDebugMode) {
          debugPrint('[RtdbAuthService] signIn gagal: response shape tidak sesuai');
        }
        return;
      }

      await FirebaseAuth.instance.signInWithCustomToken(firebaseToken);

      if (kDebugMode) {
        debugPrint('[RtdbAuthService] signed in, uid=${data['uid']}');
      }

      _scheduleRefresh(expiresInSeconds ?? (55 * 60));
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[RtdbAuthService] signIn gagal (silent, fallback ke jalur lama): $e');
      }
    } finally {
      _signingIn = false;
    }
  }

  void _scheduleRefresh(int expiresInSeconds) {
    _refreshTimer?.cancel();
    final delay = Duration(seconds: (expiresInSeconds - 300).clamp(60, expiresInSeconds));
    _refreshTimer = Timer(delay, () {
      unawaited(signIn());
    });
  }

  Future<void> signOut() async {
    _refreshTimer?.cancel();
    _refreshTimer = null;
    try {
      await FirebaseAuth.instance.signOut();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[RtdbAuthService] signOut gagal (silent): $e');
      }
    }
  }

  FirebaseDatabase get database => FirebaseDatabase.instanceFor(
        app: Firebase.app(),
        databaseURL: AppConfig.firebaseDatabaseUrl,
      );
}
