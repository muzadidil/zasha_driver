import 'package:zasha_core/zasha_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../bidding/data/bidding_mitra_repository.dart';
import 'profile_provider.dart';

/// Ringkasan rating & daftar ulasan mitra. Header (rating_avg, total_order)
/// dari [profileProvider] — tetap seperti semula. Daftar ulasan sekarang
/// fetch beneran dari GET /v1/zasha/ratings (RatingApiController::zashaRatings)
/// — dulu placeholder statis "akan segera hadir".
///
/// Catatan shape response: item rating dari endpoint ini TIDAK punya
/// from_nama/waktu_relatif (beda dari pelangganReviews) — backend belum
/// resolve nama pemberi untuk endpoint ini. Nama pemberi selalu generic
/// "Pelanggan" (arah rating: pelanggan → zasha), waktu relatif dihitung
/// manual dari created_at (ISO string) di sisi Flutter.
class _Rating {
  final int id;
  final int bintang;
  final String? komentar;
  final String? kategori;
  final DateTime? createdAt;

  const _Rating({
    required this.id,
    required this.bintang,
    required this.komentar,
    required this.kategori,
    required this.createdAt,
  });

  factory _Rating.fromJson(Map<String, dynamic> json) {
    return _Rating(
      id: (json['id'] as num?)?.toInt() ?? 0,
      bintang: (json['bintang'] as num?)?.toInt() ?? 0,
      komentar: json['komentar'] as String?,
      kategori: json['kategori'] as String?,
      createdAt: DateTime.tryParse((json['created_at'] as String?) ?? ''),
    );
  }
}

class RatingScreen extends ConsumerStatefulWidget {
  const RatingScreen({super.key});

  @override
  ConsumerState<RatingScreen> createState() => _RatingScreenState();
}

class _RatingScreenState extends ConsumerState<RatingScreen> {
  late Future<List<_Rating>> _future;

  @override
  void initState() {
    super.initState();
    _future = _fetchRatings();
  }

  Future<List<_Rating>> _fetchRatings() async {
    final json =
        await ref.read(biddingMitraRepositoryProvider).getMyRatings();
    final ratings = (json['ratings'] as List? ?? const [])
        .map((r) => _Rating.fromJson(r as Map<String, dynamic>))
        .toList(growable: false);
    return ratings;
  }

  void _retry() {
    setState(() => _future = _fetchRatings());
  }

