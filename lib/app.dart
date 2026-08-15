import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'shared/providers/auth_provider.dart';
import 'router/app_router.dart';

class ZashaDriverApp extends ConsumerWidget {
  const ZashaDriverApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Handler global "sesi berakhir" (401 dari backend — lihat ApiClient
    // onError): hapus token + reset auth state, lalu arahkan ke login.
    // Assignment di build idempotent (closure sama tiap rebuild);
    // ZashaMitraApp root widget, jadi ref selalu hidup selama app jalan.
    SessionExpiry.onExpired = () {
      ref.read(authProvider.notifier).sessionExpired();
      ref.read(routerProvider).go('/login');
    };

    return MaterialApp.router(
      title: 'Zasha Driver',
      theme: AppTheme.dark(),
      routerConfig: ref.watch(routerProvider),
      debugShowCheckedModeBanner: false,
    );
  }
}
