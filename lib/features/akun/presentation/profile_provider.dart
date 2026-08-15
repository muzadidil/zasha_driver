import 'package:zasha_core/zasha_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../bidding/data/bidding_mitra_repository.dart';

/// Profile mitra (nama, rating_avg, total_order, dst.) dari
/// GET /v1/zasha/profile. Single source of truth untuk identitas mitra.
///
/// Invalidate setelah selesai() (total_order naik) atau setelah
/// rating dari pelanggan masuk (rating_avg berubah).
final profileProvider = FutureProvider<ZashaProfile>((ref) {
  return ref.read(biddingMitraRepositoryProvider).getProfile();
});