  @override
  Widget build(BuildContext context) {
    final profileAsync = ref.watch(profileProvider);
    final profile = profileAsync.valueOrNull;
    return Scaffold(
      backgroundColor: AppColors.bgWash,
      appBar: AppBar(
        title: const Text('Rating & Ulasan'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () => context.pop(),
        ),
      ),
      body: profile == null && profileAsync.isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.slate800),
            )
          : FutureBuilder<List<_Rating>>(
              future: _future,
              builder: (context, snapshot) {
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                  children: [
                    _ratingCard(profile),
                    const SizedBox(height: 16),
                    _buildUlasanList(snapshot),
                  ],
                );
              },
            ),
    );
  }

  Widget _ratingCard(ZashaProfile? profile) {
    final rating = profile?.ratingAvg ?? 0;
    final total = profile?.totalOrder ?? 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        children: [
          Text(
            rating.toStringAsFixed(1),
            style: const TextStyle(
              fontSize: 52,
              fontWeight: FontWeight.w900,
              color: AppColors.slate800,
              height: 1.0,
            ),
          ),
          const SizedBox(height: 8),
          _Stars(rating: rating),
          const SizedBox(height: 14),
          Text(
            total == 0
                ? 'Belum ada order selesai'
                : 'Berdasarkan $total order selesai',
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.slate600,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUlasanList(AsyncSnapshot<List<_Rating>> snapshot) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 40),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(color: AppColors.slate800),
              SizedBox(height: 14),
              Text(
                'Memuat ulasan…',
                style: TextStyle(fontSize: 13, color: AppColors.slate600),
              ),
            ],
          ),
        ),
      );
    }

    if (snapshot.hasError) {
      final err = snapshot.error!;
      final message = err is ApiException ? err.message : 'Terjadi kesalahan.';
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.slate200),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: AppColors.danger, size: 32),
            const SizedBox(height: 10),
            const Text(
              'Gagal memuat ulasan',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: AppColors.slate800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, color: AppColors.slate600),
            ),
            const SizedBox(height: 14),
            TextButton(
              onPressed: _retry,
              child: const Text(
                'Coba lagi',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.slate800,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final ratings = snapshot.data ?? const [];
    if (ratings.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 20),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.slate200),
        ),
        child: const Column(
          children: [
            Icon(Icons.reviews_outlined, size: 44, color: AppColors.slate400),
            SizedBox(height: 10),
            Text(
              'Belum ada ulasan',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppColors.slate800,
              ),
            ),
            SizedBox(height: 4),
            Text(
              'Komentar dari pelanggan yang kamu layani akan tampil di sini.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: AppColors.slate600,
                height: 1.5,
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      children: [
        for (final rating in ratings) ...[
          _RatingTile(rating: rating),
          if (rating != ratings.last) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _RatingTile extends StatelessWidget {
  final _Rating rating;
  const _RatingTile({required this.rating});

  @override
  Widget build(BuildContext context) {
    final komen = rating.komentar?.trim();
    final createdAt = rating.createdAt;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.slate200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Backend belum resolve nama pemberi untuk endpoint ini
                    // (beda dari getPelangganReviews) — generic "Pelanggan".
                    const Text(
                      'Pelanggan',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.slate800,
                      ),
                    ),
                    if (rating.kategori != null &&
                        rating.kategori!.isNotEmpty)
                      Text(
                        rating.kategori!,
                        style: const TextStyle(
                          fontSize: 11,
                          color: AppColors.slate600,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ),
              _StarRow(value: rating.bintang.toDouble(), size: 14),
            ],
          ),
          if (komen != null && komen.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              komen,
              style: const TextStyle(
                fontSize: 12.5,
                color: AppColors.slate800,
                height: 1.5,
              ),
            ),
          ],
          if (createdAt != null) ...[
            const SizedBox(height: 8),
            Text(
              _formatRelative(createdAt),
              style: const TextStyle(
                fontSize: 10,
                color: AppColors.slate400,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Visualisasi 5 bintang: penuh / setengah / kosong sesuai [rating].
class _Stars extends StatelessWidget {
  final double rating;
  const _Stars({required this.rating});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final IconData icon;
        if (rating >= i + 1) {
          icon = Icons.star_rounded;
        } else if (rating >= i + 0.5) {
          icon = Icons.star_half_rounded;
        } else {
          icon = Icons.star_border_rounded;
        }
        return Icon(icon, color: AppColors.gold, size: 30);
      }),
    );
  }
}

/// 5 bintang dengan partial fill, ukuran lebih kecil — dipakai per tile.
class _StarRow extends StatelessWidget {
  final double value;
  final double size;
  const _StarRow({required this.value, required this.size});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (i) {
        final pos = i + 1;
        final IconData icon;
        if (value >= pos) {
          icon = Icons.star_rounded;
        } else if (value >= pos - 0.5) {
          icon = Icons.star_half_rounded;
        } else {
          icon = Icons.star_border_rounded;
        }
        return Icon(icon, size: size, color: AppColors.gold);
      }),
    );
  }
}

String _formatRelative(DateTime dt) {
  final diff = DateTime.now().difference(dt);
  if (diff.isNegative || diff.inSeconds < 60) return 'Baru saja';
  if (diff.inMinutes < 60) return '${diff.inMinutes} menit lalu';
  if (diff.inHours < 24) return '${diff.inHours} jam lalu';
  if (diff.inDays == 1) return 'Kemarin';
  if (diff.inDays < 7) return '${diff.inDays} hari lalu';
  final dd = dt.day.toString().padLeft(2, '0');
  final mm = dt.month.toString().padLeft(2, '0');
  return '$dd/$mm/${dt.year}';
}
