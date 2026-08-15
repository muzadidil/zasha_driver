import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'app.dart';
import 'core/config/polling_config.dart';
import 'core/notif/fcm_service.dart';
import 'core/realtime/rtdb_auth_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('id_ID');
  try {
    await Firebase.initializeApp();
    // Register top-level bg handler SEBELUM runApp — Flutter engine spawn
    // isolate baru pas app suspended, handler harus survive tree-shake.
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    // Channel + permission + foreground/openedApp listeners. Idempotent;
    // gak block startup walau sebagian gagal (try/catch internal di service).
    await FcmService.instance.init();
    // Sync FCM token kalau mitra sudah login (case: app restart). Fire-and-
    // forget — gak nahan paint splash screen.
    unawaited(FcmService.instance.syncTokenToBackend());
    // Sign-in RTDB kalau mitra sudah login (case: app restart) — sama
    // alasan dgn FCM sync di atas. Fail-soft internal.
    unawaited(RtdbAuthService.instance.signIn());
  } catch (e) {
    debugPrint('Firebase / FCM init failed: $e');
  }
  // Fetch flag polling.enabled — fire-and-forget, selesai jauh sebelum
  // mitra sampai ke layar yang butuh (chat/detail/tracking). Fail-open
  // (default true) kalau network belum siap saat cold start.
  unawaited(PollingConfig.fetch());
  runApp(const ProviderScope(child: ZashaDriverApp()));
}
