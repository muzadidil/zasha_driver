import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/bidding/data/bidding_mitra_repository.dart';

/// Session state UI mitra.
///
/// `online` sekarang persist ke backend (PATCH /v1/zasha/status-online) —
/// saat false, mitra dikecualikan dari FCM order baru
/// (BiddingService::getMitraUntukNotifOrder). Toggle optimistic: flip lokal
/// dulu, lalu sync ke server; rollback kalau request gagal.
///
/// Field lain (saldo, bonus, nama, rating, totalOrder, aktifCount,
/// avatarUrl) sudah dipindah ke provider real:
///  - saldo/bonus → walletProvider (GET /v1/zasha/wallet)
///  - nama, rating, totalOrder, avatarUrl → profileProvider
///    (GET /v1/zasha/profile)
///  - aktifCount → derive dari myOrdersProvider(null).length
class MitraSession {
  final bool online;

  const MitraSession({this.online = true});

  MitraSession copyWith({bool? online}) =>
      MitraSession(online: online ?? this.online);
}

class MitraSessionNotifier extends StateNotifier<MitraSession> {
  MitraSessionNotifier(this._ref) : super(const MitraSession());

  final Ref _ref;

  /// Sinkronkan state lokal ke nilai server SEKALI setelah profile termuat
  /// (splash_screen.dart) — TANPA ini, state selalu mulai dari default
  /// `MitraSession(online: true)` (in-memory) tiap app start, terlepas
  /// dari nilai `is_online` yang sebenarnya tersimpan di server. Bukan
  /// optimistic-update seperti [toggleOnline] — ini murni menerima nilai
  /// yang sudah pasti benar dari backend.
  void syncFromServer(bool serverValue) {
    state = state.copyWith(online: serverValue);
  }

  Future<void> toggleOnline() async {
    final previous = state.online;
    state = state.copyWith(online: !previous);
    try {
      final serverValue =
          await _ref.read(biddingMitraRepositoryProvider).toggleOnline();
      state = state.copyWith(online: serverValue);
    } catch (_) {
      state = state.copyWith(online: previous);
    }
  }
}

final mitraSessionProvider =
    StateNotifierProvider<MitraSessionNotifier, MitraSession>(
        (ref) => MitraSessionNotifier(ref));
